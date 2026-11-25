# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ChipThermal

The continuous thermal model of one compiled chip,

    ẋ = A x + B_power P + B_boundary T_b,

which [`build_thermal`](@ref) returns. A caller reads its fields `A`, `B_power`, `B_boundary`
and `capacity`:

- **`x`** is the temperature of each *Tile* whose temperature evolves, `1:nstates(chip)`, in K.
- **`P`** is the power on each *Tile*, `1:ntiles(chip)`, in W. Power on a *Boundary Tile*
  raises no temperature: its column of `B_power` is zero.
- **`T_b`** is the temperature of each *Boundary Tile*, `nstates(chip)+1:ntiles(chip)`, in
  order, in K.
- **`capacity`** is each state's heat capacity, in J/K: its *Material*'s density times its
  specific heat times its *Area* times its *Layer*'s thickness.

`A`, `B_power` and `B_boundary` are sparse, `A` in K/s per K, `B_power` in K/s per W and
`B_boundary` in K/s per K. Every *Boundary Tile* touching a state warms it when it is hotter:
`B_boundary`'s entries are not negative. The model is not discretized. Read the matrices; do
not modify them.

See [`steady_state`](@ref) for its temperatures at a constant power, and
[`time_constants`](@ref) for how fast it moves.
"""
struct ChipThermal
    "The state matrix, states × states, in K/s per K."
    A::SparseMatrixCSC{Float64,Int}
    "The power input matrix, states × *Tiles*, in K/s per W."
    B_power::SparseMatrixCSC{Float64,Int}
    "The boundary input matrix, states × *Boundary Tiles*, in K/s per K."
    B_boundary::SparseMatrixCSC{Float64,Int}
    "Each state's heat capacity, in J/K."
    capacity::Vector{Float64}
    "The `CompiledChip` the model was built for, compared by identity; it carries no data."
    chip::CompiledChip
end

function Base.show(io::IO, thermal::ChipThermal)
    n, N = size(thermal.B_power)
    print(io, "ChipThermal: ", n, " state", n == 1 ? "" : "s", ", ")
    print(io, N - n, " Boundary Tile", N - n == 1 ? "" : "s")
    return nothing
end

"""
    build_thermal(chip::CompiledChip; conductance::AbstractConductanceModel=PathToBoundary())
        -> ChipThermal

Return the continuous thermal model of `chip`, a [`ChipThermal`](@ref), with `conductance`
turning each place two *Tiles* meet into a conductance.

The documents' lengths are read as millimetres, and every *Material* property as SI.

# Errors

Throws `ArgumentError`:

- where `conductance` returns a conductance that is negative, infinite or `NaN`, naming the two
  *Tiles*;
- where a state reaches no *Boundary Tile* through a conductance above zero, as a vertical
  coupling of `0` can make it, naming the *Tiles*. A chip with no *Boundary Tile* at all is not
  checked.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal: build_thermal

julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip) = compile_chip(description, floorplan);

julia> thermal = build_thermal(chip)
ChipThermal: 4 states, 1 Boundary Tile

julia> (; A, B_power, B_boundary) = thermal;

julia> size(A), size(B_power), size(B_boundary)
((4, 4), (4, 5), (4, 1))

julia> x = -(Matrix(A) \\ (B_boundary * [298.15]));   # no power: the steady state

julia> round.(x; digits=6)
4-element Vector{Float64}:
 298.15
 298.15
 298.15
 298.15
```
"""
function build_thermal(
    chip::CompiledChip; conductance::AbstractConductanceModel=PathToBoundary()
)
    tiles = _tiles(chip)
    Γ = _conductance_matrix(conductance, chip, tiles)
    n, N = nstates(chip), ntiles(chip)
    _check_reach(Γ, n)
    capacity = [t.density * t.specific_heat * t.area * t.thickness for t in tiles[1:n]]
    inverse = Diagonal(inv.(capacity))
    # Γ holds each Tile's total conductance on its diagonal and minus each pair's off it, so
    # the energy balance Θ ẋ = -Γ_ss x - Γ_sb T_b + P puts a minus on both blocks.
    A = -(inverse * Γ[1:n, 1:n])
    B_power = sparse(1:n, 1:n, inv.(capacity), n, N)
    B_boundary = -(inverse * Γ[1:n, (n + 1):N])
    return ChipThermal(A, B_power, B_boundary, capacity, chip)
end

"""
    _conductance_matrix(model::AbstractConductanceModel, chip::CompiledChip, tiles)
        -> SparseMatrixCSC{Float64,Int}

Return the conductance matrix over every *Tile* of `chip`, with `tiles` what `model` is
passed for each: minus each pair's conductance off the diagonal, and each *Tile*'s total on
it, so every row sums to zero. Edges joining two *Boundary Tiles* are left out.

# Errors

Throws `ArgumentError` where `model` returns a conductance that is negative, infinite or
`NaN`. An edge whose conductance is `0` carries no heat and is left out.
"""
function _conductance_matrix(model::AbstractConductanceModel, chip::CompiledChip, tiles)
    rows, columns, values = Int[], Int[], Float64[]
    m = metres_per_unit(chip)
    function couple!(edge, g, method)
        (isfinite(g) && g >= 0) || throw(
            ArgumentError(
                "`$(method)` returned $(g) W/K between Tiles $(edge.a) and $(edge.b) for " *
                "`$(_as_written(model))`; a conductance must be finite and not negative",
            ),
        )
        iszero(g) && return nothing
        append!(rows, (edge.a, edge.b, edge.a, edge.b))
        append!(columns, (edge.a, edge.b, edge.b, edge.a))
        append!(values, (g, g, -g, -g))
        return nothing
    end
    # An edge between two Boundary Tiles lands in the block of Γ that neither A nor
    # B_boundary reads, so the model is not asked for it.
    for edge in edges(lateral(chip))
        a, b = tiles[edge.a], tiles[edge.b]
        a.boundary && b.boundary && continue
        couple!(
            edge,
            lateral_conductance(model, _lateral_edge(edge, m), a, b),
            :lateral_conductance,
        )
    end
    for edge in edges(vertical(chip))
        a, b = tiles[edge.a], tiles[edge.b]
        a.boundary && b.boundary && continue
        g = vertical_conductance(
            model, _vertical_edge(edge, m), a, b, _interface(chip, edge)
        )
        couple!(edge, g, :vertical_conductance)
    end
    # `sparse` adds entries at the same place, which is what two edges between one pair of
    # Tiles need: their conductances add.
    N = ntiles(chip)
    return sparse(rows, columns, values, N, N)
end

"""
    _check_reach(Γ::SparseMatrixCSC{Float64,Int}, n::Int) -> Nothing

Check that every state, `1:n`, reaches a *Boundary Tile*, `n+1:size(Γ, 1)`, through the
conductances of `Γ` above zero, directly or through other *Tiles*; nothing where there is no
*Boundary Tile*.

Throws `ArgumentError` naming the states that reach none.
"""
function _check_reach(Γ::SparseMatrixCSC{Float64,Int}, n::Int)
    # Compile checks the same thing on its graphs, and the two are kept on purpose. Compile's
    # runs first and names the Leaves and Layers of a stranded group, which this one cannot,
    # since `Thermal` never learns a name; on a chip without a conductance of 0 the two find
    # the same groups, and compile's throws first. This one sees what a graph cannot: an edge
    # whose conductance is 0, as a vertical coupling of 0 makes it, joins two Tiles there and
    # carries no heat here. A chip with no Boundary Tile at all was warned about by compile,
    # and has no steady state to protect.
    N = size(Γ, 1)
    N == n && return nothing
    reached = falses(N)
    reached[(n + 1):N] .= true
    queue = collect((n + 1):N)
    rows, held = rowvals(Γ), nonzeros(Γ)
    while !isempty(queue)
        tile = pop!(queue)
        for k in nzrange(Γ, tile)
            other = rows[k]
            (reached[other] || iszero(held[k])) && continue
            reached[other] = true
            push!(queue, other)
        end
    end
    stranded = findall(!, view(reached, 1:n))
    isempty(stranded) && return nothing
    return throw(
        ArgumentError(
            "Tiles $(join(stranded, ", ", " and ")) reach no Tile held at a fixed temperature " *
            "through a conductance above zero, so their temperatures have no steady state; " *
            "a vertical coupling of 0 cancels conduction across its region",
        ),
    )
end

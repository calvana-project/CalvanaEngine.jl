# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    thermal(chip::CompiledChip; conductance::AbstractConductanceModel=OneDimensional())
        -> @NamedTuple{A, B_power, B_boundary, capacity}

Return the continuous thermal model of `chip`,

    ẋ = A x + B_power P + B_boundary T_b,

with `conductance` turning each place two *Tiles* meet into a conductance.

- **`x`** is the temperature of each *Tile* whose temperature evolves, `1:nstates(chip)`.
- **`P`** is the power on each *Tile*, `1:ntiles(chip)`, in W. Power on a *Boundary Tile*
  raises no temperature: its column of `B_power` is zero.
- **`T_b`** is the temperature of each *Boundary Tile*, `nstates(chip)+1:ntiles(chip)`, in
  order. The model is linear, so `x` is in whatever scale `T_b` is written in, kelvin or
  degrees Celsius.
- **`capacity`** is each state's heat capacity, in J/K: its *Material*'s density times its
  specific heat times its *Area* times its *Layer*'s thickness.

`A`, `B_power` and `B_boundary` are sparse, `A` in K/s per K, `B_power` in K/s per W and
`B_boundary` in K/s per K. Every *Boundary Tile* touching a state warms it when it is hotter:
`B_boundary`'s entries are not negative. The model is not discretized.

The documents' lengths are read as millimetres, and every *Material* property as SI.

# Errors

Throws `ArgumentError` where `conductance` returns a conductance that is not finite and
positive, naming the two *Tiles*.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal: thermal

julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip) = compile(description, floorplan);

julia> (; A, B_power, B_boundary) = thermal(chip);

julia> size(A), size(B_power), size(B_boundary)
((4, 4), (4, 5), (4, 1))

julia> x = -(Matrix(A) \\ (B_boundary * [25.0]));   # no power: the steady state

julia> round.(x; digits=6)
4-element Vector{Float64}:
 25.0
 25.0
 25.0
 25.0
```
"""
function thermal(chip::CompiledChip; conductance::AbstractConductanceModel=OneDimensional())
    tiles = _tiles(chip)
    Γ = _conductance_matrix(conductance, chip, tiles)
    n, N = nstates(chip), ntiles(chip)
    capacity = [t.density * t.specific_heat * t.area * t.thickness for t in tiles[1:n]]
    inverse = Diagonal(inv.(capacity))
    # Γ holds each Tile's total conductance on its diagonal and minus each pair's off it, so
    # the energy balance Θ ẋ = -Γ_ss x - Γ_sb T_b + P puts a minus on both blocks.
    A = -(inverse * Γ[1:n, 1:n])
    B_power = sparse(1:n, 1:n, inv.(capacity), n, N)
    B_boundary = -(inverse * Γ[1:n, (n + 1):N])
    return (; A, B_power, B_boundary, capacity)
end

"""
    _conductance_matrix(model::AbstractConductanceModel, chip::CompiledChip, tiles)
        -> SparseMatrixCSC{Float64,Int}

Return the conductance matrix over every *Tile* of `chip`, with `tiles` what `model` is
passed for each: minus each pair's conductance off the diagonal, and each *Tile*'s total on
it, so every row sums to zero. Edges joining two *Boundary Tiles* are left out.

# Errors

Throws `ArgumentError` where `model` returns a conductance that is not finite and positive.
"""
function _conductance_matrix(model::AbstractConductanceModel, chip::CompiledChip, tiles)
    rows, columns, values = Int[], Int[], Float64[]
    function couple!(edge, g, method)
        (isfinite(g) && g > 0) || throw(
            ArgumentError(
                "`$(method)` returned $(g) W/K between Tiles $(edge.a) and $(edge.b) for " *
                "`$(repr(model))`; a conductance must be finite and positive",
            ),
        )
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
            lateral_conductance(model, _lateral_edge(edge), a, b),
            :lateral_conductance,
        )
    end
    for edge in edges(vertical(chip))
        a, b = tiles[edge.a], tiles[edge.b]
        a.boundary && b.boundary && continue
        g = vertical_conductance(model, _vertical_edge(edge), a, b, _interface(chip, edge))
        couple!(edge, g, :vertical_conductance)
    end
    # `sparse` adds entries at the same place, which is what two edges between one pair of
    # Tiles need: their conductances add.
    N = ntiles(chip)
    return sparse(rows, columns, values, N, N)
end

"""
    time_constants(model) -> Vector{Float64}
    time_constants(A::AbstractMatrix, capacity::AbstractVector) -> Vector{Float64}

Return the time constants of a thermal model, in seconds, one for each state, slowest
first: the `NamedTuple` [`thermal`](@ref) returns, or its `A` and `capacity`.

The slowest is how long the chip takes to settle; the fastest bounds the time step a
simulation may take. A group of states whose heat reaches no *Boundary Tile* has an
infinite time constant.

The cost is that of a dense symmetric eigenvalue problem: memory in the square of the number
of states, and time in its cube.

# Errors

Throws `DimensionMismatch` where `A` is not square with one row per entry of `capacity`.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal: thermal, time_constants

julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip) = compile(description, floorplan);

julia> round.(time_constants(thermal(chip)); sigdigits=4)
1-element Vector{Float64}:
 0.002664
```
"""
function time_constants(A::AbstractMatrix, capacity::AbstractVector)
    n = length(capacity)
    size(A) == (n, n) || throw(
        DimensionMismatch(
            "`A` is $(size(A)), where $(length(capacity)) capacities need ($n, $n)"
        ),
    )
    # A = -Θ⁻¹Γ with Γ symmetric, so Θ^½ (-A) Θ^-½ = Θ^-½ Γ Θ^-½ is symmetric and has the
    # rates of A, negated: real, and found by the symmetric solver.
    root = sqrt.(Float64.(capacity))
    scaled = Matrix{Float64}(undef, n, n)
    for j in 1:n, i in 1:n
        scaled[i, j] = -A[i, j] * root[i] / root[j]
    end
    rates = eigvals(Symmetric(scaled))
    return sort!(inv.(rates); rev=true)
end

time_constants(model::NamedTuple) = time_constants(model.A, model.capacity)

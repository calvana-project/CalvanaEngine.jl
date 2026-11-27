# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TilePower

The power on every *Tile*, in W, by *Tile* number: what [`tile_power`](@ref) returns. Read its
fields `dynamic`, `static` and `total`, each a vector over the *Tiles*, for one *Step*, or a
*Tiles* × *Steps* matrix, column `j` *Step* `j`. It holds, in the field `chip`, the chip the
power was computed on, which the reports it is given to compare by identity with their own.
"""
struct TilePower{
    D<:AbstractVecOrMat{Float64},S<:AbstractVecOrMat{Float64},T<:AbstractVecOrMat{Float64}
}
    "The dynamic power on every *Tile*, in W."
    dynamic::D
    "The static power on every *Tile*, in W."
    static::S
    "The dynamic and the static power on every *Tile*, summed, in W."
    total::T
    "The `CompiledChip` the power was computed on, compared by identity; it carries no data."
    chip::CompiledChip
end

function Base.show(io::IO, tp::TilePower)
    print(io, "TilePower: ", size(tp.total, 1), " Tiles")
    tp.total isa AbstractMatrix && print(io, ", ", size(tp.total, 2), " Steps")
    return nothing
end

"""
    tile_power(chip_power::ChipPower, p_dynamic, p_static) -> TilePower

Return the power on every *Tile* of `chip_power`'s chip, in W: `p_dynamic`, the power of each
dynamic *Channel*, and `p_static`, of each static *Channel*, in W, carried to the *Tiles*
through [`dynamic_map`](@ref) and [`static_map`](@ref). Both are vectors, for one *Step*, or
*Channels* × *Steps* matrices of as many columns, for every *Step*.

Note that a *Channel*'s power is the power of one whole *Leaf*: each *Tile* of a *Leaf* takes
its share by *Area*, and a dynamic *Channel* several *Leaves* share is drawn by each of them,
so the *Tiles* do not sum to the *Channels*.

Checks only the lengths: a vector of another chip of the same length passes. Allocates the
three parts, a *Tiles* × *Steps* matrix each given matrices.

# Errors

Throws `DimensionMismatch` where `p_dynamic` or `p_static` does not have a row for each of
its *Channels*, or where one is a vector and the other a matrix, or two matrices differ in
their columns.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: tile_power

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE, activity: COMPUTE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> chip_power = build_power(chip, align_power_models(catalog, power_model_library()));

julia> tp = tile_power(chip_power, [2.0], fill(0.1, 4))   # 2 W dynamic; 0.1 W leakage at each Tile
TilePower: 5 Tiles

julia> tp.total   # a quarter of each, the core's, on each Tile; the air last, warmed by nothing
5-element Vector{Float64}:
 0.525
 0.525
 0.525
 0.525
 0.0
```
"""
function tile_power(
    chip_power::ChipPower,
    p_dynamic::AbstractVecOrMat{<:Real},
    p_static::AbstractVecOrMat{<:Real},
)
    D, S = dynamic_map(chip_power), static_map(chip_power)
    _check_channels(p_dynamic, size(D, 2), "dynamic")
    _check_channels(p_static, size(S, 2), "static")
    _check_same_steps(p_dynamic, p_static)
    dynamic, static = D * p_dynamic, S * p_static
    return TilePower(dynamic, static, dynamic + static, chip_power.chip)
end

"""
    _check_channels(p, channels::Int, kind::String) -> Nothing

Throw `DimensionMismatch` unless `p` has a row for each of the `channels` *Channels* of
its `kind`.
"""
function _check_channels(p::AbstractVecOrMat, channels::Int, kind::String)
    size(p, 1) == channels || throw(
        DimensionMismatch(
            "the $(kind) power has $(size(p, 1)) rows; the chip has $(channels) $(kind) " *
            "Channels, one row each",
        ),
    )
    return nothing
end

"""
    _check_same_steps(p_dynamic, p_static) -> Nothing

Throw `DimensionMismatch` unless both are vectors, or both matrices of as many columns.
"""
_check_same_steps(::AbstractVector, ::AbstractVector) = nothing
function _check_same_steps(p_dynamic::AbstractMatrix, p_static::AbstractMatrix)
    size(p_dynamic, 2) == size(p_static, 2) || throw(
        DimensionMismatch(
            "the dynamic power has $(size(p_dynamic, 2)) Steps and the static " *
            "$(size(p_static, 2)); give both for the same Steps",
        ),
    )
    return nothing
end
function _check_same_steps(p_dynamic::AbstractVecOrMat, p_static::AbstractVecOrMat)
    return throw(
        DimensionMismatch(
            "the dynamic power is a $(ndims(p_dynamic) == 1 ? "vector" : "matrix") and " *
            "the static a $(ndims(p_static) == 1 ? "vector" : "matrix"); give both as " *
            "vectors, for one Step, or both as matrices, for every Step",
        ),
    )
end

"""
    power_density(chip::CompiledChip, tp::TilePower) -> NamedTuple
    power_density(chip::CompiledChip, tile_watts::AbstractVecOrMat) -> AbstractVecOrMat

Return the power on every *Tile* of `chip` per square metre of its *Area*, in W/m²: of each
part of `tp`, as `(; dynamic, static, total)`, or of `tile_watts`, in W, a vector over the
*Tiles* or a *Tiles* × *Steps* matrix, in the same shape. Allocates the result.

# Errors

- Throws `ArgumentError` where `tp` was computed on another chip than `chip`.
- Throws `DimensionMismatch` where `tile_watts` does not have a row for each *Tile*.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: power_density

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

julia> (; chip) = compile_chip(description, floorplan);   # a core of 10 mm × 10 mm cut in four

julia> power_density(chip, [0.6, 0.6, 0.6, 0.6, 0.0])   # 0.6 W on 25 mm², none on the air
5-element Vector{Float64}:
 24000.0
 24000.0
 24000.0
 24000.0
     0.0
```
"""
function power_density(chip::CompiledChip, tile_watts::AbstractVecOrMat{<:Real})
    areas = _tile_areas(chip)
    size(tile_watts, 1) == length(areas) || throw(
        DimensionMismatch(
            "the power has $(size(tile_watts, 1)) rows; the chip has $(length(areas)) " *
            "Tiles, one row each",
        ),
    )
    return tile_watts ./ areas
end

function power_density(chip::CompiledChip, tp::TilePower)
    _check_chip(tp, chip)
    return (;
        dynamic=power_density(chip, tp.dynamic),
        static=power_density(chip, tp.static),
        total=power_density(chip, tp.total),
    )
end

"""
    _tile_areas(chip::CompiledChip) -> Vector{Float64}

Return every *Tile*'s *Area*, in m², by *Tile* number.
"""
function _tile_areas(chip::CompiledChip)
    return [area(r) for r in regions(chip)] .* metres_per_unit(chip)^2
end

"""
    _check_chip(tp::TilePower, chip::CompiledChip) -> Nothing

Throw `ArgumentError` unless `tp` was computed on `chip`, compared by identity.
"""
function _check_chip(tp::TilePower, chip::CompiledChip)
    tp.chip === chip || throw(
        ArgumentError(
            "the power was computed on another chip: compute it with this chip's power, " *
            "or give this chip's own",
        ),
    )
    return nothing
end

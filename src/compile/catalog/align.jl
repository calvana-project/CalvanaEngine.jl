# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Aligned{T,V} <: AbstractVector{Union{V,Nothing}}

The values a caller holds by name, put in the order of the codes of one kind of name, `T`,
in one compiled chip: entry `k` is the value of the `k`-th name. [`align`](@ref) returns
it. It reads as a vector, and holds in the field `chip` the chip whose codes it follows.
"""
struct Aligned{T<:AbstractTypedSymbol,V} <: AbstractVector{Union{V,Nothing}}
    "The chip whose codes the values follow."
    chip::CompiledChip
    "Each name's value, by code, or `nothing` for a name no *Tile* has and the caller left out."
    values::Vector{Union{V,Nothing}}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type. `V`
    # is given, not inferred: a vector of `Union{V,Nothing}` does not determine `V` when
    # every entry is `nothing`.
    function Aligned{T,V}(chip::CompiledChip, values::Vector{Union{V,Nothing}}) where {T,V}
        return new{T,V}(chip, values)
    end
end

Base.size(aligned::Aligned) = size(aligned.values)
Base.getindex(aligned::Aligned, code::Int) = aligned.values[code]
Base.IndexStyle(::Type{<:Aligned}) = IndexLinear()

"""
    align(catalog::CompiledCatalog, T, values::AbstractDict{Symbol}) -> AbstractVector

Put `values`, keyed by name, in the order of the codes of names of type `T` in the chip of
`catalog`, so that entry `k` is the value of the name with code `k`. `T` is the kind of
name: `PowerModel`, `VoltageDomain`, `ClockDomain` or `Class`, since one name may be
declared as two kinds.

The result reads as a vector and holds, in the field `chip`, the chip of `catalog`. Names in
`values` that the chip does not declare are ignored. A declared name that no *Tile* has, and that `values` leaves out, has
`nothing` as its entry.

# Errors

Throws `ArgumentError` naming every name of type `T` that some *Tile* has and `values` does
not.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {power_models: [cmos, dram]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree: [{block: CORE, power_model: cmos}, {block: HBM, power_model: dram}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /CORE, footprint: [0, 0, 10, 10]}
             - {path: /HBM, footprint: [12, 0, 20, 10]}
       \"\"\");

julia> (; catalog) = compile(description, floorplan);

julia> models = align(catalog, PowerModel, Dict(:dram => 2.5, :cmos => 1.0, :unused => 0.0));

julia> models[1], models[2]    # cmos has code 1, dram code 2: the names sorted
(1.0, 2.5)

julia> align(catalog, PowerModel, Dict(:cmos => 1.0))
ERROR: ArgumentError: no value for the PowerModel `:dram`, which tiles of this chip have; the values given name `:cmos`
[...]
```
"""
function align(
    catalog::CompiledCatalog, ::Type{T}, values::AbstractDict{Symbol,V}
) where {T<:AbstractTypedSymbol,V}
    table = _codes(catalog, T)
    used = sort!(unique(filter(!iszero, table.codes)))
    absent = [
        table.names[code].name for code in used if !haskey(values, table.names[code].name)
    ]
    isempty(absent) || throw(
        ArgumentError(
            "no value for the $(nameof(T)) " *
            join(("`:$(name)`" for name in absent), ", ") *
            ", which tiles of this chip have; the values given name " *
            join(("`:$(name)`" for name in sort!(collect(keys(values)))), ", "),
        ),
    )
    aligned = Union{V,Nothing}[get(values, name.name, nothing) for name in table.names]
    return Aligned{T,V}(catalog.chip, aligned)
end

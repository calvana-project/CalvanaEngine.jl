# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Aligned{T,V} <: AbstractVector{Union{V,Nothing}}

The values a caller holds by name, put in the order of the codes of one kind of name, `T`,
in one compiled chip: entry `k` is the value of the `k`-th name. [`align`](@ref) returns
it. It reads as a vector, and holds in the field `chip` the chip whose codes it follows.
"""
struct Aligned{T<:AbstractTypedSymbol,V} <: AbstractVector{Union{V,Nothing}}
    # Held only to verify, by identity, that the values were aligned for the chip a stage is
    # given; never read for anything else. A stage that needs a fact of the chip is given the
    # chip, or the fact moves to where the stage reads it.
    "The chip whose codes the values follow."
    chip::CompiledChip
    "Each name's value, by code, or `nothing` for a name no *Tile* has and the caller left out."
    values::Vector{Union{V,Nothing}}
end

Base.size(aligned::Aligned) = size(aligned.values)
Base.getindex(aligned::Aligned, code::Int) = aligned.values[code]
Base.IndexStyle(::Type{<:Aligned}) = IndexLinear()

"""
    align(catalog::CompiledCatalog, T, values::AbstractDict{Symbol}) -> AbstractVector

Put `values`, keyed by name, in the order of the codes of names of type `T` in the chip of
`catalog`, so that entry `k` is the value of the name with code `k`. `T` is the kind of
name: `PowerModelType`, `VoltageDomain`, `ClockDomain` or `Class`, since one name may be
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
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [cmos, dram]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: cmos}
         - {block: HBM, voltage_domain: VDD, power_model: dram}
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

julia> by_code = align(catalog, PowerModelType, Dict(:dram => 2.5, :cmos => 1.0, :unused => 0.0));

julia> by_code[1], by_code[2]    # cmos has code 1, dram code 2: the names sorted
(1.0, 2.5)

julia> align(catalog, PowerModelType, Dict(:cmos => 1.0))
ERROR: ArgumentError: no value for the PowerModelType `:dram`, which tiles of this chip have; the values given name `:cmos`
[...]
```
"""
function align(
    catalog::CompiledCatalog, ::Type{T}, values::AbstractDict{Symbol,V}
) where {T<:AbstractTypedSymbol,V}
    table = _codes(catalog, T)
    used = _used(table.codes)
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

"""
    AlignedStreams <: AbstractVector{Pair}

Workloads paired with the *Streams* each runs, every *Stream* given by its *Activity*'s code
in one compiled chip, as [`align`](@ref)`(catalog, ActivityName, workloads)` returns them.
It reads as the pairs, `[trace => [1 => (at_end = :restart,)], library => [2, 3]]`, and
holds in the field `chip` the chip whose codes they follow.
"""
struct AlignedStreams <: AbstractVector{Pair}
    # Held only to verify, by identity, as `Aligned`'s chip is; never read for anything else.
    "The chip whose codes the *Streams* follow."
    chip::CompiledChip
    "Each workload paired with its *Streams*, each a code, or a code and its settings."
    pairs::Vector{Pair}
end

Base.size(aligned::AlignedStreams) = size(aligned.pairs)
Base.getindex(aligned::AlignedStreams, i::Int) = aligned.pairs[i]
Base.IndexStyle(::Type{AlignedStreams}) = IndexLinear()

"""
    align(catalog::CompiledCatalog, ActivityName, workloads::AbstractVector{<:Pair})
        -> AlignedStreams

Give the *Streams* of `workloads`, each workload paired with the *Streams* it runs by name,
by their *Activities*' codes in the chip of `catalog`, for
[`workload`](@ref CalvanaEngine.Workload.workload) and the tools that take a chip. A
*Stream* is a name, `:COMPUTE`, or a name and its settings, `:COMPUTE => (at_end =
:restart,)`; each keeps its form and its place, its name replaced by its code. The result
holds, in the field `chip`, the chip of `catalog`.

# Errors

Throws one `ArgumentError` naming every *Stream* that names no *Activity* the chip declares,
and every *Stream* listed more than once, since each is run by one workload, once; and an
`ArgumentError` for a *Stream* given as neither a name nor a name and its settings.

# Examples
```jldoctest
julia> using CalvanaEngine.Vocabulary: ActivityName

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE, IO, MEMORY]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE, activity: [COMPUTE, IO, MEMORY]}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; catalog) = compile(description, floorplan);

julia> aligned = align(catalog, ActivityName, [:trace => [:COMPUTE => (at_end = :restart,)],
                                               :library => [:MEMORY, :IO]]);

julia> collect(aligned)    # COMPUTE 1, IO 2, MEMORY 3
2-element Vector{Pair}:
   :trace => Any[1 => (at_end = :restart,)]
 :library => Any[3, 2]

julia> align(catalog, ActivityName, [:trace => [:COMPUTE, :CACHE], :library => [:COMPUTE]])
ERROR: ArgumentError: the Streams `:CACHE` name no Activity of the chip, which declares `COMPUTE`, `IO`, `MEMORY`; the Streams `:COMPUTE` are listed more than once, and each is run once, by one workload
[...]
```
"""
function align(
    catalog::CompiledCatalog, ::Type{ActivityName}, workloads::AbstractVector{<:Pair}
)
    names = catalog.indices.activities.names
    code = Dict(name.name => c for (c, name) in enumerate(names))
    seen, unknown, twice = Set{Symbol}(), Symbol[], Symbol[]
    aligned = Pair[]
    for (w, streams) in workloads
        given = []
        for stream in streams
            name, settings = _stream(stream)
            name in seen ? push!(twice, name) : push!(seen, name)
            c = get(code, name, nothing)
            c === nothing && (push!(unknown, name); continue)
            push!(given, settings === nothing ? c : c => settings)
        end
        push!(aligned, w => given)
    end
    listing(streams) = join(("`:$(name)`" for name in unique(streams)), ", ")
    problems = String[]
    isempty(unknown) || push!(
        problems,
        "the Streams $(listing(unknown)) name no Activity of the chip, which declares " *
        _listing(getfield.(names, :name)),
    )
    isempty(twice) || push!(
        problems,
        "the Streams $(listing(twice)) are listed more than once, and each is run once, " *
        "by one workload",
    )
    isempty(problems) || throw(ArgumentError(join(problems, "; ")))
    return AlignedStreams(catalog.chip, aligned)
end

"""
    _stream(stream) -> Tuple{Symbol,Union{Nothing,NamedTuple}}

Return a *Stream* given by name as its name and its settings, `nothing` where it is given
none; throw `ArgumentError` where it is neither a name nor a name and its settings.
"""
_stream(name::Symbol) = (name, nothing)
_stream(stream::Pair{Symbol,<:NamedTuple}) = (first(stream), last(stream))
function _stream(stream)
    return throw(
        ArgumentError(
            "a Stream is given as $(_as_written(stream)); give its name, such as " *
            "`:COMPUTE`, or its name and settings, such as " *
            "`:COMPUTE => (at_end = :restart,)`",
        ),
    )
end

"""
    _activity_names(catalog::CompiledCatalog) -> Vector{Symbol}

Return the names of the *Activities* the chip of `catalog` declares, in the order of their
codes.
"""
function _activity_names(catalog::CompiledCatalog)
    return [n.name for n in catalog.indices.activities.names]
end

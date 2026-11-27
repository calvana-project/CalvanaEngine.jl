# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CompiledCatalog

The names of a compiled chip, and the *Tile* numbers each one has.
[`compile_chip`](@ref CalvanaEngine.Compile.compile_chip) returns one.

Ask it which *Tiles* something is with [`tiles`](@ref), and what a *Tile* is with
[`leafpath`](@ref), [`layername`](@ref), `voltage_domain`, `clock_domain`, `domain_of` and
`activities`.
Every answer about a *Tile* is a name, never a `Node` or a `Layer`: the catalog holds no
tree and no *Stack*.

It holds, in the field `chip`, the chip compiled with it, and what [`align`](@ref) makes from
it holds that chip too.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VC_CORE, VC_IO]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree:
         - socket: S0
           voltage_domain: VC_CORE
           contains: [{block: CORE}, {block: HBM, voltage_domain: VC_IO}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
             - {path: /S0/HBM, footprint: [12, 0, 20, 10]}
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> catalog
CompiledCatalog: 6 Tiles, 3 Nodes

julia> catalog.chip === chip
true
```
"""
struct CompiledCatalog
    "The chip compiled with this catalog."
    chip::CompiledChip
    "Every *Tile*'s names and numbers, as compiling numbered them."
    indices::TileIndices
end

function Base.show(io::IO, catalog::CompiledCatalog)
    print(
        io,
        "CompiledCatalog: ",
        length(catalog.indices.layers),
        " Tiles, ",
        length(catalog.indices.node_tiles),
        " Nodes",
    )
    return nothing
end

"""
    tiles(catalog::CompiledCatalog, x) -> AbstractVector{Int}

Return the numbers of the *Tiles* that `x` has, sorted. `x` is one of:

- a *Path*, as a string or a `NodePath`, or a `Node`: the *Tiles* of every *Leaf* at or
  below it. A *Path* is read from the *Root*, with or without its leading `/`;
- a vector of `Node`s, such as `select` returns: the *Tiles* of each, together;
- a *Layer*'s name, as a `Symbol`: every *Tile* on that *Layer*;
- a voltage domain, clock domain, power model or class, such as `VoltageDomain(:VC_CORE)`:
  every *Tile* whose *Leaf* has it. A name declared that no *Tile* has gives no *Tiles*;
- an *Activity*, such as `ActivityName(:COMPUTE)`: every *Tile* whose *Leaf* runs it, none
  where no *Leaf* does.

Read the result; do not modify it.

# Errors

Throws `ArgumentError` for a *Path* that names no *Node* of the chip, a *Layer* the chip
does not have, or a name its *Vocabulary* does not declare.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VC_CORE, VC_IO]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree:
         - socket: S0
           voltage_domain: VC_CORE
           contains: [{block: CORE}, {block: HBM, voltage_domain: VC_IO}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
             - {path: /S0/HBM, footprint: [12, 0, 20, 10]}
       \"\"\");

julia> (; catalog) = compile_chip(description, floorplan);

julia> tiles(catalog, "/S0/CORE")
4-element Vector{Int64}:
 1
 2
 3
 4

julia> tiles(catalog, VoltageDomain(:VC_IO))
1-element Vector{Int64}:
 5

julia> tiles(catalog, "/S0/CPU")
ERROR: ArgumentError: `/S0/CPU` names no node of the compiled chip; `/S0` holds `CORE`, `HBM`
[...]
```
"""
function tiles(catalog::CompiledCatalog, path::NodePath)
    absolute = NodePath(path.segments, true)
    ranges = get(catalog.indices.node_tiles, absolute, nothing)
    ranges === nothing && throw(ArgumentError(_unknown_path(catalog, absolute)))
    return collect(Int, Iterators.flatten(ranges))
end

tiles(catalog::CompiledCatalog, path::AbstractString) = tiles(catalog, NodePath(path))
tiles(catalog::CompiledCatalog, node::Node) = tiles(catalog, NodePath(node))

function tiles(catalog::CompiledCatalog, nodes::AbstractVector{Node})
    found = Int[]
    for node in nodes
        append!(found, tiles(catalog, node))
    end
    return unique!(sort!(found))
end

function tiles(catalog::CompiledCatalog, layer::Symbol)
    found = findall(==(layer), catalog.indices.layers)
    isempty(found) && throw(
        ArgumentError(
            "the compiled chip has no layer `$(layer)`; it has " *
            _listing(sort!(unique(catalog.indices.layers))),
        ),
    )
    return found
end

function tiles(catalog::CompiledCatalog, name::AbstractTypedSymbol)
    table = _codes(catalog, typeof(name))
    return findall(==(_code(table.names, name)), table.codes)
end

function tiles(catalog::CompiledCatalog, name::ActivityName)
    sets = catalog.indices.activities
    return rowvals(sets.map)[nzrange(sets.map, _code(sets.names, name))]
end

"""
    _code(names::Vector{T}, name::T) -> Int

Return the code of `name`, its position in `names`. Throws `ArgumentError` where `names`,
every name of its kind the chip's *Vocabulary* declares, does not hold it, naming them.
"""
function _code(names::Vector{T}, name::T) where {T<:AbstractTypedSymbol}
    code = findfirst(==(name), names)
    code === nothing && throw(
        ArgumentError(
            "the chip's vocabulary declares no $(nameof(T)) `:$(name.name)`; it declares " *
            _listing(getfield.(names, :name)),
        ),
    )
    return code
end

"""
    leafpath(catalog::CompiledCatalog, tile::Integer) -> Union{NodePath,Nothing}

Return the *Path* of the *Leaf* that `tile` belongs to, or `nothing` for a *Tile* of a
*Layer* without *Footprints*, which belongs to no *Leaf*.

Throws `BoundsError` for a number that is no *Tile*.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         copper: {conductivity: 400, density: 8960, specific_heat: 385}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: SINK, material: copper, thickness: 5, on: DIE}
         - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - {layer: SINK, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [1, 1, 9, 9]}]
       \"\"\");

julia> (; catalog) = compile_chip(description, floorplan);

julia> leafpath(catalog, 1)
NodePath("/CORE")

julia> leafpath(catalog, 2) === nothing
true

julia> layername(catalog, 2)
:SINK
```
"""
leafpath(catalog::CompiledCatalog, tile::Integer) = catalog.indices.leaves[tile]

"""
    layername(catalog::CompiledCatalog, tile::Integer) -> Symbol

Return the name of the *Layer* that `tile` is on.

Throws `BoundsError` for a number that is no *Tile*. See [`leafpath`](@ref) for an example.
"""
layername(catalog::CompiledCatalog, tile::Integer) = catalog.indices.layers[tile]

"""
    domain_of(catalog::CompiledCatalog, T, tile::Integer) -> Union{T,Nothing}

Return the *Domain* of type `T`, `VoltageDomain`, `ClockDomain` or `PowerModelType`, that
`tile` is in: the *Domain* its *Leaf* is in, as the tree resolved it when the chip was
compiled. Returns `nothing` for a *Tile* with no *Leaf*, or whose *Leaf* is in no *Domain*
of that type. `voltage_domain(catalog, tile)`, `clock_domain(catalog, tile)` and
`power_model(catalog, tile)` are the same for one type.

Throws `BoundsError` for a number that is no *Tile*, and `ArgumentError` for a `T` that is
no *Domain* type.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VC_CORE]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE, voltage_domain: VC_CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [1, 1, 9, 9]}]
       \"\"\");

julia> (; catalog) = compile_chip(description, floorplan);

julia> voltage_domain(catalog, 1)
VoltageDomain(:VC_CORE)

julia> clock_domain(catalog, 1)
ClockDomain(:CLK)
```
"""
function domain_of(
    catalog::CompiledCatalog, ::Type{T}, tile::Integer
) where {T<:AbstractTypedSymbol}
    T in (VoltageDomain, ClockDomain, PowerModelType) || throw(
        ArgumentError(
            "`$(_as_written(T))` is not a domain type; a tile's domain is a " *
            "VoltageDomain, a ClockDomain or a PowerModelType",
        ),
    )
    table = _codes(catalog, T)
    code = table.codes[tile]
    return iszero(code) ? nothing : table.names[code]
end

function voltage_domain(catalog::CompiledCatalog, tile::Integer)
    return domain_of(catalog, VoltageDomain, tile)
end
function clock_domain(catalog::CompiledCatalog, tile::Integer)
    return domain_of(catalog, ClockDomain, tile)
end
function power_model(catalog::CompiledCatalog, tile::Integer)
    return domain_of(catalog, PowerModelType, tile)
end

"""
    activities(catalog::CompiledCatalog, tile::Integer) -> Vector{ActivityName}

Return the *Activities* `tile` runs, sorted: those its *Leaf* runs, as the tree resolved
them when the chip was compiled; none for a *Tile* with no *Leaf*. Throws `BoundsError` for
a number that is no *Tile*.

# Examples
```jldoctest
julia> using CalvanaEngine.Tree: activities

julia> using CalvanaEngine.Vocabulary: ActivityName

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE, IO]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       activities: {IO: "/CORE"}
       tree: [{block: CORE, activity: COMPUTE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; catalog) = compile_chip(description, floorplan);

julia> activities(catalog, 1)    # COMPUTE by attribute, IO by membership
2-element Vector{ActivityName}:
 ActivityName(:COMPUTE)
 ActivityName(:IO)

julia> activities(catalog, 2)    # the ambient's Tile runs none
ActivityName[]
```
"""
function activities(catalog::CompiledCatalog, tile::Integer)
    sets = catalog.indices.activities
    return sets.names[findall(sets.map[tile, :])]
end

"""
    _codes(catalog::CompiledCatalog, T) -> TileCodes{T}

Return the codes `catalog` holds for names of type `T`.
"""
_codes(catalog::CompiledCatalog, ::Type{VoltageDomain}) = catalog.indices.voltage_domains
_codes(catalog::CompiledCatalog, ::Type{ClockDomain}) = catalog.indices.clock_domains
_codes(catalog::CompiledCatalog, ::Type{PowerModelType}) = catalog.indices.power_models
_codes(catalog::CompiledCatalog, ::Type{Class}) = catalog.indices.classes

function declared_symbols(catalog::CompiledCatalog, ::Type{ActivityName})
    return Symbol[n.name for n in catalog.indices.activities.names]
end
function declared_symbols(
    catalog::CompiledCatalog, ::Type{T}
) where {T<:AbstractTypedSymbol}
    return Symbol[n.name for n in _codes(catalog, T).names]
end
function declared_symbols(catalog::CompiledCatalog, ::Type{Layer})
    # Every Layer has a Tile, so each code's name is read from one of its Tiles.
    chip = catalog.chip
    names = Vector{Symbol}(undef, nlayers(chip))
    for tile in 1:ntiles(chip)
        names[layer(chip, tile)] = layername(catalog, tile)
    end
    for code in eachindex(names)
        isassigned(names, code) || throw(
            AssertionError(
                "the Layer of code $(code) has no Tile; compile gives every one a Tile"
            ),
        )
    end
    return names
end

"""
    describe(catalog, T, code::Integer) -> String
    describe(catalog, tile::Integer) -> String

Return the name of the code `code` among the names of type `T` in the chip of `catalog`,
with its kind and code, for a message: `IO (Activity 2)`, `CLK_MEM (clock domain 2)`. `T` is
`ActivityName`, `ClockDomain`, `VoltageDomain`, `PowerModelType` or `Class`. Where `catalog`
is `nothing`, or declares no name of that code, only the kind and the code: `Activity 2`.

With no type, a bare number is a *Tile*, as for [`leafpath`](@ref) and [`layername`](@ref):
its *Leaf* and its *Layer*, `/CORE/ALU on DIE (Tile 5)`, or only its *Layer* where it has no
*Leaf*, `SINK (Tile 2)`; without a catalog, `Tile 5`.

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

julia> (; catalog) = compile_chip(description, floorplan);

julia> describe(catalog, PowerModelType, 2)    # the names sorted: cmos is code 1, dram code 2
"dram (power model 2)"

julia> describe(nothing, PowerModelType, 2)    # no catalog: only the kind and the code
"power model 2"

julia> describe(catalog, 1)    # a Tile: its Leaf, its Layer and its number
"/CORE on DIE (Tile 1)"

julia> describe(catalog, 3)    # the ambient's Tile has no Leaf
"AMBIENT (Tile 3)"
```
"""
function describe(
    catalog::CompiledCatalog, ::Type{T}, code::Integer
) where {T<:AbstractTypedSymbol}
    names = declared_symbols(catalog, T)
    checkbounds(Bool, names, code) || return describe(nothing, T, code)
    return "$(names[code]) ($(_kind(T)) $(code))"
end
function describe(::Nothing, ::Type{T}, code::Integer) where {T<:AbstractTypedSymbol}
    return "$(_kind(T)) $(code)"
end
function describe(catalog::CompiledCatalog, tile::Integer)
    checkbounds(Bool, catalog.indices.layers, tile) || return describe(nothing, tile)
    layer, leaf = layername(catalog, tile), leafpath(catalog, tile)
    place = isnothing(leaf) ? string(layer) : "$(string(leaf)) on $(layer)"
    return "$(place) (Tile $(tile))"
end
describe(::Nothing, tile::Integer) = "Tile $(tile)"

"""
    _kind(T::Type{<:AbstractTypedSymbol}) -> String

Return the words for the kind of name `T` holds, as a message writes them.
"""
_kind(::Type{ActivityName}) = "Activity"
_kind(::Type{ClockDomain}) = "clock domain"
_kind(::Type{VoltageDomain}) = "voltage domain"
_kind(::Type{PowerModelType}) = "power model"
_kind(::Type{Class}) = "class"

"""
    _unknown_path(catalog::CompiledCatalog, path::NodePath) -> String

Return the message for an absolute `path` that names no *Node* of `catalog`: the deepest
*Node* along it, and what that *Node* holds; for the root, what the root holds.
"""
function _unknown_path(catalog::CompiledCatalog, path::NodePath)
    segments = path.segments
    # The root has no segments, so no parent to search from: it is named as the root.
    if isempty(segments)
        top = sort!([
            only(known.segments) for
            known in keys(catalog.indices.node_tiles) if length(known.segments) == 1
        ])
        return "`/` is the root, which is no node; it holds " * _listing(top)
    end
    depth = length(segments) - 1
    while depth > 0 &&
          !haskey(catalog.indices.node_tiles, NodePath(segments[1:depth], true))
        depth -= 1
    end
    parent = segments[1:depth]
    children = sort!([
        last(known.segments) for known in keys(catalog.indices.node_tiles) if
        length(known.segments) == depth + 1 && known.segments[1:depth] == parent
    ])
    holder = depth == 0 ? "the root" : "`$(string(NodePath(parent, true)))`"
    return "`$(string(path))` names no node of the compiled chip; $(holder) holds " *
           _listing(children)
end

"""
    _listing(names) -> String

Return `names` as a list in backticks, joined by commas, for an error message.
"""
_listing(names) = join(("`$(name)`" for name in names), ", ")

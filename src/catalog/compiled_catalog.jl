# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CompiledCatalog{C}

The names of a compiled chip, and the *Tile* numbers each one has, returned by
[`compile`](@ref CalvanaEngine.Compile.compile) beside the chip it describes.

Ask it which *Tiles* something is with [`tiles`](@ref), and what a *Tile* is with
[`leafpath`](@ref), [`layername`](@ref), `voltage_domain`, `clock_domain` and `domain_of`.
Every answer about a *Tile* is a name, never a `Node` or a `Layer`: the catalog holds no
tree and no *Stack*.

A catalog belongs to one compile: it holds the chip it was compiled with, of type `C`, in
the field `chip`, and what [`align`](@ref) makes from it is tied to that chip. Compiling
again gives a new chip and a new catalog, whose numbers may differ.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VC_CORE, VC_IO]}
       materials: {silicon: {conductivity: 150, density: 2330, specific_heat: 700}}
       stack: [{layer: DIE, material: silicon, thickness: 0.7, datum: true}]
       tree:
         - socket: S0
           voltage_domain: VC_CORE
           contains: [{block: CORE}, {block: HBM, voltage_domain: VC_IO}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
             - {path: /S0/HBM, footprint: [12, 0, 20, 10]}
       \"\"\");

julia> (; chip, catalog) = compile(description, floorplan);

julia> catalog
CompiledCatalog: 5 Tiles, 3 Nodes

julia> catalog.chip === chip
true
```
"""
struct CompiledCatalog{C}
    "The chip compiled with this catalog."
    chip::C
    "Each *Tile*'s *Leaf*, by *Tile* number, or `nothing` for a *Layer* without *Footprints*."
    leaves::Vector{Union{Nothing,NodePath}}
    "Each *Tile*'s *Layer*, by *Tile* number."
    layers::Vector{Symbol}
    "Each *Node*'s *Tiles*, by absolute *Path*: those that evolve, then those held fixed."
    node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}}
    "Each *Tile*'s voltage domain, as a code."
    voltage_domains::TileCodes{VoltageDomain}
    "Each *Tile*'s clock domain, as a code."
    clock_domains::TileCodes{ClockDomain}
    "Each *Tile*'s power model, as a code."
    power_models::TileCodes{PowerModel}
    "Each *Tile*'s class, as a code."
    classes::TileCodes{Class}

    # The chip's type is a parameter so that this module needs nothing from the module that
    # compiles: `Catalog` is loaded first, and `Compile` fills a catalog in.
    #
    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function CompiledCatalog(
        chip::C,
        leaves::Vector{Union{Nothing,NodePath}},
        layers::Vector{Symbol},
        node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}},
        voltage_domains::TileCodes{VoltageDomain},
        clock_domains::TileCodes{ClockDomain},
        power_models::TileCodes{PowerModel},
        classes::TileCodes{Class},
    ) where {C}
        return new{C}(
            chip,
            leaves,
            layers,
            node_tiles,
            voltage_domains,
            clock_domains,
            power_models,
            classes,
        )
    end
end

function Base.show(io::IO, catalog::CompiledCatalog)
    print(
        io,
        "CompiledCatalog: ",
        length(catalog.layers),
        " Tiles, ",
        length(catalog.node_tiles),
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
  every *Tile* whose *Leaf* has it. A name declared that no *Tile* has gives no *Tiles*.

Read the result; do not modify it.

# Errors

Throws `ArgumentError` for a *Path* that names no *Node* of the chip, a *Layer* the chip
does not have, or a name its *Vocabulary* does not declare.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VC_CORE, VC_IO]}
       materials: {silicon: {conductivity: 150, density: 2330, specific_heat: 700}}
       stack: [{layer: DIE, material: silicon, thickness: 0.7, datum: true}]
       tree:
         - socket: S0
           voltage_domain: VC_CORE
           contains: [{block: CORE}, {block: HBM, voltage_domain: VC_IO}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
             - {path: /S0/HBM, footprint: [12, 0, 20, 10]}
       \"\"\");

julia> (; catalog) = compile(description, floorplan);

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
    ranges = get(catalog.node_tiles, absolute, nothing)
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
    found = findall(==(layer), catalog.layers)
    isempty(found) && throw(
        ArgumentError(
            "the compiled chip has no layer `$(layer)`; it has " *
            _listing(sort!(unique(catalog.layers))),
        ),
    )
    return found
end

function tiles(catalog::CompiledCatalog, name::AbstractTypedSymbol)
    table = _codes(catalog, typeof(name))
    code = findfirst(==(name), table.names)
    code === nothing && throw(
        ArgumentError(
            "the chip's vocabulary declares no $(nameof(typeof(name))) `:$(name.name)`; " *
            "it declares " *
            _listing(getfield.(table.names, :name)),
        ),
    )
    return findall(==(code), table.codes)
end

"""
    leafpath(catalog::CompiledCatalog, tile::Integer) -> Union{NodePath,Nothing}

Return the *Path* of the *Leaf* that `tile` belongs to, or `nothing` for a *Tile* of a
*Layer* without *Footprints*, which belongs to no *Leaf*.

Throws `BoundsError` for a number that is no *Tile*.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         copper: {conductivity: 400, density: 8960, specific_heat: 385}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: SINK, material: copper, thickness: 5, on: DIE}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: SINK, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [1, 1, 9, 9]}]
       \"\"\");

julia> (; catalog) = compile(description, floorplan);

julia> leafpath(catalog, 1)
NodePath("/CORE")

julia> leafpath(catalog, 2) === nothing
true

julia> layername(catalog, 2)
:SINK
```
"""
leafpath(catalog::CompiledCatalog, tile::Integer) = catalog.leaves[tile]

"""
    layername(catalog::CompiledCatalog, tile::Integer) -> Symbol

Return the name of the *Layer* that `tile` is on.

Throws `BoundsError` for a number that is no *Tile*. See [`leafpath`](@ref) for an example.
"""
layername(catalog::CompiledCatalog, tile::Integer) = catalog.layers[tile]

"""
    domain_of(catalog::CompiledCatalog, T, tile::Integer) -> Union{T,Nothing}

Return the *Domain* of type `T`, `VoltageDomain` or `ClockDomain`, that `tile` is in: the
*Domain* its *Leaf* is in, as the tree resolved it when the chip was compiled. Returns
`nothing` for a *Tile* with no *Leaf*, or whose *Leaf* is in no *Domain* of that type.
`voltage_domain(catalog, tile)` and `clock_domain(catalog, tile)` are the same for one type.

Throws `BoundsError` for a number that is no *Tile*, and `ArgumentError` for a `T` that is
neither *Domain* type.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VC_CORE]}
       materials: {silicon: {conductivity: 150, density: 2330, specific_heat: 700}}
       stack: [{layer: DIE, material: silicon, thickness: 0.7, datum: true}]
       tree: [{block: CORE, voltage_domain: VC_CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [1, 1, 9, 9]}]
       \"\"\");

julia> (; catalog) = compile(description, floorplan);

julia> voltage_domain(catalog, 1)
VoltageDomain(:VC_CORE)

julia> clock_domain(catalog, 1) === nothing
true
```
"""
function domain_of(
    catalog::CompiledCatalog, ::Type{T}, tile::Integer
) where {T<:AbstractTypedSymbol}
    T === VoltageDomain ||
        T === ClockDomain ||
        throw(
            ArgumentError(
                "`$(T)` is not a domain type; a tile's domain is a VoltageDomain or a ClockDomain",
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

"""
    _codes(catalog::CompiledCatalog, T) -> TileCodes{T}

Return the codes `catalog` holds for names of type `T`.
"""
_codes(catalog::CompiledCatalog, ::Type{VoltageDomain}) = catalog.voltage_domains
_codes(catalog::CompiledCatalog, ::Type{ClockDomain}) = catalog.clock_domains
_codes(catalog::CompiledCatalog, ::Type{PowerModel}) = catalog.power_models
_codes(catalog::CompiledCatalog, ::Type{Class}) = catalog.classes

"""
    _unknown_path(catalog::CompiledCatalog, path::NodePath) -> String

Return the message for an absolute `path` that names no *Node* of `catalog`: the deepest
*Node* along it, and what that *Node* holds.
"""
function _unknown_path(catalog::CompiledCatalog, path::NodePath)
    segments = path.segments
    depth = length(segments) - 1
    while depth > 0 && !haskey(catalog.node_tiles, NodePath(segments[1:depth], true))
        depth -= 1
    end
    parent = segments[1:depth]
    children = sort!([
        last(known.segments) for known in keys(catalog.node_tiles) if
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

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TileCodes{T<:AbstractTypedSymbol}

Every *Tile*'s value of one kind of name, such as its voltage domain, as an integer code
into a table of the names of that kind.

- **`codes`** holds each *Tile*'s code, by *Tile* number: the position of its value in
  `names`, or `0` where it has none, as for a *Tile* of a *Layer* without *Footprints*.
- **`names`** holds every name the tree's *Vocabulary* declares as `T`, sorted, whether or
  not a *Tile* has it.
"""
struct TileCodes{T<:AbstractTypedSymbol}
    "Each *Tile*'s code, by *Tile* number: its value's position in `names`, or `0` for none."
    codes::Vector{Int32}
    "Every name the *Vocabulary* declares as `T`, sorted."
    names::Vector{T}

    # Narrows the arguments to the field types, as `TileIndices` does, so JET never analyses
    # a converting form with arguments of any type.
    function TileCodes(
        codes::Vector{Int32}, names::Vector{T}
    ) where {T<:AbstractTypedSymbol}
        return new{T}(codes, names)
    end
end

"""
    TileIndices

Every *Tile* of a chip, by number: what each is, and which numbers each name has. The table
from names to *Tile* numbers and back, as `LinearIndices` is from positions to indices.

The first three fields hold one entry per *Tile*, by its number:

- **`layers`** holds each *Tile*'s *Layer*.
- **`leaves`** holds each *Tile*'s *Leaf*, or `nothing` for a *Tile* of a *Layer* without
  *Footprints*, which its *Layer* names.
- **`regions`** holds each *Tile*'s *Region*, in the global *Frame*.
- **`nstates`** is the number of *Tiles* whose temperature evolves, those of finite
  capacity, numbered first. The *Tiles* after it have infinite capacity and a fixed
  temperature. A thermal model that keeps them in its state matrix gives them rows of
  zeros, since their capacity is infinite: they are states of the matrix there, but never
  ones that evolve, and `nstates` does not count them.
- **`node_tiles`** holds, for every *Node* but the *Root*, by *Path*, its *Tiles* among the
  first `nstates` and its *Tiles* among the rest, as two ranges, either of which may be
  empty.
- **`layer_tiles`** holds the *Tiles* of each *Layer* without *Footprints*, by name.
- **`voltage_domains`**, **`clock_domains`**, **`power_models`** and **`classes`** hold each
  *Tile*'s value of that kind, read from its *Leaf* as the tree resolves it, as
  [`TileCodes`](@ref). A *Tile* with no *Leaf*, or whose *Leaf* resolves no value of a kind,
  has code `0` for it.

Within each block, the *Leaves* come first, in the order of the tree, and each *Leaf*'s
*Tiles* are consecutive; then the *Tiles* of the *Layers* without *Footprints*. So every
*Node*'s *Tiles* in one block are one range.
"""
struct TileIndices
    "Each *Tile*'s *Layer*, by *Tile* number."
    layers::Vector{Symbol}
    "Each *Tile*'s *Leaf*, by *Tile* number, or `nothing` for a *Layer* without *Footprints*."
    leaves::Vector{Union{Nothing,NodePath}}
    "Each *Tile*'s *Region*, in the global *Frame*, by *Tile* number."
    regions::Vector{AARegion}
    "The number of *Tiles* whose temperature evolves, numbered first."
    nstates::Int
    "Each *Node*'s *Tiles*, by *Path*: its range among the first `nstates`, then among the rest."
    node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}}
    "The *Tiles* of each *Layer* without *Footprints*, by the *Layer*'s name."
    layer_tiles::Dict{Symbol,UnitRange{Int}}
    "Each *Tile*'s voltage domain, as a code."
    voltage_domains::TileCodes{VoltageDomain}
    "Each *Tile*'s clock domain, as a code."
    clock_domains::TileCodes{ClockDomain}
    "Each *Tile*'s power model, as a code."
    power_models::TileCodes{PowerModel}
    "Each *Tile*'s class, as a code."
    classes::TileCodes{Class}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function TileIndices(
        layers::Vector{Symbol},
        leaves::Vector{Union{Nothing,NodePath}},
        regions::Vector{AARegion},
        nstates::Int,
        node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}},
        layer_tiles::Dict{Symbol,UnitRange{Int}},
        voltage_domains::TileCodes{VoltageDomain},
        clock_domains::TileCodes{ClockDomain},
        power_models::TileCodes{PowerModel},
        classes::TileCodes{Class},
    )
        return new(
            layers,
            leaves,
            regions,
            nstates,
            node_tiles,
            layer_tiles,
            voltage_domains,
            clock_domains,
            power_models,
            classes,
        )
    end
end

"""
    _index_tiles(cells::_Cells, tree::ChipTree, stack::ChipStack;
                 leaf_order=_tree_order, layer_order=_elevation_order) -> TileIndices

Number the cells [`_split`](@ref) returns, one *Tile* per cell, code each *Tile*'s voltage
domain, clock domain, power model and class, and return them as a [`TileIndices`](@ref).

The *Tiles* of finite capacity are numbered first, then those of infinite capacity, a
*Leaf*'s included; each block in the same order:

- the *Leaves*, in the order `leaf_order(tree)` returns their *Paths*; each *Leaf*'s
  *Tiles* by *Layer*, in the order `layer_order(stack, layers)` returns them, and on one
  *Layer* in the order of its cells;
- then the *Layers* without *Footprints*, in the order `layer_order` returns them.

A *Layer* has infinite capacity where its *Material*'s density or specific heat is infinite.

# Errors

Throws `ArgumentError` if `leaf_order` separates the *Leaves* of one *Node*, whose *Tiles*
would then not be one range.
"""
function _index_tiles(
    cells::_Cells,
    tree::ChipTree,
    stack::ChipStack;
    leaf_order=_tree_order,
    layer_order=_elevation_order,
)
    by_leaf = Dict{NodePath,Dict{Symbol,Vector{AARegion}}}()
    for (layer, placed) in cells.leaves, (path, regions) in placed
        get!(Dict{Symbol,Vector{AARegion}}, by_leaf, path)[layer] = regions
    end
    order = leaf_order(tree)
    sequence = layer_order(stack, collect(union(keys(cells.leaves), keys(cells.layers))))
    layers, leaves, regions = Symbol[], Union{Nothing,NodePath}[], AARegion[]
    function add!(layer, leaf, region)
        push!(layers, layer)
        push!(leaves, leaf)
        push!(regions, region)
        return nothing
    end
    ranges = (Dict{NodePath,UnitRange{Int}}(), Dict{NodePath,UnitRange{Int}}())
    layer_tiles = Dict{Symbol,UnitRange{Int}}()
    nstates = 0
    for (block, fixed) in enumerate((false, true))
        in_block = [layer for layer in sequence if _infinite(stack, layer) == fixed]
        for path in order
            start = length(regions) + 1
            placed = get(by_leaf, path, nothing)
            if placed !== nothing
                for layer in in_block, region in get(placed, layer, AARegion[])
                    add!(layer, path, region)
                end
            end
            ranges[block][path] = start:length(regions)
        end
        for layer in in_block
            haskey(cells.layers, layer) || continue
            start = length(regions) + 1
            for region in cells.layers[layer]
                add!(layer, nothing, region)
            end
            layer_tiles[layer] = start:length(regions)
        end
        fixed || (nstates = length(regions))
    end
    node_tiles = Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}}()
    position = Dict(path => i for (i, path) in enumerate(order))
    for node in tree.root.children
        _node_tiles!(node_tiles, node, position, order, ranges)
    end
    nodes = Dict(NodePath(node) => node for node in descendants(tree) if isleaf(node))
    return TileIndices(
        layers,
        leaves,
        regions,
        nstates,
        node_tiles,
        layer_tiles,
        _code_tiles(VoltageDomain, leaves, nodes, tree),
        _code_tiles(ClockDomain, leaves, nodes, tree),
        _code_tiles(PowerModel, leaves, nodes, tree),
        _code_tiles(Class, leaves, nodes, tree),
    )
end

"""
    _code_tiles(T, leaves, nodes, tree::ChipTree) -> TileCodes{T}

Return every *Tile*'s value of kind `T`, read from its *Leaf* in `leaves` by
[`_resolved`](@ref), as codes into the names the *Vocabulary* of `tree` declares as `T`.
`nodes` holds each *Leaf* by its *Path*. A *Tile* with no *Leaf*, or whose *Leaf* resolves
no value, gets code `0`.
"""
function _code_tiles(
    ::Type{T},
    leaves::Vector{Union{Nothing,NodePath}},
    nodes::Dict{NodePath,Node},
    tree::ChipTree,
) where {T<:AbstractTypedSymbol}
    names = T.(declared_symbols(tree.vocabulary, T))
    position = Dict(name => Int32(i) for (i, name) in enumerate(names))
    # A Leaf's Tiles share its value, so each Leaf is resolved once.
    by_leaf = Dict{NodePath,Int32}()
    codes = map(leaves) do leaf
        leaf === nothing && return Int32(0)
        return get!(by_leaf, leaf) do
            value = _resolved(tree, T, nodes[leaf])
            return value === nothing ? Int32(0) : position[value]
        end
    end
    return TileCodes(codes, names)
end

# Compile reads a Leaf's values here and nowhere else, so whatever decides them in the
# tree (inheritance, a domain's membership, or a rule added to the tree) reaches compile
# through these two calls, with no change to compile.
"""
    _resolved(tree::ChipTree, T, node::Node)

Return `node`'s value of kind `T` as `tree` resolves it, or `nothing` where it has none.
"""
function _resolved(
    tree::ChipTree, ::Type{T}, node::Node
) where {T<:Union{VoltageDomain,ClockDomain}}
    return domain_of(tree, T, node)
end

function _resolved(::ChipTree, ::Type{PowerModel}, node::Node)
    return resolved_attribute(node, :power_model, nothing)
end
_resolved(::ChipTree, ::Type{Class}, node::Node) = resolved_attribute(node, :class, nothing)

"""
    _node_tiles!(node_tiles, node::Node, position, order, ranges) -> (first, last, count)

Record in `node_tiles` the two ranges of `node` and of every *Node* below it, and return the
positions in `order` of its first and last *Leaf*, and how many *Leaves* it has. `ranges`
holds each *Leaf*'s range in each block, and `position` each *Leaf*'s place in `order`.
"""
function _node_tiles!(
    node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}},
    node::Node,
    position::Dict{NodePath,Int},
    order::Vector{NodePath},
    ranges::Tuple{Dict{NodePath,UnitRange{Int}},Dict{NodePath,UnitRange{Int}}},
)
    path = NodePath(node)
    if isleaf(node)
        first_leaf = last_leaf = position[path]
        count = 1
    else
        first_leaf, last_leaf, count = typemax(Int), 0, 0
        for child in node.children
            child_first, child_last, child_count = _node_tiles!(
                node_tiles, child, position, order, ranges
            )
            first_leaf = min(first_leaf, child_first)
            last_leaf = max(last_leaf, child_last)
            count += child_count
        end
        last_leaf - first_leaf + 1 == count || throw(
            ArgumentError(
                "the leaf order separates the leaves of `$(string(path))`, whose tiles " *
                "would not be one range; an order must keep every node's leaves together",
            ),
        )
    end
    node_tiles[path] = map(ranges) do block
        return first(block[order[first_leaf]]):last(block[order[last_leaf]])
    end
    return first_leaf, last_leaf, count
end

"""
    _tree_order(tree::ChipTree) -> Vector{NodePath}

Return the *Paths* of the *Leaves* of `tree` in the order of the tree: depth first, siblings
in the order they were written.
"""
_tree_order(tree::ChipTree) = [NodePath(node) for node in descendants(tree) if isleaf(node)]

"""
    _elevation_order(stack::ChipStack, layers) -> Vector{Symbol}

Return `layers` from the lowest *Elevation* in `stack` to the highest, two at one
*Elevation* by name.
"""
function _elevation_order(stack::ChipStack, layers)
    return sort!(collect(Symbol, layers); by=layer -> (elevation(stack, layer), layer))
end

"""
    _infinite(stack::ChipStack, layer::Symbol) -> Bool

Return whether `layer`'s *Material* has infinite capacity: an infinite density or an
infinite specific heat.
"""
function _infinite(stack::ChipStack, layer::Symbol)
    material = stack.materials[stack.layers[layer].material]
    return isinf(material.density) || isinf(material.specific_heat)
end

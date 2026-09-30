# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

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

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function TileIndices(
        layers::Vector{Symbol},
        leaves::Vector{Union{Nothing,NodePath}},
        regions::Vector{AARegion},
        nstates::Int,
        node_tiles::Dict{NodePath,Tuple{UnitRange{Int},UnitRange{Int}}},
        layer_tiles::Dict{Symbol,UnitRange{Int}},
    )
        return new(layers, leaves, regions, nstates, node_tiles, layer_tiles)
    end
end

"""
    _index_tiles(cells::_Cells, tree::ChipTree, stack::ChipStack;
                 leaf_order=_tree_order, layer_order=_elevation_order) -> TileIndices

Number the cells [`_split`](@ref) returns, one *Tile* per cell, and return them as a
[`TileIndices`](@ref).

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
    return TileIndices(layers, leaves, regions, nstates, node_tiles, layer_tiles)
end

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

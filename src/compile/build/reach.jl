# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Heat leaves a chip only through its Tiles held at a fixed temperature. A group of Tiles that
# no row joins to one of them has nowhere to send its heat, so its temperatures have no
# steady state: under constant power they rise for ever. The rows of both graphs are the
# only paths heat takes, so the groups are the connected parts of the two graphs together.
"""
    _check_reach(chip::CompiledChip, indices::TileIndices) -> Nothing

Throw an `ArgumentError` of the form [`validate_chip`](@ref) throws, with one problem for
each group of *Tiles* whose temperature evolves that no row of [`lateral`](@ref) or
[`vertical`](@ref) joins, directly or through other *Tiles*, to a *Tile* held at a fixed
temperature. `indices` names the *Tiles* in the message.

Where `chip` holds no *Tile* at a fixed temperature, it logs a warning instead, and checks
nothing: such a chip has no steady state, but its transients can still be run.
"""
function _check_reach(chip::CompiledChip, indices::TileIndices)
    fixed = (nstates(chip) + 1):ntiles(chip)
    if isempty(fixed)
        @warn "the chip has no tile held at a fixed temperature, so its temperatures have " *
            "no steady state; give it a layer of a material of infinite capacity, such as " *
            "an ambient, to run one"
        return nothing
    end
    # Union-find: each Tile points towards the Tile that stands for its group.
    leader = collect(1:ntiles(chip))
    function group_of(tile::Int)
        while leader[tile] != tile
            leader[tile] = leader[leader[tile]]
            tile = leader[tile]
        end
        return tile
    end
    for graph in (lateral(chip), vertical(chip)), (; a, b) in edges(graph)
        leader[group_of(a)] = group_of(b)
    end
    reached = Set(group_of(tile) for tile in fixed)
    stranded = Dict{Int,Vector{Int}}()
    for tile in 1:nstates(chip)
        group = group_of(tile)
        group in reached || push!(get!(Vector{Int}, stranded, group), tile)
    end
    isempty(stranded) && return nothing
    return _throw_problems([
        _stranded_problem(indices, tiles) for tiles in values(stranded)
    ])
end

"""
    _stranded_problem(indices::TileIndices, tiles::Vector{Int}) -> _Problem

Return the problem of `tiles`, one group of *Tiles* that reaches no *Tile* held at a fixed
temperature, naming their *Layers* and the *Leaves* they belong to, or their *Layer* for a
*Tile* of a *Layer* without *Footprints*.
"""
function _stranded_problem(indices::TileIndices, tiles::Vector{Int})
    layers = sort!(unique(indices.layers[tiles]))
    leaves = sort!(
        unique(string(leaf) for leaf in indices.leaves[tiles] if leaf !== nothing)
    )
    areas = sort!(unique(indices.layers[t] for t in tiles if indices.leaves[t] === nothing))
    owners = [["`$(leaf)`" for leaf in leaves]; ["layer `$(layer)`" for layer in areas]]
    message =
        "on layer$(length(layers) == 1 ? "" : "s") $(_listing(layers)), the tiles of " *
        "$(_some(owners)) reach no tile held at a fixed temperature, so their temperatures " *
        "have no steady state: no tile they face within the adjacency distance, and none " *
        "they share area with across a contact, leads to one"
    return (String(first(layers)), isempty(leaves) ? "" : first(leaves), message)
end

"""
    _some(names::Vector{String}) -> String

Return `names` joined with commas and a final `and`, the first four and a count of the rest
where there are more than five.
"""
function _some(names::Vector{String})
    length(names) <= 5 && return join(names, ", ", " and ")
    return join(names[1:4], ", ") * " and $(length(names) - 4) more"
end

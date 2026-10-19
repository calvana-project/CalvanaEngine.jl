# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Where Tiles meet, found with Geometry's `find_adjacency` and `find_overlap`, which take
# regions by position in a vector and know nothing of Tiles. Each builder passes one Layer's
# Tiles, or one Contact's two Layers' Tiles, as a view of the chip's regions, and turns the
# positions in each row back into Tile numbers.

"""
    _Lateral

One row of [`lateral`](@ref): two *Tiles* of one *Layer* facing each other, `a` the west or
south one, with the [`Axis`](@ref CalvanaEngine.Geometry.Axis) of the gap, the coordinate
`at` of `a`'s *Face*, the `span` over which they face, the `gap` between them, and the
[`EdgeType`](@ref CalvanaEngine.Geometry.EdgeType) `label`, as
[`find_adjacency`](@ref CalvanaEngine.Geometry.find_adjacency) gives them.
"""
const _Lateral = @NamedTuple{
    a::Int,
    b::Int,
    axis::Axis,
    at::Coordinate,
    span::Coordinate,
    gap::Coordinate,
    label::EdgeType,
}

"""
    _Vertical

One row of [`vertical`](@ref): a *Tile* `a` of a lower *Layer* and a *Tile* `b` of an upper
*Layer* in *Contact* with it, and the *Area* they share.
"""
const _Vertical = @NamedTuple{a::Int, b::Int, shared::Coordinate}

"""
    _tiles_by_layer(indices::TileIndices) -> Dict{Symbol,Vector{Int}}

Return the numbers of each *Layer*'s *Tiles*, in increasing order, by the *Layer*'s name.
"""
function _tiles_by_layer(indices::TileIndices)
    found = Dict{Symbol,Vector{Int}}()
    for (tile, layer) in pairs(indices.layers)
        push!(get!(Vector{Int}, found, layer), tile)
    end
    return found
end

"""
    _lateral_graph(regions, tiles_of, order, tolerance::Real, max_gap::Real)
        -> TileGraph{_Lateral}

Return the graph of every two *Tiles* of one *Layer* facing each other across a gap of at
most `max_gap`, *Layer* by *Layer* in `order`. `regions` holds every *Tile*'s *Region*, and
`tiles_of` each *Layer*'s *Tiles*, as [`_tiles_by_layer`](@ref) returns.
"""
function _lateral_graph(
    regions::Vector{AARegion},
    tiles_of::Dict{Symbol,Vector{Int}},
    order::Vector{Symbol},
    tolerance::Real,
    max_gap::Real,
)
    graph = TileGraph{_Lateral}(length(regions))
    for layer in order
        numbers = get(tiles_of, layer, Int[])
        for row in find_adjacency(view(regions, numbers); tolerance, max_gap)
            push!(graph, merge(row, (; a=numbers[row.a], b=numbers[row.b])))
        end
    end
    return graph
end

"""
    _vertical_graph(regions, tiles_of, touching, tolerance::Real) -> TileGraph{_Vertical}

Return the graph of every *Tile* of a lower *Layer* sharing area with a *Tile* of an upper
*Layer* in *Contact* with it, *Contact* by *Contact* in `touching`, a vector of
`(lower, upper)` names. `regions` and `tiles_of` are as for [`_lateral_graph`](@ref).
"""
function _vertical_graph(
    regions::Vector{AARegion},
    tiles_of::Dict{Symbol,Vector{Int}},
    touching::Vector{Tuple{Symbol,Symbol}},
    tolerance::Real,
)
    graph = TileGraph{_Vertical}(length(regions))
    for (lower, upper) in touching
        below, above = get(tiles_of, lower, Int[]), get(tiles_of, upper, Int[])
        for row in find_overlap(view(regions, below), view(regions, above); tolerance)
            push!(graph, (; a=below[row.a], b=above[row.b], shared=row.shared))
        end
    end
    return graph
end

# Vertical paths side by side conduct in parallel, so where a multiplier scales a Tile's
# conductance, the Tile's own is the area-weighted mean of the multipliers over it. The
# Regions of one Layer's coupling are disjoint (link checks it), so each part of a Tile is
# counted once, and the part no Region covers keeps 1.
"""
    _couplings(regions, tiles_of, coupling, tolerance::Real) -> Vector{Float64}

Return each *Tile*'s multiplier on vertical conduction: the mean over the *Tile* of its
*Layer*'s vertical coupling, weighted by area, `1` outside every *Region* of it. `regions`
and `tiles_of` are as for [`_lateral_graph`](@ref), and `coupling` holds each *Layer*'s
*Regions* with their multipliers, by the *Layer*'s name.
"""
function _couplings(
    regions::Vector{AARegion},
    tiles_of::Dict{Symbol,Vector{Int}},
    coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}},
    tolerance::Real,
)
    multiplier = ones(length(regions))
    for (layer, entries) in coupling
        numbers = get(tiles_of, layer, Int[])
        covered = AARegion[first(entry) for entry in entries]
        for row in find_overlap(view(regions, numbers), covered; tolerance)
            tile = numbers[row.a]
            weight = row.shared / area(regions[tile])
            multiplier[tile] += (last(entries[row.b]) - 1) * weight
        end
    end
    return multiplier
end

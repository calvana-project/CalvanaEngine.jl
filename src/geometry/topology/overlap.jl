# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Which regions of two planes overlap: an area, measured where one lies over the other.
# Regions are taken by position in a vector and answered by position, so nothing here knows
# what a region stands for.

"""
    _Overlap

Two regions of two planes that overlap, as [`find_overlap`](@ref) returns them: `a` in the
lower plane and `b` in the upper, by position, and the area they share, `shared`.
"""
const _Overlap = @NamedTuple{a::Int, b::Int, shared::Coordinate}

"""
    find_overlap(lower::AbstractVector{AARegion}, upper::AbstractVector{AARegion};
        tolerance::Real)

Return a row for every pair of a region of `lower` and a region of `upper` that overlap: a
`NamedTuple` of `a`, the region's position in `lower`, `b`, its position in `upper`, and
`shared`, the *Area* they share. Rows are sorted by `a` and then `b`.

An overlap no wider than `tolerance` in either axis is none, so regions that only touch
share nothing.

# Examples
```jldoctest
julia> lower = [AARegion(AARect(1, 1, 5, 7))];

julia> upper = [AARegion(AARect(0, 0, 10, 5)), AARegion(AARect(0, 5, 10, 10))];

julia> [(row.a, row.b, row.shared) for row in find_overlap(lower, upper; tolerance=1e-9)]
2-element Vector{Tuple{Int64, Int64, Float64}}:
 (1, 1, 16.0)
 (1, 2, 8.0)
```
"""
function find_overlap(
    lower::AbstractVector{AARegion}, upper::AbstractVector{AARegion}; tolerance::Real
)
    below = _tagged_rects(lower)
    above = _tagged_rects(upper)
    order = sortperm(above.rects; by=rect -> rect.west)
    areas = Dict{Tuple{Int,Int},Coordinate}()
    for (i, rect) in enumerate(below.rects)
        # Every upper rectangle starting west of this one's east edge is visited, not only those
        # starting east of its west edge: one starting further west can be wide enough to reach
        # it.
        for k in order
            other = above.rects[k]
            other.west >= rect.east - tolerance && break
            other.east <= rect.west + tolerance && continue
            south, north = max(rect.south, other.south), min(rect.north, other.north)
            north - south > tolerance || continue
            west, east = max(rect.west, other.west), min(rect.east, other.east)
            key = (below.owners[i], above.owners[k])
            areas[key] = get(areas, key, zero(Coordinate)) + (east - west) * (north - south)
        end
    end
    return _Overlap[(; a, b, shared) for ((a, b), shared) in sort!(collect(areas))]
end

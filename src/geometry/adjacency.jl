# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Which regions of one plane face each other, and which regions of two planes overlap. Both
# take regions by position in a vector and answer by position, so nothing here knows what a
# region stands for.

"""
    EdgeType

How much of the two faces a facing part covers, where a region's *face* is the stretch of its
boundary that holds the part, on the line the part lies on.

The pair is ordered: the first region is the one on the west or south side, the second the
one on the east or north. The thermal model reads the value to choose a formula: covering
both faces whole is one-dimensional conduction, covering one face whole calls for spreading or
constriction.
"""
@enum EdgeType::UInt8 begin
    Coincident = 1
    Sub = 2
    Super = 3
    Partial = 4
    Distant = 5
end

@doc "The part covers both faces whole, and the two regions touch." Coincident
@doc "The part covers the first region's face whole and the second's in part." Sub
@doc "The part covers the second region's face whole and the first's in part." Super
@doc "The part covers neither face whole." Partial
@doc "The part covers both faces whole, across a gap." Distant

"""
    Axis

The axis a gap between two facing regions is measured along: `X_AXIS` when one region is west
of the other, `Y_AXIS` when one is south of the other.
"""
@enum Axis::UInt8 begin
    X_AXIS = 1
    Y_AXIS = 2
end

@doc "Along `x`: one region west of the other, facing across a line `x = at`." X_AXIS
@doc "Along `y`: one region south of the other, facing across a line `y = at`." Y_AXIS

"""
    _Facing

One place where two regions of a plane face each other, as [`_facings`](@ref) returns it:
the regions `a` (west or south) and `b` by position, the [`Axis`](@ref) of the gap, the
*Coordinate* `at` of `a`'s face, the `length` of the part, the `gap` across it, `0` where they
touch, and its [`EdgeType`](@ref).
"""
const _Facing = @NamedTuple{
    a::Int,
    b::Int,
    axis::Axis,
    at::Coordinate,
    length::Coordinate,
    gap::Coordinate,
    label::EdgeType,
}

"""
    _Overlap

Two regions of two planes that overlap, as [`_overlaps`](@ref) returns them: `a` in the lower
plane and `b` in the upper, by position, and the `area` they share.
"""
const _Overlap = @NamedTuple{a::Int, b::Int, area::Coordinate}

"""
    _Part

A facing part before its label: the `_Facing` fields but `length` and `label`, with the part's
extent `lo` to `hi` along `a`'s face.
"""
const _Part = @NamedTuple{
    a::Int,
    b::Int,
    axis::Axis,
    at::Coordinate,
    lo::Coordinate,
    hi::Coordinate,
    gap::Coordinate,
}

"""
    _Run

A stretch of a region's boundary: the *Coordinate* of the line it lies on, then where it
starts and stops along that line.
"""
const _Run = NTuple{3,Coordinate}

"""
    _along(rect::AARect, axis::Axis) -> (; near, far)

Return the two edges of `rect` that cross `axis`: `west` and `east` along `X_AXIS`, `south`
and `north` along `Y_AXIS`.
"""
function _along(rect::AARect, axis::Axis)
    return if axis == X_AXIS
        (; near=rect.west, far=rect.east)
    else
        (; near=rect.south, far=rect.north)
    end
end

"""
    _across(rect::AARect, axis::Axis) -> (; lo, hi)

Return where `rect` starts and stops in the axis other than `axis`.
"""
function _across(rect::AARect, axis::Axis)
    return if axis == X_AXIS
        (; lo=rect.south, hi=rect.north)
    else
        (; lo=rect.west, hi=rect.east)
    end
end

"""
    _flatten(regions::AbstractVector{AARegion}) -> (; rects, owners)

Return every rectangle of `regions`, with beside each the position of the region it belongs
to.
"""
function _flatten(regions::AbstractVector{AARegion})
    rects = AARect[]
    owners = Int[]
    for (owner, region) in pairs(regions), rect in shapes(region)
        push!(rects, rect)
        push!(owners, owner)
    end
    return (; rects, owners)
end

"""
    _subtract!(open::Vector{NTuple{2,Coordinate}}, lo::Real, hi::Real, tolerance::Real)
        -> Vector{NTuple{2,Coordinate}}

Remove the interval `lo` to `hi` from the intervals in `open`, and return the parts of them it
covered. An overlap no longer than `tolerance` covers nothing, and a remainder no longer than
`tolerance` is dropped.
"""
function _subtract!(open::Vector{NTuple{2,Coordinate}}, lo::Real, hi::Real, tolerance::Real)
    covered = NTuple{2,Coordinate}[]
    kept = NTuple{2,Coordinate}[]
    for (start, stop) in open
        from, to = max(start, lo), min(stop, hi)
        if to - from <= tolerance
            push!(kept, (start, stop))
            continue
        end
        push!(covered, (from, to))
        from - start > tolerance && push!(kept, (start, from))
        stop - to > tolerance && push!(kept, (to, stop))
    end
    copy!(open, kept)
    return covered
end

# The sweep looks out of each rectangle's far side and keeps the stretches of it still in
# sight. Candidates come nearest first, since they are sorted by their near edge, and each one
# covers what it overlaps whether it touches or stands across a gap, so a part hidden behind a
# nearer rectangle is never reported. Only two sides of each rectangle are swept, east and
# north; the west and south sides are the far sides of the rectangles that face them.
"""
    _sweep!(parts::Vector{_Part}, rects::Vector{AARect}, owners::Vector{Int}, axis::Axis,
        tolerance::Real, max_gap::Real) -> Vector{_Part}

Append to `parts` every part where a rectangle's far side along `axis` faces a rectangle of
another region in clear sight, across a gap of at most `max_gap`, and return `parts`.
"""
function _sweep!(
    parts::Vector{_Part},
    rects::Vector{AARect},
    owners::Vector{Int},
    axis::Axis,
    tolerance::Real,
    max_gap::Real,
)
    order = sortperm(rects; by=rect -> _along(rect, axis).near)
    nears = Coordinate[_along(rects[k], axis).near for k in order]
    for (i, rect) in enumerate(rects)
        far = _along(rect, axis).far
        side = _across(rect, axis)
        open = [(side.lo, side.hi)]
        for k in searchsortedfirst(nears, far - tolerance):length(order)
            j = order[k]
            j == i && continue
            distance = nears[k] - far
            distance > max_gap + tolerance && break
            gap = distance <= tolerance ? zero(Coordinate) : distance
            other = _across(rects[j], axis)
            covered = _subtract!(open, other.lo, other.hi, tolerance)
            # A region's own rectangles block its sight and make no part: an L-shaped region
            # would otherwise face its neighbour through its own body.
            if owners[j] != owners[i]
                for (lo, hi) in covered
                    push!(parts, (; a=owners[i], b=owners[j], axis, at=far, lo, hi, gap))
                end
            end
            isempty(open) && break
        end
    end
    return parts
end

# A face drawn as two rectangles side by side meets its neighbour as two parts, one per
# rectangle. Joined, they are one part, so the result depends on the region rather than on how
# its rectangles were cut.
"""
    _join(parts::Vector{_Part}, tolerance::Real) -> Vector{_Part}

Return `parts` sorted, with the parts of one pair that lie end to end on one line, across one
gap, joined into one.
"""
function _join(parts::Vector{_Part}, tolerance::Real)
    joined = _Part[]
    for part in
        sort(parts; by=part -> (part.a, part.b, part.axis, part.at, part.gap, part.lo))
        if !isempty(joined)
            previous = joined[end]
            if (previous.a, previous.b, previous.axis) == (part.a, part.b, part.axis) &&
                abs(previous.at - part.at) <= tolerance &&
                abs(previous.gap - part.gap) <= tolerance &&
                part.lo <= previous.hi + tolerance
                joined[end] = merge(previous, (; hi=max(previous.hi, part.hi)))
                continue
            end
        end
        push!(joined, part)
    end
    return joined
end

"""
    _boundary(region::AARegion, axis::Axis, far::Bool, tolerance::Real) -> Vector{_Run}

Return the boundary of `region` on its far sides along `axis` (east or north), or on its near
sides (west or south) where `far` is `false`, as maximal runs, sorted.
"""
function _boundary(region::AARegion, axis::Axis, far::Bool, tolerance::Real)
    rects = shapes(region)
    pieces = _Run[]
    for (index, rect) in pairs(rects)
        line = far ? _along(rect, axis).far : _along(rect, axis).near
        side = _across(rect, axis)
        open = [(side.lo, side.hi)]
        # Where another rectangle of the region continues across this edge, the edge is inside
        # the region, not on its boundary.
        for (other_index, other) in pairs(rects)
            other_index == index && continue
            meets = far ? _along(other, axis).near : _along(other, axis).far
            abs(meets - line) <= tolerance || continue
            span = _across(other, axis)
            _subtract!(open, span.lo, span.hi, tolerance)
        end
        append!(pieces, (line, lo, hi) for (lo, hi) in open)
    end
    runs = _Run[]
    for (line, lo, hi) in sort!(pieces)
        if !isempty(runs) &&
            abs(runs[end][1] - line) <= tolerance &&
            lo <= runs[end][3] + tolerance
            runs[end] = (runs[end][1], runs[end][2], max(runs[end][3], hi))
        else
            push!(runs, (line, lo, hi))
        end
    end
    return runs
end

"""
    _face_length(runs::Vector{_Run}, line::Real, lo::Real, hi::Real, tolerance::Real)
        -> Coordinate

Return the length of the run in `runs` that holds the part from `lo` to `hi` on `line`.

Throws `AssertionError` if no run holds it, which a part found by the sweep always has.
"""
function _face_length(runs::Vector{_Run}, line::Real, lo::Real, hi::Real, tolerance::Real)
    for (at, start, stop) in runs
        if abs(at - line) <= tolerance && start <= lo + tolerance && hi <= stop + tolerance
            return stop - start
        end
    end
    return throw(
        AssertionError("no face holds the part from $(lo) to $(hi) on the line at $(line)")
    )
end

"""
    _label(part::_Part, face_a::Real, face_b::Real, tolerance::Real) -> EdgeType

Return the [`EdgeType`](@ref) of `part`, given the lengths of the faces of its two regions.
"""
function _label(part::_Part, face_a::Real, face_b::Real, tolerance::Real)
    length = part.hi - part.lo
    whole_a = abs(face_a - length) <= tolerance
    whole_b = abs(face_b - length) <= tolerance
    whole_a && whole_b && return iszero(part.gap) ? Coincident : Distant
    whole_a && return Sub
    whole_b && return Super
    return Partial
end

"""
    _facings(regions::AbstractVector{AARegion}; tolerance::Real, max_gap::Real=0)
        -> Vector{_Facing}

Return every place where two of `regions`, all in one plane, face each other in clear sight
across a gap of at most `max_gap`, by position in `regions`.

- **One entry per part:** where a third region stands between two others and hides only some
  of the stretch over which they face, each stretch left in sight is an entry of its own.
  Hidden completely, they have none.
- **Only sides face:** two regions meeting at a corner do not.
- **A region's own shapes block its sight**, and it never faces itself.
- **`tolerance`** is how close two *Coordinates* must be to count as one: a gap no wider is
  touching, and is given as `0`, and an overlap no longer faces.
- **Entries are sorted** by `a`, `b`, [`Axis`](@ref), `at` and `gap`; `a` is the region on
  the west or south side.

The regions are expected not to overlap one another; where two do, the result is not defined.

Its cost grows with the regions each one's sweep visits before its sight is used up or `max_gap`
is reached, which is all of them along a row that nothing blocks.
"""
function _facings(regions::AbstractVector{AARegion}; tolerance::Real, max_gap::Real=0)
    (; rects, owners) = _flatten(regions)
    parts = _Part[]
    for axis in (X_AXIS, Y_AXIS)
        _sweep!(parts, rects, owners, axis, tolerance, max_gap)
    end
    faces = Dict{Tuple{Int,Axis,Bool},Vector{_Run}}()
    function face(owner::Int, axis::Axis, far::Bool)
        return get!(
            () -> _boundary(regions[owner], axis, far, tolerance), faces, (owner, axis, far)
        )
    end
    facings = _Facing[]
    for part in _join(parts, tolerance)
        (; a, b, axis, at, lo, hi, gap) = part
        face_a = _face_length(face(a, axis, true), at, lo, hi, tolerance)
        face_b = _face_length(face(b, axis, false), at + gap, lo, hi, tolerance)
        label = _label(part, face_a, face_b, tolerance)
        push!(facings, (; a, b, axis, at, length=hi - lo, gap, label))
    end
    return facings
end

"""
    _overlaps(lower::AbstractVector{AARegion}, upper::AbstractVector{AARegion};
        tolerance::Real) -> Vector{_Overlap}

Return every pair of a region of `lower` and a region of `upper` that overlap, by position in
each, with the area they share, sorted by `a` and then `b`.

An overlap no wider than `tolerance` in either axis is none, so regions that only touch
share nothing.
"""
function _overlaps(
    lower::AbstractVector{AARegion}, upper::AbstractVector{AARegion}; tolerance::Real
)
    below = _flatten(lower)
    above = _flatten(upper)
    order = sortperm(above.rects; by=rect -> rect.west)
    shared = Dict{Tuple{Int,Int},Coordinate}()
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
            shared[key] =
                get(shared, key, zero(Coordinate)) + (east - west) * (north - south)
        end
    end
    return _Overlap[(; a, b, area) for ((a, b), area) in sort!(collect(shared))]
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Which regions of one plane face each other: a length, measured along their sides. Regions
# are taken by position in a vector and answered by position, so nothing here knows what a
# region stands for.
#
# Directions are fixed: `x` increases to the east and `y` to the north, as for every
# `AARect`. A facing row is always ordered the same way: `a` is the region at the smaller
# coordinate along the row's axis, the west one of two side by side or the south one of two
# stacked, and `b` lies east or north of it.

"""
    EdgeType

How much of each region's side a facing part covers, as one of five labels.

A region's *Face* is the straight, unbroken piece of its boundary that the part lies on. For
example, take a core whose east side runs from `y = 1` to `y = 7` at `x = 5`, and a cache
whose west side runs from `y = 1` to `y = 4` at `x = 6`. They face each other for a length of
3, across a gap of 1. That part is the whole of the cache's *Face*, 3 long, and half of the
core's, 6 long. Since the core is the first region (the west one), the label is `Super`.

| Label        | First region's *Face* | Second region's *Face* | Gap          |
|:------------ |:--------------------- |:---------------------- |:------------ |
| `Coincident` | whole                 | whole                  | none         |
| `Distant`    | whole                 | whole                  | some         |
| `Sub`        | whole                 | part                   | none or some |
| `Super`      | part                  | whole                  | none or some |
| `Partial`    | part                  | part                   | none or some |

The first region is the one at the smaller coordinate: the west one of two side by side, the
south one of two stacked.
"""
@enum EdgeType::UInt8 begin
    Coincident = 1
    Sub = 2
    Super = 3
    Partial = 4
    Distant = 5
end

@doc "The part covers both *Faces* whole, and the two regions touch." Coincident
@doc "The part covers the first region's *Face* whole and the second's in part." Sub
@doc "The part covers the second region's *Face* whole and the first's in part." Super
@doc "The part covers neither *Face* whole." Partial
@doc "The part covers both *Faces* whole, across a gap." Distant

"""
    _Facing

One place where two regions of a plane face each other, as [`find_adjacency`](@ref) returns
it: the regions `a` (west or south of `b`) and `b` by position, the [`Axis`](@ref) of the gap, the
*Coordinate* `at` of `a`'s *Face*, the `span` of the part, the `gap` across it, `0` where
they touch, and its [`EdgeType`](@ref).
"""
const _Facing = @NamedTuple{
    a::Int,
    b::Int,
    axis::Axis,
    at::Coordinate,
    span::Coordinate,
    gap::Coordinate,
    label::EdgeType,
}

"""
    _Part

A facing part before its label: the `_Facing` fields but `span` and `label`, with the part's
extent `lo` to `hi` along `a`'s *Face*.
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

One unbroken, straight piece of a region's boundary, as three numbers `(line, start, stop)`.
The piece lies on the line `x = line` when facing along `X_AXIS` (or `y = line` along `Y_AXIS`)
and runs from `start` to `stop` in the other coordinate: `(5, 1, 7)` is the line `x = 5`
from `y = 1` to `y = 7`.

Three numbers are enough because every side of an [`AARect`](@ref) is parallel to an axis.
A side broken into several pieces is several runs.
"""
const _Run = NTuple{3,Coordinate}

"""
    _subtract!(covered, open, kept, lo::Real, hi::Real, tolerance::Real) -> covered

Remove the interval `lo` to `hi` from the intervals in `open`, and return in `covered` the
parts of them it removed. All three are vectors of `(start, stop)` pairs. `covered` and `kept`
are emptied first, and `kept` is left holding nothing useful. An overlap no longer than
`tolerance` removes nothing, and a remainder no longer than `tolerance` is dropped.
"""
function _subtract!(
    covered::Vector{NTuple{2,Coordinate}},
    open::Vector{NTuple{2,Coordinate}},
    kept::Vector{NTuple{2,Coordinate}},
    lo::Real,
    hi::Real,
    tolerance::Real,
)
    # The caller passes `covered` and `kept` in, so that a sweep calling this once per
    # candidate reuses three vectors instead of allocating two on every call.
    empty!(covered)
    empty!(kept)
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

# How the sweep works. For each rectangle, take its east side (its north side, along Y_AXIS)
# and keep a list of the pieces of it that nothing hides yet: at the start, the whole side.
# Visit the other rectangles nearest first. Each one hides the pieces of the side that it lies
# in front of; those become facing parts and leave the list. A rectangle further away can
# only face what is left, so a part hidden behind a nearer rectangle is never reported. Stop
# when the list is empty, or when the next rectangle is beyond `max_gap`.
#
# Only east and north sides are swept, because facing is mutual. If A's west side faces B,
# then B's east side faces A, and the sweep of B's east side has already found the pair.
# Sweeping the west and south sides as well would find every pair twice.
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
    open = NTuple{2,Coordinate}[]
    kept = similar(open)
    covered = similar(open)
    for (i, rect) in enumerate(rects)
        far = _along(rect, axis).far
        side = _across(rect, axis)
        push!(empty!(open), (side.lo, side.hi))
        for k in searchsortedfirst(nears, far - tolerance):length(order)
            j = order[k]
            j == i && continue
            distance = nears[k] - far
            distance > max_gap + tolerance && break
            # A candidate stands in front of the side only if it reaches past it. Its near edge
            # may sit up to the tolerance behind the side and still count as touching, so a
            # rectangle thinner than the tolerance, such as a sliver the normaliser leaves when
            # two edges differ by rounding, can have a candidate that lies wholly behind it.
            # Taken as in front, that candidate would face the side from the wrong direction.
            _along(rects[j], axis).far <= far + tolerance && continue
            other = _across(rects[j], axis)
            # Most candidates lie beside the side, not in front of it: on a grid, every tile
            # of the next column but one. They hide nothing, so they are skipped before any
            # interval work.
            min(other.hi, side.hi) - max(other.lo, side.lo) <= tolerance && continue
            gap = distance <= tolerance ? zero(Coordinate) : distance
            _subtract!(covered, open, kept, other.lo, other.hi, tolerance)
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

"""
    _snap!(values::AbstractVector{Coordinate}, order::Vector{Int}, tolerance::Real)
        -> values

Replace each of `values` by the smallest value of its group, where a group is a run of values
that, in sorted order, each lie within `tolerance` of the one before, and return `values`.
`order` is resized and overwritten.

Groups chain: with a `tolerance` of 1, the values 0, 0.8 and 1.6 are one group, although the
first and the last are 1.6 apart.
"""
function _snap!(values::AbstractVector{Coordinate}, order::Vector{Int}, tolerance::Real)
    anchor = previous = zero(Coordinate)
    for (n, k) in enumerate(sortperm!(resize!(order, length(values)), values))
        value = values[k]
        if n == 1 || value - previous > tolerance
            anchor = value
        end
        values[k] = anchor
        previous = value
    end
    return values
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
    # Why the sort compares with the tolerance too. Parts are joined only when they are
    # neighbours in the sorted order, so the parts of one side must sort together, in order of
    # position. Sorted by their raw lines, they do not when the side wobbles within the
    # tolerance: parts at `x = 34 - 1e-10` for `y` 0–5 and 10–17, and at `x = 34` for `y`
    # 5–10, sort as 0–5, 10–17, 5–10, so the part 5–10 is merged into 10–17 and lost. Lines
    # and gaps within the tolerance count as one (they are the same line to every other test
    # here), so they are snapped to one value first, and only then sorted by position.
    order = Int[]
    ats = _snap!([part.at for part in parts], order, tolerance)
    gaps = _snap!([part.gap for part in parts], order, tolerance)
    group(k) = (parts[k].a, parts[k].b, parts[k].axis, ats[k], gaps[k])
    joined = _Part[]
    last_group = nothing
    for k in sort!(collect(eachindex(parts)); by=k -> (group(k), parts[k].lo))
        part = parts[k]
        if group(k) == last_group && part.lo <= joined[end].hi + tolerance
            joined[end] = merge(joined[end], (; hi=max(joined[end].hi, part.hi)))
        else
            push!(joined, part)
            last_group = group(k)
        end
    end
    return joined
end

"""
    _Boundaries(count::Integer)

The boundaries [`_boundary!`](@ref) has found for regions numbered `1` to `count`, each found
once and kept, and the vectors it works in.

All the boundaries are kept end to end in `runs`, and `found[region, axis, far + 1]` is the
range of `runs` holding one, empty until it is found. Since every vector is reused, a call
allocates only when one of them has to grow, which a layout of small regions does a few dozen
times in all rather than several times per region.
"""
struct _Boundaries
    runs::Vector{_Run}
    found::Array{UnitRange{Int},3}
    pieces::Vector{_Run}
    lines::Vector{Coordinate}
    order::Vector{Int}
    open::Vector{NTuple{2,Coordinate}}
    kept::Vector{NTuple{2,Coordinate}}
    covered::Vector{NTuple{2,Coordinate}}

    function _Boundaries(count::Integer)
        intervals() = NTuple{2,Coordinate}[]
        return new(
            _Run[],
            fill(1:0, count, 2, 2),
            _Run[],
            Coordinate[],
            Int[],
            intervals(),
            intervals(),
            intervals(),
        )
    end
end

"""
    _boundary!(boundaries::_Boundaries, region::AARegion, position::Int, axis::Axis, far::Bool,
        tolerance::Real) -> AbstractVector{_Run}

Return the boundary of `region`, numbered `position` in `boundaries`, on its far sides along
`axis` (east or north), or on its near sides (west or south) where `far` is `false`, as
maximal runs, sorted.

The boundary is found on the first call for `position`, `axis` and `far`, and returned again on
later ones, as a view into `boundaries` that stays valid until `boundaries` is next asked for
one not yet found.
"""
function _boundary!(
    boundaries::_Boundaries,
    region::AARegion,
    position::Int,
    axis::Axis,
    far::Bool,
    tolerance::Real,
)
    (; runs, found, pieces, lines, order, open, kept, covered) = boundaries
    slot = CartesianIndex(position, Int(axis), far + 1)
    # A region always has a boundary on every side, so an empty range means not yet found.
    isempty(found[slot]) || return view(runs, found[slot])
    rects = shapes(region)
    empty!(pieces)
    for (index, rect) in pairs(rects)
        line = far ? _along(rect, axis).far : _along(rect, axis).near
        side = _across(rect, axis)
        push!(empty!(open), (side.lo, side.hi))
        # Where another rectangle of the region continues across this edge, the edge is inside
        # the region, not on its boundary. Continuing means starting at the edge and reaching
        # past it: as in `_sweep!`, a rectangle thinner than the tolerance can start at the
        # edge while lying wholly behind it, and taken as continuing, it would erase a piece of
        # the outer boundary.
        for (other_index, other) in pairs(rects)
            other_index == index && continue
            edges = _along(other, axis)
            meets, reach =
                far ? (edges.near, edges.far - line) : (edges.far, line - edges.near)
            abs(meets - line) <= tolerance && reach > tolerance || continue
            span = _across(other, axis)
            _subtract!(covered, open, kept, span.lo, span.hi, tolerance)
        end
        for (lo, hi) in open
            push!(pieces, (line, lo, hi))
        end
    end
    # Lines within the tolerance are snapped to one before sorting, for the reason given in
    # `_join`: sorted by their raw lines, the pieces of a side that wobbles within the
    # tolerance come out of position order, and the side breaks into runs that each hold
    # only some of a part.
    resize!(lines, length(pieces))
    for (k, piece) in pairs(pieces)
        lines[k] = piece[1]
    end
    _snap!(lines, order, tolerance)
    first = length(runs) + 1
    last_line = nothing
    order .= eachindex(pieces)
    for k in sort!(order; by=k -> (lines[k], pieces[k][2]))
        (line, lo, hi) = pieces[k]
        if lines[k] == last_line && lo <= runs[end][3] + tolerance
            runs[end] = (runs[end][1], runs[end][2], max(runs[end][3], hi))
        else
            push!(runs, (line, lo, hi))
            last_line = lines[k]
        end
    end
    found[slot] = first:length(runs)
    return view(runs, found[slot])
end

"""
    _face_length(runs::AbstractVector{_Run}, line::Real, lo::Real, hi::Real, tolerance::Real)
        -> Coordinate

Return the length of the run in `runs` that holds the part from `lo` to `hi` on `line`.

Throws `AssertionError` if no run holds it, which a part found by the sweep always has.
"""
function _face_length(
    runs::AbstractVector{_Run}, line::Real, lo::Real, hi::Real, tolerance::Real
)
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

Return the [`EdgeType`](@ref) of `part`, given the lengths of the *Faces* of its two
regions.
"""
function _label(part::_Part, face_a::Real, face_b::Real, tolerance::Real)
    span = part.hi - part.lo
    whole_a = abs(face_a - span) <= tolerance
    whole_b = abs(face_b - span) <= tolerance
    whole_a && whole_b && return iszero(part.gap) ? Coincident : Distant
    whole_a && return Sub
    whole_b && return Super
    return Partial
end

"""
    find_adjacency(regions::AbstractVector{AARegion}; tolerance::Real, max_gap::Real=0)

Return a row for every place where two of `regions`, all in one plane, face each other in
clear sight across a gap of at most `max_gap`, naming the two by position in `regions`.

Each row is a `NamedTuple` of:

- **`a`, `b`**, the two regions, `a` the one on the west or south side;
- **`axis`**, the [`Axis`](@ref) the gap runs along;
- **`at`**, the *Coordinate* of the line `a`'s *Face* lies on;
- **`span`**, the length over which the two face each other;
- **`gap`**, the distance between them, `0` where they touch;
- **`label`**, an [`EdgeType`](@ref): how much of each region's *Face* the stretch covers.

Which places count:

- **One row per part:** where a third region stands between two others and hides only some
  of the stretch over which they face, each stretch left in sight is a row of its own.
  Hidden completely, they have none.
- **Only sides face:** two regions meeting at a corner do not.
- **A region's own shapes block its sight**, and it never faces itself.
- **`tolerance`** is how close two *Coordinates* must be to count as one: a gap no wider is
  touching, and is given as `0`, and an overlap no longer faces.
- **Rows are sorted** by `a`, `b`, `axis`, `at` and `gap`.

The regions are expected not to overlap one another; where two do, the result is not defined.

Its cost grows with the regions each one's sweep visits before its sight is used up or `max_gap`
is reached, which is all of them along a row that nothing blocks.

# Examples
```jldoctest
julia> core = AARegion(AARect(1, 1, 5, 7));

julia> cells = [AARegion(AARect(6, 1, 8, 4)), AARegion(AARect(6, 4, 8, 7))];

julia> rows = find_adjacency([core; cells]; tolerance=1e-9, max_gap=2);

julia> [(row.a, row.b, row.at, row.span, row.gap) for row in rows]
3-element Vector{Tuple{Int64, Int64, Float64, Float64, Float64}}:
 (1, 2, 5.0, 3.0, 1.0)
 (1, 3, 5.0, 3.0, 1.0)
 (2, 3, 4.0, 2.0, 0.0)

julia> rows[1].label === Super
true
```
"""
function find_adjacency(regions::AbstractVector{AARegion}; tolerance::Real, max_gap::Real=0)
    (; rects, owners) = _tagged_rects(regions)
    parts = _Part[]
    for axis in (X_AXIS, Y_AXIS)
        _sweep!(parts, rects, owners, axis, tolerance, max_gap)
    end
    boundaries = _Boundaries(length(regions))
    function face(owner::Int, axis::Axis, far::Bool)
        return _boundary!(boundaries, regions[owner], owner, axis, far, tolerance)
    end
    facings = _Facing[]
    for part in _join(parts, tolerance)
        (; a, b, axis, at, lo, hi, gap) = part
        face_a = _face_length(face(a, axis, true), at, lo, hi, tolerance)
        face_b = _face_length(face(b, axis, false), at + gap, lo, hi, tolerance)
        label = _label(part, face_a, face_b, tolerance)
        push!(facings, (; a, b, axis, at, span=hi - lo, gap, label))
    end
    return facings
end

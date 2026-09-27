# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Everything deciding what "close enough" means lives in this file, so the model can be found and
# replaced in one place.
#
# The model. Coordinates are measurements, so two differing by less than the tolerance are the
# same coordinate. Carried from a number to a region, that reads as: a region is negligible when
# every rectangle of it is thinner than the tolerance in some axis. Not when its area is small --
# a long thin overlap of a hundredth of a micron is authoring noise whatever its area adds up to,
# and a compact region of that same area is a real collision.
#
# The tolerance is a parameter of the comparison and never a field of a region. It is declared
# once for a description, and how close two things must be to count as touching is a property of
# the question rather than of the shapes. Storing it per region would put one number in a
# thousand places and let two regions in one description disagree about it.
#
# Worth stating because it reads as a contradiction: raising the tolerance finds FEWER overlaps
# and MORE connections. Both follow from the one reading. One asks whether two regions collide,
# where a difference below the tolerance is not a collision; the other asks whether they meet,
# where a difference below the tolerance is not a gap.

"""
    _isnegligible(footprint::AbstractFootprint, tolerance::Real) -> Bool

Return whether every rectangle of `footprint` is thinner than `tolerance` in at least one
axis.

This is what "within the tolerance" means for a region: not that its area is small, but that
it is a sliver — because a long thin overlap of a hundredth of a micron is authoring noise
whatever its area adds up to, and a compact region of the same area is not.
"""
function _isnegligible(footprint::AbstractFootprint, tolerance::Real)
    return all(
        rect -> width(rect) <= tolerance || height(rect) <= tolerance, rects(footprint)
    )
end

"""
    _touching(a::AARect, b::AARect, tolerance::Real) -> Bool

Return whether `a` and `b` meet or overlap, counting a gap of at most `tolerance` as meeting.

Rectangles that share only a corner count: the region they make is connected there, which is
the question this answers.
"""
function _touching(a::AARect, b::AARect, tolerance::Real)
    return a.west - tolerance <= b.east &&
           b.west - tolerance <= a.east &&
           a.south - tolerance <= b.north &&
           b.south - tolerance <= a.north
end

"""
    overlaps(a::AbstractFootprint, b::AbstractFootprint; tolerance::Real=0) -> Bool

Return whether `a` and `b` share a region that is not a sliver at `tolerance`.

Two footprints that touch along an edge do **not** overlap: they share a region of no area.
Nor do two that overlap by less than `tolerance` in one axis, which is what makes this usable
on coordinates that were measured rather than computed.

!!! note "Tolerance makes an overlap harder to find, and a connection easier"
    Raising it reports fewer overlaps here and more connections in [`pieces`](@ref). Both
    follow from the same reading — that a difference smaller than the tolerance is not a
    difference — and they move in opposite directions because one asks whether two regions
    collide and the other whether they meet.

# Examples
```jldoctest
julia> overlaps(Footprint(AARect(0, 0, 2, 2)), Footprint(AARect(1, 1, 3, 3)))
true

julia> overlaps(Footprint(AARect(0, 0, 2, 2)), Footprint(AARect(2, 0, 4, 2)))
false

julia> overlaps(Footprint(AARect(0, 0, 2, 2)), Footprint(AARect(1.99, 0, 4, 2)); tolerance=0.1)
false
```
"""
function overlaps(a::AbstractFootprint, b::AbstractFootprint; tolerance::Real=0)
    tolerance >= 0 ||
        throw(ArgumentError("tolerance must not be negative, got $(tolerance)"))
    return !_isnegligible(intersect(a, b), tolerance)
end

"""
    issubset(a::AbstractFootprint, b::AbstractFootprint; tolerance::Real=0) -> Bool

Return whether `b` contains `a`, allowing `a` to escape it by slivers thinner than
`tolerance`.

`a ⊆ b` is the same call with no tolerance. This is the containment an extent is checked
with: a declared extent has to contain what sits inside it, and coordinates that were
measured will miss by a little.

# Examples
```jldoctest
julia> Footprint(AARect(1, 1, 2, 2)) ⊆ Footprint(AARect(0, 0, 3, 3))
true

julia> issubset(Footprint(AARect(0, 0, 3.01, 3)), Footprint(AARect(0, 0, 3, 3)); tolerance=0.1)
true
```
"""
function Base.issubset(a::AbstractFootprint, b::AbstractFootprint; tolerance::Real=0)
    tolerance >= 0 ||
        throw(ArgumentError("tolerance must not be negative, got $(tolerance)"))
    return _isnegligible(setdiff(a, b), tolerance)
end

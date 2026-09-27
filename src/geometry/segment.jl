# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Segment(start::Point, stop::Point)

A straight run between two points.

Unlike a [`AARect`](@ref) a segment is not axis-aligned, so its two endpoints cannot be
recovered from a pair of intervals and the type is what keeps each `x` with its own `y`.
Its endpoints are ordered: the segment from one point to another is not `==` to the segment
back, though the two have the same [`distance`](@ref).

A segment whose endpoints coincide is allowed and has a distance of zero.

# Examples
```jldoctest
julia> distance(Segment(Point(0, 0), Point(3, 4)))
5.0

julia> Segment(Point(0, 0), Point(1, 1)) == Segment(Point(1, 1), Point(0, 0))
false
```

See also [`Point`](@ref) and [`distance`](@ref).
"""
struct Segment
    "Where the segment begins."
    start::Point
    "Where the segment ends."
    stop::Point
end

function Base.:(==)(a::Segment, b::Segment)
    return a.start == b.start && a.stop == b.stop
end

function Base.hash(segment::Segment, h::UInt)
    return hash(segment.stop, hash(segment.start, hash(:Segment, h)))
end

function Base.show(io::IO, segment::Segment)
    return print(io, "Segment(", segment.start, ", ", segment.stop, ")")
end

Base.eltype(::Type{Segment}) = Coordinate

distance(segment::Segment) = distance(segment.start, segment.stop)

function translate(segment::Segment, east::Real, north::Real)
    return Segment(
        translate(segment.start, east, north), translate(segment.stop, east, north)
    )
end

function transform(orientation::Orientation, segment::Segment)
    return Segment(
        transform(orientation, segment.start), transform(orientation, segment.stop)
    )
end

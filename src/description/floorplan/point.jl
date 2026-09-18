# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractPoint

The supertype of the points a floorplan is measured in.

There is one implementation, [`Point`](@ref), and this exists so that there can be another
without any signature changing — a second coordinate precision alongside the first, which a
constant alone cannot express.

A subtype provides `x`, `y`, [`translate`](@ref) and [`transform`](@ref).
"""
abstract type AbstractPoint end

"""
    Point(x, y)

A point in the plane, held at the floorplan's own precision.

The two coordinates are held as [`Coordinate`](@ref) whatever they are written as. `x`
increases to the east and `y` to the north, as everywhere here.

Points add and subtract as displacements do, and scale by a number on either side. A negative
zero is stored as a positive one, so two points written the two ways are one point — they
would otherwise compare equal and hash apart.

# Examples
```jldoctest
julia> Point(1, 2) + Point(3, 4)
Point(4.0, 6.0)

julia> 2 * Point(1.5, -1.0)
Point(3.0, -2.0)

julia> Point(-0.0, 0.0) === Point(0.0, 0.0)
true
```

See also [`handle_point`](@ref), [`distance`](@ref) and [`Segment`](@ref).
"""
struct Point <: AbstractPoint
    "How far east of the origin, the `x` coordinate."
    x::Coordinate
    "How far north of the origin, the `y` coordinate."
    y::Coordinate

    # The canonicalisation is in here rather than in an outer constructor because there is no
    # shape to convert from: the arguments are the fields. An outer constructor would leave the
    # generated inner one reachable, and a point built through it could hold the negative zero
    # that this exists to remove.
    Point(x::Real, y::Real) = new(_canonical(x), _canonical(y))
end

"""
    Point(point::AbstractPoint)

Return `point` as a [`Point`](@ref), whatever implementation it arrived as.

A `Point` is returned unchanged. Note that a subtype holding a wider coordinate type loses
precision, because the result holds [`Coordinate`](@ref).
"""
Point(point::AbstractPoint) = Point(point.x, point.y)

Point(point::Point) = point
Base.convert(::Type{Point}, point::AbstractPoint) = Point(point)

"""
    Point(coordinates::Tuple{Real,Real})

Return the point written `(x, y)`.

A pair converts to a point implicitly, so a keyword or field declared `::Point` takes the
two-element tuple an author is likely to write for a displacement.
"""
Point(coordinates::Tuple{Real,Real}) = Point(coordinates[1], coordinates[2])

Base.convert(::Type{Point}, coordinates::Tuple{Real,Real}) = Point(coordinates)

Base.:(==)(a::Point, b::Point) = a.x == b.x && a.y == b.y
Base.hash(point::Point, h::UInt) = hash(point.y, hash(point.x, hash(:Point, h)))
Base.show(io::IO, point::Point) = print(io, "Point(", point.x, ", ", point.y, ")")

# Declared on the concrete types for the same reason as on `AARect`: the supertype is where a
# second precision would join, so it must not answer for one.
Base.eltype(::Type{Point}) = Coordinate

"""
    isapprox(a::Point, b::Point; kwargs...) -> Bool

Return whether `a` and `b` are the same point to within a tolerance.

Keywords are `isapprox`'s own — `atol` is the one to reach for, because floorplan coordinates
are measurements and the interesting tolerance is an absolute distance rather than a relative
one.
"""
function Base.isapprox(a::Point, b::Point; kwargs...)
    return isapprox(a.x, b.x; kwargs...) && isapprox(a.y, b.y; kwargs...)
end

Base.:+(a::Point, b::Point) = Point(a.x + b.x, a.y + b.y)
Base.:-(a::Point, b::Point) = Point(a.x - b.x, a.y - b.y)
Base.:-(point::Point) = Point(-point.x, -point.y)
# The parameter is `factor` rather than `scale` because `scale` is a function in this module,
# and a parameter shadowing it here would read as a call to it.
Base.:*(point::Point, factor::Real) = Point(point.x * factor, point.y * factor)
Base.:*(factor::Real, point::Point) = point * factor
Base.:/(point::Point, factor::Real) = Point(point.x / factor, point.y / factor)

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

"""
    distance(a::Point, b::Point) -> Coordinate
    distance(segment::Segment) -> Coordinate

Return the straight-line distance between two points, or the length of `segment`.

The result is in whatever unit the coordinates were written in; nothing here carries a unit.

# Examples
```jldoctest
julia> distance(Point(0, 0), Point(3, 4))
5.0
```
"""
distance(a::Point, b::Point) = hypot(b.x - a.x, b.y - a.y)
distance(segment::Segment) = distance(segment.start, segment.stop)

"""
    translate(point::Point, east::Real, north::Real) -> Point
    translate(segment::Segment, east::Real, north::Real) -> Segment

Return `point` or `segment` moved `east` in `x` and `north` in `y`.

A negative displacement is as ordinary as a positive one.
"""
translate(point::Point, east::Real, north::Real) = Point(point.x + east, point.y + north)

function translate(segment::Segment, east::Real, north::Real)
    return Segment(
        translate(segment.start, east, north), translate(segment.stop, east, north)
    )
end

"""
    transform(orientation::Orientation, point::Point) -> Point
    transform(orientation::Orientation, segment::Segment) -> Segment

Return `point` or `segment` placed under `orientation`, about the origin.

A segment's endpoints keep their order, so the image of the start is the start of the image.

# Examples
```jldoctest
julia> transform(R90, Point(2, 1))
Point(-1.0, 2.0)
```

!!! warning "Rotation is about the origin, not about the shape"
    A point away from the origin moves as well as turning. Translating it back is the
    caller's business.
"""
function transform(orientation::Orientation, point::Point)
    x, y = transform(orientation, point.x, point.y)
    return Point(x, y)
end

function transform(orientation::Orientation, segment::Segment)
    return Segment(
        transform(orientation, segment.start), transform(orientation, segment.stop)
    )
end

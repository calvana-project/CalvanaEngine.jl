# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Point(x, y)

A point in the plane, which is also a displacement.

The two coordinates are held as [`Coordinate`](@ref) whatever they are written as. `x`
increases to the east and `y` to the north, throughout the package.

Points add and subtract as displacements do, and scale by a number on either side. A negative
zero is stored as a positive one, so two points written the two ways are one point; they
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

See also [`handle_point`](@ref) and [`distance`](@ref).
"""
struct Point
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

Base.eltype(::Type{Point}) = Coordinate

"""
    isapprox(a::Point, b::Point; kwargs...) -> Bool

Return whether `a` and `b` are the same point to within a tolerance.

Keywords are `isapprox`'s own. `atol` is the one to reach for, because coordinates are
measurements and the interesting tolerance is an absolute distance rather than a relative one.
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
    distance(a::Point, b::Point) -> Coordinate

Return the straight-line distance between `a` and `b`.

The result is in whatever unit the coordinates were written in; nothing here carries a unit.

# Examples
```jldoctest
julia> distance(Point(0, 0), Point(3, 4))
5.0
```
"""
distance(a::Point, b::Point) = hypot(b.x - a.x, b.y - a.y)

translate(point::Point, offset::Point) = point + offset

function transform(point::Point, orientation::Orientation; about::Point=Point(0, 0))
    x, y = _turn(orientation, point.x - about.x, point.y - about.y)
    return Point(x + about.x, y + about.y)
end

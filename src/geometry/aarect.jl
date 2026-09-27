# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractRect

The supertype of the axis-aligned rectangles a region can be stored as.

A region is stored as rectangles whose edges run with the axes, and only those: the
decomposition into strips that gives a region one canonical form has no meaning for a
rectangle at an angle. A subtype that is not axis-aligned is not something
[`Footprint`](@ref) can hold.

There is one implementation, [`AARect`](@ref), and this exists so that there can be another
without any signature changing — a second coordinate precision alongside the first, which a
constant alone cannot express.

A subtype provides [`width`](@ref), [`height`](@ref), [`area`](@ref),
[`handle_point`](@ref), [`translate`](@ref) and [`transform`](@ref). Note that how it stores
its four edges is its own business: nothing outside the implementation may read them.
"""
abstract type AbstractRect end

# Coordinates are a constant rather than a type parameter. The reasoning, and the one line to
# change, are in `precision.jl`.
"""
    AARect(west, south, east, north)

An axis-aligned rectangle, named by the four edges that bound it.

The four coordinates are held as [`Coordinate`](@ref), whatever they are written as. `west` is
the coordinate of the western edge rather than the edge itself, and the other three read the
same way — north is `+y` and east is `+x`, as everywhere else here.

Throws `ArgumentError` if either extent is not positive, which is also what catches the
corners being passed in the wrong order.

!!! note "A rectangle is how a region is stored, not what a region is"
    The operations on [`Footprint`](@ref) are the interface a caller is meant to hold. Code
    outside this module that takes a region apart into rectangles is code that has to be
    rewritten when a region can be something other than rectangles.

# Examples
```jldoctest
julia> rect = AARect(0.0, 0.0, 4.0, 3.0)
AARect(0.0, 0.0, 4.0, 3.0)

julia> width(rect), height(rect), area(rect)
(4.0, 3.0, 12.0)
```

See also [`Footprint`](@ref), [`bounds`](@ref) and [`handle_point`](@ref).
"""
struct AARect <: AbstractRect
    "The coordinate of the western edge, the smaller of the two in `x`."
    west::Coordinate
    "The coordinate of the southern edge, the smaller of the two in `y`."
    south::Coordinate
    "The coordinate of the eastern edge, the larger of the two in `x`."
    east::Coordinate
    "The coordinate of the northern edge, the larger of the two in `y`."
    north::Coordinate

    # The check is in here rather than in an outer constructor because there is no shape to
    # convert from: the arguments are the fields. An outer constructor would leave the
    # generated inner one reachable, and a rectangle built through it with its corners the
    # wrong way round is a negative width that every operation downstream would trust.
    function AARect(west::Real, south::Real, east::Real, north::Real)
        west < east || throw(
            ArgumentError(
                "a rect needs west < east, got west = $(west) and east = $(east)"
            ),
        )
        south < north || throw(
            ArgumentError(
                "a rect needs south < north, got south = $(south) and north = $(north)"
            ),
        )
        return new(_canonical(west), _canonical(south), _canonical(east), _canonical(north))
    end
end

function Base.:(==)(a::AARect, b::AARect)
    return a.west == b.west && a.south == b.south && a.east == b.east && a.north == b.north
end

function Base.hash(rect::AARect, h::UInt)
    return hash(rect.north, hash(rect.east, hash(rect.south, hash(rect.west, h))))
end

function Base.show(io::IO, rect::AARect)
    print(io, "AARect(", rect.west, ", ", rect.south, ", ")
    return print(io, rect.east, ", ", rect.north, ")")
end

"""
    AARect(rect::AbstractRect)

Return `rect` as an [`AARect`](@ref), whatever implementation it arrived as.

The two corners are read with [`handle_point`](@ref) rather than off any field, so this works
for a subtype storing its edges some other way — which is the whole of what
[`AbstractRect`](@ref) promises. An `AARect` is returned unchanged rather than rebuilt.

Note that a subtype holding a wider coordinate type loses precision here, because the result
holds [`Coordinate`](@ref) like every other rectangle in this module.
"""
function AARect(rect::AbstractRect)
    southwest = handle_point(rect, SOUTH_WEST)
    northeast = handle_point(rect, NORTH_EAST)
    return AARect(southwest.x, southwest.y, northeast.x, northeast.y)
end

AARect(rect::AARect) = rect
Base.convert(::Type{AARect}, rect::AbstractRect) = AARect(rect)

"""
    AARect(; width, height)

Return a rectangle of this size with its south-west corner on the origin.

Both keywords are required. This is the spelling for a shape drawn to be placed later, where
the four edges would all be written against a corner that is about to move anyway.

Throws `ArgumentError` if either is not positive.

# Examples
```jldoctest
julia> AARect(; width = 3, height = 5)
AARect(0.0, 0.0, 3.0, 5.0)
```
"""
function AARect(; width::Real, height::Real)
    width > 0 || throw(ArgumentError("a rect needs a positive width, got $(width)"))
    height > 0 || throw(ArgumentError("a rect needs a positive height, got $(height)"))
    return AARect(0, 0, width, height)
end

# Declared on the concrete type and not on `AbstractRect`: the supertype exists so that a
# second implementation can hold a different precision, and a method there would answer
# `Coordinate` on its behalf. Extra methods of a name Base already documents need no docstring.
Base.eltype(::Type{AARect}) = Coordinate

"""
    width(rect::AARect) -> Coordinate

Return how far `rect` extends in `x`, always positive.
"""
width(rect::AARect) = rect.east - rect.west

"""
    height(rect::AARect) -> Coordinate

Return how far `rect` extends in `y`, always positive.
"""
height(rect::AARect) = rect.north - rect.south

"""
    area(rect::AARect) -> Coordinate

Return the area `rect` covers, always positive.

The result is in the square of whatever unit the coordinates were written in; nothing here
carries a unit.
"""
area(rect::AARect) = width(rect) * height(rect)

"""
    handle_point(rect::AARect, handle::Handle) -> Point

Return the point on `rect` that `handle` names.

A corner is one of the rectangle's own corners exactly; an edge midpoint and the centre are
halfway along.

# Examples
```jldoctest
julia> handle_point(AARect(0.0, 0.0, 4.0, 2.0), NORTH_EAST)
Point(4.0, 2.0)

julia> handle_point(AARect(0.0, 0.0, 4.0, 2.0), CENTRE)
Point(2.0, 1.0)
```

See also [`Point`](@ref).
"""
function handle_point(rect::AARect, handle::Handle)
    east, north = _steps(handle)
    x = if east == -1
        rect.west
    elseif east == 1
        rect.east
    else
        (rect.west + rect.east) / 2
    end
    y = if north == -1
        rect.south
    elseif north == 1
        rect.north
    else
        (rect.south + rect.north) / 2
    end
    return Point(x, y)
end

"""
    translate(rect::AARect, east::Real, north::Real) -> AARect

Return `rect` moved `east` in `x` and `north` in `y`.

Its size is unchanged, so a negative displacement is as ordinary as a positive one.
"""
function translate(rect::AARect, east::Real, north::Real)
    return AARect(
        rect.west + east, rect.south + north, rect.east + east, rect.north + north
    )
end

"""
    transform(orientation::Orientation, rect::AARect) -> AARect

Return `rect` placed under `orientation`, about the origin.

An axis-aligned rectangle stays axis-aligned under all eight, which is the property that lets
a region be stored as rectangles at all. Note that the corners swap roles: what was the
northern edge of a rectangle turned by [`R90`](@ref) is its western edge, so the field
describing it afterwards is not the field that described it before.

# Examples
```jldoctest
julia> transform(R90, AARect(0.0, 0.0, 4.0, 2.0))
AARect(-2.0, 0.0, 0.0, 4.0)
```
"""
function transform(orientation::Orientation, rect::AARect)
    west, south = transform(orientation, rect.west, rect.south)
    east, north = transform(orientation, rect.east, rect.north)
    return AARect(min(west, east), min(south, north), max(west, east), max(south, north))
end

"""
    _check_scale(east::Real, north::Real)

Throw `ArgumentError` unless both scale factors are strictly positive.
"""
function _check_scale(east::Real, north::Real)
    east > 0 || throw(ArgumentError("a scale factor must be positive, got east = $(east)"))
    north > 0 ||
        throw(ArgumentError("a scale factor must be positive, got north = $(north)"))
    return nothing
end

"""
    _fixed_point(rect::AARect, about::Union{Handle,Point}) -> Point

Return the point a scale about `about` holds still, reading a handle on `rect`.
"""
_fixed_point(rect::AARect, about::Handle) = handle_point(rect, about)
_fixed_point(::AARect, about::Point) = about

"""
    _scale(rect::AARect, east::Real, north::Real, fixed::Point) -> AARect

Return `rect` scaled by `east` in `x` and `north` in `y` about `fixed`, unchecked.
"""
function _scale(rect::AARect, east::Real, north::Real, fixed::Point)
    return AARect(
        fixed.x + (rect.west - fixed.x) * east,
        fixed.y + (rect.south - fixed.y) * north,
        fixed.x + (rect.east - fixed.x) * east,
        fixed.y + (rect.north - fixed.y) * north,
    )
end

# Reflection is deliberately not reachable here. A negative factor is a scale composed with a
# mirror, and mirrors belong to `Orientation`, whose eight values are closed under composition
# and cost a table lookup. Letting one in through `scale` would put reflections in two places,
# one of them unenumerated.
"""
    scale(rect::AARect, factor::Real; about=CENTRE) -> AARect
    scale(rect::AARect, east::Real, north::Real; about=CENTRE) -> AARect

Return `rect` resized by `factor`, or by `east` in `x` and `north` in `y`, holding one point
still.

`about` names the point that does not move — a [`Handle`](@ref) read on `rect` itself, or a
[`Point`](@ref) anywhere in the frame, which need not be inside the rectangle. Scaling about
`SOUTH_WEST` grows a shape northwards and eastwards from that corner; about `CENTRE`, the
default, it grows in every direction at once.

Throws `ArgumentError` unless both factors are strictly positive. A factor of `1` is the
identity and is allowed.

!!! note "A negative factor is not a mirror"
    Reflections are [`Orientation`](@ref) values — compose one with a scale rather than
    reaching for a sign here.

# Examples
```jldoctest
julia> scale(AARect(0.0, 0.0, 4.0, 2.0), 2; about = SOUTH_WEST)
AARect(0.0, 0.0, 8.0, 4.0)

julia> scale(AARect(0.0, 0.0, 4.0, 2.0), 2, 1)
AARect(-2.0, 0.0, 6.0, 2.0)
```

See also [`Handle`](@ref) and [`transform`](@ref).
"""
function scale(rect::AARect, east::Real, north::Real; about::Union{Handle,Point}=CENTRE)
    _check_scale(east, north)
    return _scale(rect, east, north, _fixed_point(rect, about))
end

function scale(rect::AARect, factor::Real; about::Union{Handle,Point}=CENTRE)
    return scale(rect, factor, factor; about=about)
end

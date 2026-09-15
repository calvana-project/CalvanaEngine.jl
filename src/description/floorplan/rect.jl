# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractRect

The supertype of the rectangles a region can be stored as.

There is one implementation, [`Rect`](@ref), and this exists so that there can be another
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
    Rect(west, south, east, north)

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
julia> rect = Rect(0.0, 0.0, 4.0, 3.0)
Rect(0.0, 0.0, 4.0, 3.0)

julia> width(rect), height(rect), area(rect)
(4.0, 3.0, 12.0)
```

See also [`Footprint`](@ref), [`bounds`](@ref) and [`handle_point`](@ref).
"""
struct Rect <: AbstractRect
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
    function Rect(west::Real, south::Real, east::Real, north::Real)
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
        # Adding zero is what turns -0.0 into 0.0. Reflecting a coordinate of zero produces
        # the negative one, and although it compares equal to the positive one it is not
        # `isequal` to it -- so a set of coordinates would keep both, and the column between
        # them is a rectangle of no width that nothing downstream expects to exist. Adding the
        # zero of `Coordinate` rather than a literal keeps a fixed-point coordinate in its own
        # type.
        zero_coordinate = zero(Coordinate)
        return new(
            west + zero_coordinate,
            south + zero_coordinate,
            east + zero_coordinate,
            north + zero_coordinate,
        )
    end
end

function Base.:(==)(a::Rect, b::Rect)
    return a.west == b.west && a.south == b.south && a.east == b.east && a.north == b.north
end

function Base.hash(rect::Rect, h::UInt)
    return hash(rect.north, hash(rect.east, hash(rect.south, hash(rect.west, h))))
end

function Base.show(io::IO, rect::Rect)
    print(io, "Rect(", rect.west, ", ", rect.south, ", ")
    return print(io, rect.east, ", ", rect.north, ")")
end

"""
    width(rect::Rect) -> Coordinate

Return how far `rect` extends in `x`, always positive.
"""
width(rect::Rect) = rect.east - rect.west

"""
    height(rect::Rect) -> Coordinate

Return how far `rect` extends in `y`, always positive.
"""
height(rect::Rect) = rect.north - rect.south

"""
    area(rect::Rect) -> Coordinate

Return the area `rect` covers, always positive.

The result is in the square of whatever unit the coordinates were written in; nothing here
carries a unit.
"""
area(rect::Rect) = width(rect) * height(rect)

"""
    handle_point(rect::Rect, handle::Handle) -> Tuple{Coordinate,Coordinate}

Return the point on `rect` that `handle` names.

A corner is one of the rectangle's own corners exactly; an edge midpoint and the centre are
halfway along.

# Examples
```jldoctest
julia> handle_point(Rect(0.0, 0.0, 4.0, 2.0), NORTH_EAST)
(4.0, 2.0)

julia> handle_point(Rect(0.0, 0.0, 4.0, 2.0), CENTRE)
(2.0, 1.0)
```
"""
function handle_point(rect::Rect, handle::Handle)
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
    return (x, y)
end

"""
    translate(rect::Rect, east::Real, north::Real) -> Rect

Return `rect` moved `east` in `x` and `north` in `y`.

Its size is unchanged, so a negative displacement is as ordinary as a positive one.
"""
function translate(rect::Rect, east::Real, north::Real)
    return Rect(rect.west + east, rect.south + north, rect.east + east, rect.north + north)
end

"""
    transform(orientation::Orientation, rect::Rect) -> Rect

Return `rect` placed under `orientation`, about the origin.

An axis-aligned rectangle stays axis-aligned under all eight, which is the property that lets
a region be stored as rectangles at all. Note that the corners swap roles: what was the
northern edge of a rectangle turned by [`R90`](@ref) is its western edge, so the field
describing it afterwards is not the field that described it before.

# Examples
```jldoctest
julia> transform(R90, Rect(0.0, 0.0, 4.0, 2.0))
Rect(-2.0, 0.0, 0.0, 4.0)
```
"""
function transform(orientation::Orientation, rect::Rect)
    west, south = transform(orientation, rect.west, rect.south)
    east, north = transform(orientation, rect.east, rect.north)
    return Rect(min(west, east), min(south, north), max(west, east), max(south, north))
end

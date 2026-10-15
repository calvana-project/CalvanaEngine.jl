# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Coordinates are a constant rather than a type parameter. The reasoning, and the one line to
# change, are in `precision.jl`.
"""
    AARect(west, south, east, north)
    AARect(; width, height)

An axis-aligned rectangle, named by the four edges that bound it.

The four *Coordinates* are held as [`Coordinate`](@ref), whatever they are written as.
`west` is the *Coordinate* of the western edge rather than the edge itself, and the other
three read the same way. `x` increases to the east and `y` to the north, throughout the
package.

The keyword form builds a rectangle of that size with its south-west corner on the origin,
the spelling for a *Shape* drawn to be placed later.

An `AARect` is a *Shape*, so it is also a *Region*: [`area`](@ref), [`boundingbox`](@ref)
and the set operations all take one, and a union or a difference of rectangles is an
[`AARegion`](@ref).

Throws `ArgumentError` if either side is not positive, which is also what catches the
corners being passed in the wrong order.

# Examples
```jldoctest
julia> rect = AARect(0.0, 0.0, 4.0, 3.0)
AARect(0.0, 0.0, 4.0, 3.0)

julia> width(rect), height(rect), area(rect)
(4.0, 3.0, 12.0)

julia> AARect(; width=3, height=5)
AARect(0.0, 0.0, 3.0, 5.0)
```
"""
struct AARect <: AbstractShape
    "The *Coordinate* of the western edge, the smaller of the two in `x`."
    west::Coordinate
    "The *Coordinate* of the southern edge, the smaller of the two in `y`."
    south::Coordinate
    "The *Coordinate* of the eastern edge, the larger of the two in `x`."
    east::Coordinate
    "The *Coordinate* of the northern edge, the larger of the two in `y`."
    north::Coordinate

    # Validates and canonicalises: the arguments are the fields, so an outer constructor would
    # leave the generated one reachable, and a rectangle built through it with its corners the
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

function AARect(; width::Real, height::Real)
    width > 0 || throw(ArgumentError("a rect needs a positive width, got $(width)"))
    height > 0 || throw(ArgumentError("a rect needs a positive height, got $(height)"))
    return AARect(0, 0, width, height)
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
    width(rect::AARect) -> Coordinate

Return how far `rect` extends in `x`, always positive.

Defined for a rectangle alone: the width of an L-shaped *Region* has no single meaning, and
`width(boundingbox(region))` says which one is meant.
"""
width(rect::AARect) = rect.east - rect.west

"""
    height(rect::AARect) -> Coordinate

Return how far `rect` extends in `y`, always positive.
"""
height(rect::AARect) = rect.north - rect.south

area(rect::AARect) = width(rect) * height(rect)

boundingbox(rect::AARect) = rect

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

function translate(rect::AARect, offset::Point)
    return AARect(
        rect.west + offset.x,
        rect.south + offset.y,
        rect.east + offset.x,
        rect.north + offset.y,
    )
end

function transform(
    rect::AARect, orientation::Orientation; about::Union{Handle,Point}=Point(0, 0)
)
    fixed = _fixed_point(rect, about)
    west, south = _turn(orientation, rect.west - fixed.x, rect.south - fixed.y)
    east, north = _turn(orientation, rect.east - fixed.x, rect.north - fixed.y)
    return AARect(
        min(west, east) + fixed.x,
        min(south, north) + fixed.y,
        max(west, east) + fixed.x,
        max(south, north) + fixed.y,
    )
end

function scale(rect::AARect, factors::Tuple{Real,Real}; about::Union{Handle,Point}=CENTRE)
    _check_factors(factors)
    return _scale(rect, factors, _fixed_point(rect, about))
end

# A negative factor reflects, which swaps the two edges on that axis; `min` and `max` put them
# back in order, as they do in `transform`.
"""
    _scale(rect::AARect, factors::Tuple{Real,Real}, fixed::Point) -> AARect

Return `rect` scaled by `factors` about `fixed`, the factors unchecked.
"""
function _scale(rect::AARect, factors::Tuple{Real,Real}, fixed::Point)
    x, y = factors
    west = fixed.x + (rect.west - fixed.x) * x
    east = fixed.x + (rect.east - fixed.x) * x
    south = fixed.y + (rect.south - fixed.y) * y
    north = fixed.y + (rect.north - fixed.y) * y
    return AARect(min(west, east), min(south, north), max(west, east), max(south, north))
end

"""
    _hull(a::AARect, b::AARect) -> AARect

Return the smallest rectangle containing both `a` and `b`.
"""
function _hull(a::AARect, b::AARect)
    return AARect(
        min(a.west, b.west),
        min(a.south, b.south),
        max(a.east, b.east),
        max(a.north, b.north),
    )
end

# An AARect along an axis: what the search for facing regions reads off each rectangle.

"""
    Axis

One of the plane's two axes. A facing row from [`find_adjacency`](@ref) names the one its gap
is measured along: `X_AXIS` when one region is west of the other, `Y_AXIS` when one is south
of the other.
"""
@enum Axis::UInt8 begin
    X_AXIS = 1
    Y_AXIS = 2
end

@doc "Along `x`: one region west of the other, facing across a line `x = at`." X_AXIS
@doc "Along `y`: one region south of the other, facing across a line `y = at`." Y_AXIS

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

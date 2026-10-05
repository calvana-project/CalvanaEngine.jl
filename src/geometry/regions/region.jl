# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The Region and Shape supertypes, what every Region answers through its shapes whatever kind
# of shape it is made of, the helpers the transforms of every kind share, and placing one
# Region against another by their Handles.

"""
    AbstractRegion

Any set of points in a *Layer*'s plane: the supertype of *Shapes* and of the composite
*Regions* made of them.

A *Region* answers [`shapes`](@ref), and through it [`boundingbox`](@ref), [`area`](@ref),
[`handle_point`](@ref) and `isempty`; each concrete *Region* also answers
[`translate`](@ref), [`transform`](@ref) and [`scale`](@ref).
"""
abstract type AbstractRegion end

"""
    AbstractShape <: AbstractRegion

One connected drawing primitive, such as [`AARect`](@ref).

A *Shape* is a *Region* of one *Shape*, so everything that takes a *Region* takes a *Shape*:
its [`shapes`](@ref) are itself alone. Set operations over *Shapes* return a composite
*Region*, since a union or a difference of two *Shapes* is in general no single *Shape*.
"""
abstract type AbstractShape <: AbstractRegion end

shapes(shape::AbstractShape) = (shape,)

Base.isempty(region::AbstractRegion) = isempty(shapes(region))

# Summing over the shapes is right because their interiors are pairwise disjoint, which the
# contract of `shapes` requires.
area(region::AbstractRegion) = sum(area, shapes(region); init=zero(Coordinate))

function boundingbox(region::AbstractRegion)
    isempty(region) && throw(
        ArgumentError("an empty region has no bounding box; nothing encloses no points")
    )
    return mapreduce(boundingbox, _hull, shapes(region))
end

function handle_point(region::AbstractRegion, handle::Handle)
    return handle_point(boundingbox(region), handle)
end

"""
    _fixed_point(region::AbstractRegion, about::Union{Handle,Point}) -> Point

Return the point a transform or a scale about `about` holds still: a *Handle* read on the
*Bounding box* of `region`, or the point itself.
"""
_fixed_point(region::AbstractRegion, about::Handle) = handle_point(region, about)
_fixed_point(::AbstractRegion, about::Point) = about

"""
    _check_factors(factors::Tuple{Real,Real})

Validate that neither scale factor is zero.
"""
function _check_factors(factors::Tuple{Real,Real})
    x, y = factors
    iszero(x) && throw(ArgumentError("a scale factor cannot be zero, got x = $(x)"))
    iszero(y) && throw(ArgumentError("a scale factor cannot be zero, got y = $(y)"))
    return nothing
end

# The conveniences reach the typed methods through one forwarder each, for every point, shape
# and region at once.
translate(x, offset::Tuple{Real,Real}) = translate(x, Point(offset))

function scale(x, factor::Real; about::Union{Handle,Point}=CENTRE)
    return scale(x, (factor, factor); about=about)
end

# Both boxes are read in the frame the result is expressed in: `extent` already turned by the
# orientation of whatever is being placed, and `target` where it sits. Reading a handle before
# the turn instead would give a different point for the same two handles under a mirror, so
# turning something would also move it.
"""
    handle_origin(extent, handle::Handle, target, at::Handle; offset=Point(0, 0)) -> Point

Return where a *Frame*'s origin goes so that `handle` on `extent` lands on `at` on `target`,
moved by `offset`.

`extent` and `target` are *Shapes* or *Regions*, each read on its [`boundingbox`](@ref), in
the *Frame* the result is expressed in. `extent` is what is being placed, already turned
under whatever *Orientation* it carries, and `target` is what it is placed against, as that
sits. The result is the point to translate by, so the same two *Handles* give the same
placement whichever *Orientation* the placed thing has.

`offset` is one of:

- **a pair or a [`Point`](@ref)**, a displacement in the *Frame*'s own axes;
- **a number**, a clearance along the one direction the two *Handles* name, away from
  `target` and negative to overlap. *My west side against your east side* names east, so
  `offset = 1` there is `offset = (1, 0)`, and on the other side, *my east side against your
  west side*, it is `(-1, 0)`: moving a part to the other side of its neighbour changes the
  *Handles* and not the sign.

Throws `ArgumentError` for a non-zero number between two *Handles* that name no single
direction: a centre on a centre names none, and two diagonally opposite corners name two.

# Examples
```jldoctest
julia> part = AARect(0.0, 0.0, 4.0, 2.0); against = AARect(0.0, 0.0, 10.0, 10.0);

julia> handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset = 1)
Point(11.0, 0.0)

julia> handle_origin(part, CENTRE, against, CENTRE)
Point(3.0, 4.0)
```

See also [`handle_point`](@ref) and [`Handle`](@ref).
"""
function handle_origin(
    extent::AbstractRegion,
    handle::Handle,
    target::AbstractRegion,
    at::Handle;
    offset::Union{Point,Tuple{Real,Real},Real}=Point(0, 0),
)
    landing = handle_point(target, at) + _displacement(offset, handle, at)
    return landing - handle_point(extent, handle)
end

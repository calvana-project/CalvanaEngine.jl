# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Compass words are safe here in a way they are not for a rotation: north is `+y` and east is
# `+x` whichever way rotations are taken to turn, so a handle name cannot be read two ways.
"""
    Handle

A named point on an axis-aligned *Bounding box*: one of its four corners, the midpoint of
one of its four edges, or its centre.

A *Handle* on any *Shape* or *Region* is read on its [`boundingbox`](@ref), with
[`handle_point`](@ref). For a *Region* with a notch in its south-west corner, the
`SOUTH_WEST` *Handle* is therefore a point the *Region* does not contain.

The nine are `SOUTH_WEST`, `SOUTH`, `SOUTH_EAST`, `WEST`, `CENTRE`, `EAST`, `NORTH_WEST`,
`NORTH` and `NORTH_EAST`; north is `+y` and east is `+x`. A *Handle* is what one thing is
placed against another by: *my north-east corner at your north-west corner* abuts two
things, and *my centre at your centre* centres one on the other. Any other point of a box is
a *Handle* plus a displacement, so nine is the whole set.

- **`transform(handle, orientation)`** gives the *Handle* a named point becomes when what
  carries it is placed under `orientation`.
- **`opposite(handle)`** gives the *Handle* diametrically across the box.
- **`Handle(name::Symbol)`** looks a value up by name.

[`HANDLES`](@ref) lists them in the order above, which is bottom row first and then upwards.

# Examples
```jldoctest
julia> opposite(NORTH_EAST)
SOUTH_WEST

julia> transform(NORTH_EAST, R90)
NORTH_WEST
```

See also [`Orientation`](@ref).
"""
@enum Handle::UInt8 begin
    SOUTH_WEST = 1
    SOUTH = 2
    SOUTH_EAST = 3
    WEST = 4
    CENTRE = 5
    EAST = 6
    NORTH_WEST = 7
    NORTH = 8
    NORTH_EAST = 9
end

@doc "The bottom-left corner of a box." SOUTH_WEST
@doc "The midpoint of the bottom edge of a box." SOUTH
@doc "The bottom-right corner of a box." SOUTH_EAST
@doc "The midpoint of the left edge of a box." WEST
@doc "The centre of a box, in both axes." CENTRE
@doc "The midpoint of the right edge of a box." EAST
@doc "The top-left corner of a box." NORTH_WEST
@doc "The midpoint of the top edge of a box." NORTH
@doc "The top-right corner of a box." NORTH_EAST

# Shown by name for the same reason an orientation is: the stored code is an index, and a
# caller can do nothing with it.
Base.show(io::IO, ::MIME"text/plain", handle::Handle) = print(io, Symbol(handle))

"""
    HANDLES

Every [`Handle`](@ref), bottom row first and then upwards, each row from west to east.

Error messages name the values in this order.
"""
const HANDLES = (
    SOUTH_WEST, SOUTH, SOUTH_EAST, WEST, CENTRE, EAST, NORTH_WEST, NORTH, NORTH_EAST
)

# The declaration order is the three-by-three grid read the way the axes run, so a handle's
# position is arithmetic on its code rather than a second table to keep in step with the
# names: `(code - 1) % 3 - 1` is the eastward step and `(code - 1) ÷ 3 - 1` the northward one,
# each of them -1, 0 or 1.
"""
    _steps(handle::Handle) -> Tuple{Int8,Int8}

Return how far east and how far north `handle` sits from the centre of a box, each as `-1`,
`0` or `1`.
"""
function _steps(handle::Handle)
    code = Int(handle) - 1
    return (Int8(code % 3 - 1), Int8(code ÷ 3 - 1))
end

"""
    _handle(east::Integer, north::Integer) -> Handle

Return the [`Handle`](@ref) sitting `east` and `north` from the centre, each `-1`, `0` or
`1`.

Throws `AssertionError` for any other pair: no step of a *Handle*, turned or negated, can
give one, so it is a bug and not a caller's mistake.
"""
function _handle(east::Integer, north::Integer)
    (east in -1:1 && north in -1:1) || throw(
        AssertionError(
            "($(east), $(north)) is not a handle position; each must be -1, 0 or 1"
        ),
    )
    return HANDLES[(north + 1) * 3 + (east + 1) + 1]
end

"""
    Handle(name::Symbol) -> Handle
    Handle(name::AbstractString) -> Handle

Return the *Handle* written `name`.

Throws `ArgumentError` naming the nine accepted spellings otherwise.

# Examples
```jldoctest
julia> Handle(:SOUTH_EAST)
SOUTH_EAST
```
"""
function Handle(name::Symbol)
    for handle in HANDLES
        Symbol(handle) === name && return handle
    end
    return throw(
        ArgumentError(
            "`$(name)` is not a handle; the handles are " *
            join(("`$(h)`" for h in HANDLES), ", "),
        ),
    )
end

Handle(name::AbstractString) = Handle(Symbol(name))

function transform(handle::Handle, orientation::Orientation)
    east, north = _steps(handle)
    return _handle(_turn(orientation, east, north)...)
end

"""
    opposite(handle::Handle) -> Handle

Return the *Handle* diametrically across the box from `handle`.

[`CENTRE`](@ref) is opposite itself; every other *Handle* is opposite a different one, so
applying this twice returns what was given.

# Examples
```jldoctest
julia> opposite(NORTH), opposite(SOUTH_EAST), opposite(CENTRE)
(SOUTH, NORTH_WEST, CENTRE)
```
"""
function opposite(handle::Handle)
    east, north = _steps(handle)
    return _handle(-east, -north)
end

# Derived from the steps rather than tabulated, for the same reason `_steps` is: a hand-typed
# nine-by-nine table of directions is the artefact these types exist to remove, and a single
# transposed entry in it would place a part on the wrong side of its neighbour.
"""
    _separation(mine::Handle, theirs::Handle) -> Point

Return the unit direction a clearance between two boxes runs in, when `mine` is placed at
`theirs`.

An axis separates the two when the step along it is opposite on the two *Handles* and
non-zero on `theirs`: *my west side against your east side* is eastward. Exactly one such
axis is required.

Throws `ArgumentError` where none separates them, as a centre on a centre or a west edge on
a west edge does, and where both do, as two diagonally opposite corners do.
"""
function _separation(mine::Handle, theirs::Handle)
    mine_east, mine_north = _steps(mine)
    theirs_east, theirs_north = _steps(theirs)
    east = theirs_east != 0 && mine_east == -theirs_east ? theirs_east : 0
    north = theirs_north != 0 && mine_north == -theirs_north ? theirs_north : 0
    count = (east != 0) + (north != 0)
    count == 1 || throw(
        ArgumentError(
            "`$(mine)` against `$(theirs)` names " *
            (count == 0 ? "no direction" : "two directions") *
            " to separate along, so a clearance between them is undefined; give the " *
            "offset as a pair instead",
        ),
    )
    return Point(east, north)
end

"""
    _displacement(offset, mine::Handle, theirs::Handle) -> Point

Return `offset` as a displacement: a [`Point`](@ref) or a pair as it stands, a number as
that clearance along the one direction `mine` placed at `theirs` names.

A number of zero is returned as no displacement whatever the *Handles*, since it asks for
none.
"""
_displacement(offset::Point, ::Handle, ::Handle) = offset
_displacement(offset::Tuple{Real,Real}, ::Handle, ::Handle) = Point(offset)
function _displacement(offset::Real, mine::Handle, theirs::Handle)
    iszero(offset) && return Point(0, 0)
    return _separation(mine, theirs) * offset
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

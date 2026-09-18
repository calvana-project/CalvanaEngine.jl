# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Compass words are safe here in a way they are not for a rotation: north is `+y` and east is
# `+x` whichever way rotations are taken to turn, so a handle name cannot be read two ways.
"""
    Handle

A named point on the extent of something placed — one of the four corners, the four edge
midpoints, or the centre.

North is `+y` and east is `+x`. The nine are `SOUTH_WEST`, `SOUTH`, `SOUTH_EAST`, `WEST`,
`CENTRE`, `EAST`, `NORTH_WEST`, `NORTH` and `NORTH_EAST`.

A handle is what one thing is positioned against another by — *my north-east corner at your
north-west corner* abuts two things, and *my centre at your centre* centres one on the
other. Any
point on the perimeter is a handle plus a translation, so nine is the whole set: a third of
the way along the north edge is the north-west corner and a displacement, and a second way
to write a point that already has one buys nothing.

- **`transform(orientation, handle)`** gives the handle a named point lands on when what
  carries it is placed under `orientation`.
- **`opposite(handle)`** gives the handle diametrically across the extent.
- **`Handle(name::Symbol)`** looks a value up by name.

[`HANDLES`](@ref) lists them in the order above, which is bottom row first and then upwards.

# Examples
```jldoctest
julia> opposite(NORTH_EAST)
SOUTH_WEST

julia> transform(R90, NORTH_EAST)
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

@doc "The bottom-left corner of an extent." SOUTH_WEST
@doc "The midpoint of the bottom edge of an extent." SOUTH
@doc "The bottom-right corner of an extent." SOUTH_EAST
@doc "The midpoint of the left edge of an extent." WEST
@doc "The centre of an extent, in both axes." CENTRE
@doc "The midpoint of the right edge of an extent." EAST
@doc "The top-left corner of an extent." NORTH_WEST
@doc "The midpoint of the top edge of an extent." NORTH
@doc "The top-right corner of an extent." NORTH_EAST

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

Return how far east and how far north `handle` sits from the centre of an extent, each as
`-1`, `0` or `1`.
"""
function _steps(handle::Handle)
    code = Int(handle) - 1
    return (Int8(code % 3 - 1), Int8(code ÷ 3 - 1))
end

"""
    _handle(east::Integer, north::Integer) -> Handle

Return the [`Handle`](@ref) sitting `east` and `north` from the centre, each `-1`, `0` or
`1`.

Throws `ArgumentError` for any other pair, which cannot arise from a step of a handle and so
reports a corrupted table rather than a caller's mistake.
"""
function _handle(east::Integer, north::Integer)
    (east in -1:1 && north in -1:1) || throw(
        ArgumentError(
            "($(east), $(north)) is not a handle position; each must be -1, 0 or 1"
        ),
    )
    return HANDLES[(north + 1) * 3 + (east + 1) + 1]
end

"""
    Handle(name::Symbol) -> Handle
    Handle(name::AbstractString) -> Handle

Return the handle written `name`.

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

"""
    transform(orientation::Orientation, handle::Handle) -> Handle

Return the handle that `handle` becomes when what carries it is placed under `orientation`.

Placing a shape moves its named points with it: the corner that was the north-east one is
still the same corner of the same shape, but it is somewhere else on the result. Note that
this is what a template's own handles mean after it has been placed, and it is why a
placement cannot be read without knowing the orientation it was placed under.

[`CENTRE`](@ref) is the only handle every orientation leaves where it is.

# Examples
```jldoctest
julia> transform(R90, NORTH_EAST)
NORTH_WEST

julia> transform(MX, NORTH_EAST)
SOUTH_EAST

julia> transform(R180, CENTRE)
CENTRE
```
"""
function transform(orientation::Orientation, handle::Handle)
    east, north = _steps(handle)
    return _handle(transform(orientation, east, north)...)
end

"""
    opposite(handle::Handle) -> Handle

Return the handle diametrically across the extent from `handle`.

[`CENTRE`](@ref) is opposite itself; every other handle is opposite a different one, so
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

Return the unit direction a gap between two extents runs in, when `mine` is placed at
`theirs`.

An axis separates the two when the step along it is opposite on the two handles and non-zero
on `theirs` — *my west side against your east side* is eastward. Exactly one such axis is
required.

Throws `ArgumentError` where none separates them, as a centre on a centre or a west edge on a
west edge does, and where both do, as two diagonally opposite corners do.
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
            " to separate along, so a gap between them is undefined; give an offset instead",
        ),
    )
    return Point(east, north)
end

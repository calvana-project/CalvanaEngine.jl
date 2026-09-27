# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Rotations here are counter-clockwise, and that is a decision rather than an inherited
# convention. The eight spellings are the ones chip layout tooling uses and they are stable
# across it; their *sense* is not. Published references give `R90` as clockwise and as
# counter-clockwise, and a released tool has been reported interchanging the two reflections
# that involve a quarter turn while converting between formats.
#
# The two readings differ by exactly two transpositions -- `R90` with `R270`, and `MXR90`
# with `MYR90`. `R0`, `R180`, `MX` and `MY` mean the same thing under both. So adopting the
# wrong sense is correct for half of its inputs and silently mirrored for the other half,
# which is why the sense is written down here and pinned by a test rather than left to the
# reader.
"""
    Orientation

One of the eight positions an axis-aligned shape can be placed in without changing its size.

Rotations are **counter-clockwise** about the origin, with `x` increasing to the right and
`y` increasing upwards:

| Value | Maps `(x, y)` to | |
|---|---|---|
| `R0` | `( x,  y)` | the identity |
| `R90` | `(-y,  x)` | quarter turn |
| `R180` | `(-x, -y)` | half turn |
| `R270` | `( y, -x)` | three-quarter turn |
| `MX` | `( x, -y)` | mirrored across the `x` axis |
| `MY` | `(-x,  y)` | mirrored across the `y` axis |
| `MXR90` | `( y,  x)` | mirrored across the line `y = x` |
| `MYR90` | `(-y, -x)` | mirrored across the line `y = -x` |

These eight are the whole of it, and they are closed under composition — the product of any
two is again one of them, so no other value can arise. `MXR90` is `MX` followed by `R90`,
and `MYR90` is `MY` followed by `R90`.

- **`a * b`** applies `b` first and then `a`, the order matrix multiplication reads in. Note
  that the product does **not** commute: `R90 * MX` is `MXR90`, while `MX * R90` is `MYR90`.
- **`inv(o)`** is the orientation undoing `o`, and **`one(Orientation)`** is `R0`.
- **`Orientation(name::Symbol)`** looks a value up by name.

Compass spellings — `N`, `S`, `E`, `W`, `FN`, `FS`, `FE`, `FW` — are deliberately **not**
accepted, because which rotation each one names depends on a sense that published sources
disagree about. [`ORIENTATIONS`](@ref) lists the accepted values in the order above.

# Examples
```jldoctest
julia> R90 * R90
R180

julia> R90 * MX == MXR90
true

julia> MX * R90 == MXR90
false

julia> inv(R90)
R270
```

See also [`transform`](@ref) and [`isreflection`](@ref).
"""
@enum Orientation::UInt8 begin
    R0 = 1
    R90 = 2
    R180 = 3
    R270 = 4
    MX = 5
    MY = 6
    MXR90 = 7
    MYR90 = 8
end

@doc "The identity orientation, mapping `(x, y)` to `(x, y)`." R0
@doc "A counter-clockwise quarter turn, mapping `(x, y)` to `(-y, x)`." R90
@doc "A half turn, mapping `(x, y)` to `(-x, -y)`." R180
@doc "A counter-clockwise three-quarter turn, mapping `(x, y)` to `(y, -x)`." R270
@doc "A reflection across the `x` axis, mapping `(x, y)` to `(x, -y)`." MX
@doc "A reflection across the `y` axis, mapping `(x, y)` to `(-x, y)`." MY
@doc "[`MX`](@ref) followed by [`R90`](@ref), mapping `(x, y)` to `(y, x)`." MXR90
@doc "[`MY`](@ref) followed by [`R90`](@ref), mapping `(x, y)` to `(-y, -x)`." MYR90

# The default enumeration display appends the type and the stored code, and the code is an
# implementation detail: it is an index into the tables below, not something a caller can do
# anything with. Printing the name alone also makes a shown value read the same as the name
# that produces it.
function Base.show(io::IO, ::MIME"text/plain", orientation::Orientation)
    return print(io, Symbol(orientation))
end

"""
    ORIENTATIONS

Every [`Orientation`](@ref), in the order its documentation lists them.

The four rotations come first and the four reflections after, so the first half of the tuple
is the rotation subgroup. Error messages name the values in this order.
"""
const ORIENTATIONS = (R0, R90, R180, R270, MX, MY, MXR90, MYR90)

# Row-major `(a, b, c, d)` for the matrix `[a b; c d]`, in `ORIENTATIONS` order. Entries are
# `Int8` so a composition cannot overflow and a transformed coordinate keeps the type it was
# given rather than widening to `Int64`.
"""
    _MATRICES

The matrix of each [`Orientation`](@ref) as `(a, b, c, d)` for `[a b; c d]`, in
[`ORIENTATIONS`](@ref) order.
"""
const _MATRICES = NTuple{4,Int8}[
    (1, 0, 0, 1),
    (0, -1, 1, 0),
    (-1, 0, 0, -1),
    (0, 1, -1, 0),
    (1, 0, 0, -1),
    (-1, 0, 0, 1),
    (0, 1, 1, 0),
    (0, -1, -1, 0),
]

"""
    _product(left::NTuple{4,Int8}, right::NTuple{4,Int8}) -> NTuple{4,Int8}

Return the matrix product `left * right`, both given as `(a, b, c, d)` for `[a b; c d]`.
"""
function _product(left::NTuple{4,Int8}, right::NTuple{4,Int8})
    a1, b1, c1, d1 = left
    a2, b2, c2, d2 = right
    return (a1 * a2 + b1 * c2, a1 * b2 + b1 * d2, c1 * a2 + d1 * c2, c1 * b2 + d1 * d2)
end

"""
    _named(matrix::NTuple{4,Int8}) -> Orientation

Return the [`Orientation`](@ref) whose matrix is `matrix`.

Throws `ArgumentError` if none has it, which cannot happen for a product of two of them and
so reports a corrupted table rather than a caller's mistake.
"""
function _named(matrix::NTuple{4,Int8})
    index = findfirst(==(matrix), _MATRICES)
    index === nothing && throw(
        ArgumentError("no orientation has the matrix $(matrix); the table is inconsistent"),
    )
    return ORIENTATIONS[index]
end

# Built by multiplying the matrices rather than written out. A hand-typed 8-by-8 table of
# names is the exact artefact this type exists to remove: a single transposed entry mirrors
# every shape placed under one orientation and nothing else, which no invariant catches.
"""
    _COMPOSITION

The product of every pair of orientations, indexed `[Int(a), Int(b)]` for `a * b`.
"""
const _COMPOSITION = Orientation[
    _named(_product(_MATRICES[left], _MATRICES[right])) for left in 1:8, right in 1:8
]

"""
    _INVERSES

The inverse of each [`Orientation`](@ref), in [`ORIENTATIONS`](@ref) order.
"""
const _INVERSES = Orientation[
    ORIENTATIONS[findfirst(==(R0), _COMPOSITION[index, :])] for index in 1:8
]

"""
    Orientation(name::Symbol) -> Orientation
    Orientation(name::AbstractString) -> Orientation

Return the orientation written `name`.

Throws `ArgumentError` naming the eight accepted spellings otherwise. Compass names such as
`:N` or `:FE` are among the values rejected — see [`Orientation`](@ref) for why.

# Examples
```jldoctest
julia> Orientation(:MXR90)
MXR90

julia> Orientation("R270")
R270
```
"""
function Orientation(name::Symbol)
    for orientation in ORIENTATIONS
        Symbol(orientation) === name && return orientation
    end
    return throw(
        ArgumentError(
            "`$(name)` is not an orientation; the orientations are " *
            join(("`$(o)`" for o in ORIENTATIONS), ", "),
        ),
    )
end

Orientation(name::AbstractString) = Orientation(Symbol(name))

"""
    *(left::Orientation, right::Orientation) -> Orientation

Return the orientation that applies `right` and then `left`.

That is the order matrix multiplication reads in, and it is the order frames compose down a
containment path: a child written under a parent ends up at `parent * child`. Note that the
product does not commute.

# Examples
```jldoctest
julia> R90 * MX
MXR90

julia> MX * R90
MYR90
```
"""
Base.:*(left::Orientation, right::Orientation) = _COMPOSITION[Int(left), Int(right)]

"""
    one(::Type{Orientation}) -> Orientation

Return [`R0`](@ref), the orientation that leaves every point where it is.
"""
Base.one(::Type{Orientation}) = R0

"""
    inv(orientation::Orientation) -> Orientation

Return the orientation undoing `orientation`, so that their product is [`R0`](@ref).

Every reflection is its own inverse; of the rotations only [`R0`](@ref) and [`R180`](@ref)
are.

# Examples
```jldoctest
julia> inv(R90)
R270

julia> inv(MXR90)
MXR90
```
"""
Base.inv(orientation::Orientation) = _INVERSES[Int(orientation)]

"""
    isreflection(orientation::Orientation) -> Bool

Return whether `orientation` reverses handedness — whether it is one of the four whose name
begins with `M`.

A shape and its reflection cannot be brought together by any rotation, so this is what
distinguishes an instance that has been flipped from one that has only been turned.

# Examples
```jldoctest
julia> isreflection(MX), isreflection(R270)
(true, false)
```
"""
isreflection(orientation::Orientation) = Int(orientation) > 4

"""
    transform(orientation::Orientation, x::Real, y::Real) -> Tuple{Real,Real}

Return the point `(x, y)` under `orientation`, about the origin.

The result's element type is whatever `x` and `y` promote to; the orientation itself
contributes only `-1`, `0` and `1`, so a point given in `Float64` stays in `Float64`.

!!! warning "Rotation is about the origin, not about the shape"
    A shape not centred on the origin moves as well as turning. Translating it back is the
    caller's business, and where it should be translated to depends on what the shape is
    being placed against.

# Examples
```jldoctest
julia> transform(R90, 2.0, 1.0)
(-1.0, 2.0)

julia> transform(MX, 3, 4)
(3, -4)
```
"""
function transform(orientation::Orientation, x::Real, y::Real)
    a, b, c, d = _MATRICES[Int(orientation)]
    return (a * x + b * y, c * x + d * y)
end

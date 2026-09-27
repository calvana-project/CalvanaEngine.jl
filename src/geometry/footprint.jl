# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractFootprint

The supertype of the regions a floorplan is made of.

There is one implementation, [`Footprint`](@ref), and this exists so that there can be another
without any signature changing. Two are foreseen: a second coordinate precision, which a
constant alone cannot express, and a region held as polygons rather than as rectangles.

A subtype provides [`rects`](@ref), `isempty`, `union`, `intersect`, `setdiff`,
[`area`](@ref), [`bounds`](@ref), [`pieces`](@ref), [`translate`](@ref) and
[`transform`](@ref). Everything a tolerance parameterises — [`overlaps`](@ref) and `issubset`
— is derived from those and comes for free.

!!! note "Rectangles are this implementation's storage, not the contract"
    A subtype holding polygons answers [`rects`](@ref) with the rectangles of its bounding
    decomposition or not at all. Code outside an implementation that takes a region apart into
    rectangles is code that breaks when a region is something else.
"""
abstract type AbstractFootprint end

"""
    Footprint(rects::Vector{AARect})
    Footprint(rects::AARect...)
    Footprint()

A region of one layer, held as a set of axis-aligned rectangles.

**A footprint is normalised when it is built**, into the one decomposition its region admits:
maximal vertical strips, ordered west to east and then south to north. Two footprints
covering the same region therefore hold the same rectangles, compare equal and hash alike,
however they were drawn. An L written as two rectangles and the same L written as three are
the same footprint, and neither remembers how it arrived.

That is what makes the drawing primitive have no consequence: rectangles are how the region
is stored, and the operations are what a region *is*. Normalising costs a pass whose cost
grows with the square of the rectangles **in one footprint** — a handful — and not with how
many footprints a layer holds.

- **Set operations** are `union`, `intersect` and `setdiff`, with `∪` and `∩` as usual.
- **[`pieces`](@ref)** splits a footprint into its connected parts.
- **[`area`](@ref)** measures it and **[`bounds`](@ref)** encloses it.
- **[`overlaps`](@ref)** and `issubset` compare two, each taking a `tolerance`.

An empty footprint is allowed and is what `setdiff` returns when nothing is left. Note that
it is not the same thing as a leaf having no footprint on a layer, which is an absence rather
than an empty region.

# Examples
```jldoctest
julia> Footprint(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1))
Footprint(AARect(0.0, 0.0, 2.0, 1.0))

julia> area(Footprint(AARect(0, 0, 4, 3)))
12.0
```

See also [`AARect`](@ref).
"""
struct Footprint <: AbstractFootprint
    "The region's rectangles, normalised, west to east and then south to north."
    rects::Vector{AARect}

    # Takes the vector on trust, and trusts specifically that it is already normalised. It is
    # reachable only from this file, and every caller here hands it the normaliser's output,
    # so there is no way to hold an unnormalised footprint -- which every operation below,
    # and equality itself, depends on.
    global _footprint(rects::Vector{AARect}) = new(rects)
end

Footprint() = _footprint(AARect[])
Footprint(rects::Vector{AARect}) = _footprint(_normalise(rects))
Footprint(rect::AARect, rest::AARect...) = _footprint(_normalise(AARect[rect, rest...]))

"""
    Footprint(footprint::AbstractFootprint)

Return `footprint` as a [`Footprint`](@ref), whatever implementation it arrived as.

The rectangles come from [`rects`](@ref), the one accessor a region has to answer, and are
normalised again on the way in — a subtype is under no obligation to hand them over in this
implementation's canonical form. A `Footprint` is returned unchanged.

Note that a subtype holding a region that is not a union of axis-aligned rectangles can only
answer `rects` with a decomposition, so what returns here is that decomposition and not the
original region.
"""
function Footprint(footprint::AbstractFootprint)
    return Footprint(AARect[AARect(r) for r in rects(footprint)])
end

Footprint(footprint::Footprint) = footprint
Base.convert(::Type{Footprint}, footprint::AbstractFootprint) = Footprint(footprint)

# Declared on the concrete type, not on `AbstractFootprint`: the supertype is where a second
# precision would join, so it must not answer for one.
Base.eltype(::Type{Footprint}) = Coordinate

"""
    rects(footprint::AbstractFootprint) -> Vector{<:AbstractRect}

Return the rectangles `footprint` is stored as, normalised, west to east and then south to
north.

This is the one accessor a region has to answer, so that an operation defined in terms of
other operations does not have to know how any of them are stored.

!!! warning "The result is the region's own vector, not a copy"
    Writing to it corrupts the region: every operation, and equality itself, relies on the
    rectangles being normalised and disjoint.
"""
rects(footprint::Footprint) = footprint.rects

Base.:(==)(a::Footprint, b::Footprint) = a.rects == b.rects
Base.hash(footprint::Footprint, h::UInt) = hash(footprint.rects, hash(:Footprint, h))
Base.isempty(footprint::Footprint) = isempty(footprint.rects)

function Base.show(io::IO, footprint::Footprint)
    print(io, "Footprint(")
    join(io, footprint.rects, ", ")
    return print(io, ")")
end

"""
    _coordinates(rects::Vector{AARect}) -> (Vector{Coordinate}, Vector{Coordinate})

Return the sorted distinct `x` and then `y` coordinates of every edge of `rects`.

Consecutive pairs of each are the columns and rows of the grid the other helpers here work
on, so there is one fewer of each than there are coordinates.
"""
function _coordinates(rects::Vector{AARect})
    xs = Vector{Coordinate}(undef, 2 * length(rects))
    ys = Vector{Coordinate}(undef, 2 * length(rects))
    for (index, rect) in enumerate(rects)
        xs[2 * index - 1] = rect.west
        xs[2 * index] = rect.east
        ys[2 * index - 1] = rect.south
        ys[2 * index] = rect.north
    end
    return unique!(sort!(xs)), unique!(sort!(ys))
end

"""
    _mark!(occupied::BitMatrix, xs::Vector{Coordinate}, ys::Vector{Coordinate}, rects) -> BitMatrix

Set every cell of `occupied` that `rects` covers, and return it.

Cells are indexed `[row, column]`, row `r` spanning `ys[r]` to `ys[r + 1]` and column `c`
spanning `xs[c]` to `xs[c + 1]`. Every edge of every rectangle must appear in `xs` or `ys`, so
that a rectangle covers whole cells and never part of one.
"""
function _mark!(
    occupied::BitMatrix,
    xs::Vector{Coordinate},
    ys::Vector{Coordinate},
    rects::Vector{AARect},
)
    for rect in rects
        west = searchsortedfirst(xs, rect.west)
        east = searchsortedfirst(xs, rect.east) - 1
        south = searchsortedfirst(ys, rect.south)
        north = searchsortedfirst(ys, rect.north) - 1
        occupied[south:north, west:east] .= true
    end
    return occupied
end

"""
    _runs(occupied::BitMatrix, column::Int) -> Vector{Tuple{Int,Int}}

Return the first and last row of each maximal run of set cells down `column`, south to north.
"""
function _runs(occupied::BitMatrix, column::Int)
    found = Tuple{Int,Int}[]
    rows = size(occupied, 1)
    row = 1
    while row <= rows
        if occupied[row, column]
            start = row
            while row < rows && occupied[row + 1, column]
                row += 1
            end
            push!(found, (start, row))
        end
        row += 1
    end
    return found
end

# Two columns carrying the same runs are two halves of one rectangle, whatever edge the grid
# put between them -- which is how the boundary between two abutting drawn rectangles
# disappears, and why the result depends on the region rather than on how it was written.
"""
    _merge(xs::Vector{Coordinate}, ys::Vector{Coordinate}, occupied::BitMatrix) -> Vector{AARect}

Return the set cells of `occupied` as maximal vertical strips, west to east and then south to
north.
"""
function _merge(xs::Vector{Coordinate}, ys::Vector{Coordinate}, occupied::BitMatrix)
    columns = size(occupied, 2)
    runs = [_runs(occupied, column) for column in 1:columns]
    merged = AARect[]
    column = 1
    while column <= columns
        if isempty(runs[column])
            column += 1
            continue
        end
        stop = column
        while stop < columns && runs[stop + 1] == runs[column]
            stop += 1
        end
        for (south, north) in runs[column]
            push!(merged, AARect(xs[column], ys[south], xs[stop + 1], ys[north + 1]))
        end
        column = stop + 1
    end
    return merged
end

"""
    _normalise(rects::Vector{AARect}) -> Vector{AARect}

Return the region `rects` covers as its one canonical set of rectangles.

Overlaps are absorbed and shared edges dissolved, so the result is disjoint and depends only
on the region covered.
"""
function _normalise(rects::Vector{AARect})
    isempty(rects) && return AARect[]
    xs, ys = _coordinates(rects)
    occupied = falses(length(ys) - 1, length(xs) - 1)
    _mark!(occupied, xs, ys, rects)
    return _merge(xs, ys, occupied)
end

"""
    _combine(predicate, a::Footprint, b::Footprint) -> Footprint

Return the footprint of every point where `predicate` holds of whether `a` and whether `b`
covers it.
"""
function _combine(predicate, a::Footprint, b::Footprint)
    left, right = a.rects, b.rects
    isempty(left) && isempty(right) && return Footprint()
    xs, ys = _coordinates(vcat(left, right))
    shape = (length(ys) - 1, length(xs) - 1)
    ina = _mark!(falses(shape), xs, ys, left)
    inb = _mark!(falses(shape), xs, ys, right)
    return _footprint(_merge(xs, ys, predicate.(ina, inb)))
end

"""
    union(a::Footprint, b::Footprint...) -> Footprint

Return the footprint covering every point that any of them covers.
"""
Base.union(a::Footprint, b::Footprint) = _combine(|, a, b)

"""
    intersect(a::Footprint, b::Footprint...) -> Footprint

Return the footprint covering every point that all of them cover.

Two footprints that merely touch intersect in a region of no area, which normalises away, so
the result is empty rather than a zero-width sliver.
"""
Base.intersect(a::Footprint, b::Footprint) = _combine(&, a, b)

"""
    setdiff(a::Footprint, b::Footprint...) -> Footprint

Return the footprint covering every point of `a` that none of the others covers.

This is the difference operation. Note that it can return an empty footprint, and that it can
return one with more rectangles than `a` had — cutting a hole in a region is what does that.
"""
Base.setdiff(a::Footprint, b::Footprint) = _combine((left, right) -> left & !right, a, b)

function Base.union(a::Footprint, b::Footprint, rest::Footprint...)
    return foldl(union, rest; init=union(a, b))
end
function Base.intersect(a::Footprint, b::Footprint, rest::Footprint...)
    return foldl(intersect, rest; init=intersect(a, b))
end
function Base.setdiff(a::Footprint, b::Footprint, rest::Footprint...)
    return foldl(setdiff, rest; init=setdiff(a, b))
end

"""
    area(footprint::Footprint) -> Coordinate

Return the area `footprint` covers, counting no point twice.

The rectangles a footprint holds are disjoint, so this is their areas added up rather than an
inclusion-exclusion over what was drawn.
"""
area(footprint::Footprint) = sum(area, footprint.rects; init=zero(Coordinate))

"""
    bounds(footprint::Footprint) -> AARect

Return the smallest rectangle containing `footprint`.

Throws `ArgumentError` for an empty footprint, which has no bounding rectangle rather than a
degenerate one.

!!! warning "A bounding box is not an extent"
    It is by construction the smallest region containing what is there, so it drops exactly
    the unpopulated area that a declared extent exists to keep.

# Examples
```jldoctest
julia> bounds(Footprint(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5)))
AARect(0.0, 0.0, 4.0, 5.0)
```
"""
function bounds(footprint::Footprint)
    isempty(footprint) &&
        throw(ArgumentError("an empty footprint has no bounds; nothing encloses no points"))
    rects = footprint.rects
    return AARect(
        minimum(rect -> rect.west, rects),
        minimum(rect -> rect.south, rects),
        maximum(rect -> rect.east, rects),
        maximum(rect -> rect.north, rects),
    )
end

"""
    _root(parent::Vector{Int}, index::Int) -> Int

Return the representative of `index`, flattening the path it walked on the way.
"""
function _root(parent::Vector{Int}, index::Int)
    root = index
    while parent[root] != root
        root = parent[root]
    end
    while parent[index] != root
        parent[index], index = root, parent[index]
    end
    return root
end

# Quadratic in the rectangles of one footprint, which is a handful. Whether two footprints on
# a layer are near each other is a different question with a different answer, and it is not
# this one: pairing every footprint on a layer against every other is the shape that does not
# scale, and it is not solved by making this loop cleverer.
"""
    pieces(footprint::Footprint; tolerance::Real=0) -> Vector{Footprint}

Return the connected parts of `footprint`, each normalised in its own right.

Two rectangles are part of the same piece when they overlap, share an edge, share a corner,
or come within `tolerance` of doing so. A footprint that is already connected gives back one
piece; an empty one gives back none.

This is what decides how many separate bodies a region is, and so it is what makes the
drawing primitive irrelevant: an L drawn as two abutting rectangles is one piece, and four
separated banks are four however few rectangles drew them.

Pieces come back in a stable order — by the first rectangle of each, in the order the
footprint holds them.

Throws `ArgumentError` for a negative `tolerance`.

# Examples
```jldoctest
julia> length(pieces(Footprint(AARect(0, 0, 1, 1), AARect(5, 5, 6, 6))))
2

julia> length(pieces(Footprint(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1))))
1

julia> length(pieces(Footprint(AARect(0, 0, 1, 1), AARect(1.01, 0, 2, 1)); tolerance=0.1))
1
```
"""
function pieces(footprint::Footprint; tolerance::Real=0)
    tolerance >= 0 ||
        throw(ArgumentError("tolerance must not be negative, got $(tolerance)"))
    rects = footprint.rects
    total = length(rects)
    total <= 1 && return isempty(rects) ? Footprint[] : [footprint]
    parent = collect(1:total)
    for left in 1:total, right in (left + 1):total
        if _touching(rects[left], rects[right], tolerance)
            parent[_root(parent, left)] = _root(parent, right)
        end
    end
    order = Int[]
    grouped = Dict{Int,Vector{AARect}}()
    for index in 1:total
        root = _root(parent, index)
        if !haskey(grouped, root)
            push!(order, root)
            grouped[root] = AARect[]
        end
        push!(grouped[root], rects[index])
    end
    return Footprint[Footprint(grouped[root]) for root in order]
end

"""
    translate(footprint::Footprint, east::Real, north::Real) -> Footprint

Return `footprint` moved `east` in `x` and `north` in `y`.
"""
function translate(footprint::Footprint, east::Real, north::Real)
    isempty(footprint) && return footprint
    return Footprint(AARect[translate(rect, east, north) for rect in footprint.rects])
end

"""
    transform(orientation::Orientation, footprint::Footprint) -> Footprint

Return `footprint` placed under `orientation`, about the origin.

The region is the same shape turned or reflected, so its area and its number of pieces are
unchanged. Note that the rectangles it is held as are generally **not** the images of the
ones it held before: a quarter turn takes vertical strips to horizontal ones, and the result
is normalised back into strips.

# Examples
```jldoctest
julia> transform(R180, Footprint(AARect(0, 0, 2, 1)))
Footprint(AARect(-2.0, -1.0, 0.0, 0.0))
```
"""
function transform(orientation::Orientation, footprint::Footprint)
    isempty(footprint) && return footprint
    return Footprint(AARect[transform(orientation, rect) for rect in footprint.rects])
end

"""
    scale(footprint::Footprint, factor::Real; about=CENTRE) -> Footprint
    scale(footprint::Footprint, east::Real, north::Real; about=CENTRE) -> Footprint

Return `footprint` resized by `factor`, or by `east` in `x` and `north` in `y`, holding one
point still.

`about` names the point that does not move. A [`Handle`](@ref) is read on the region's
[`bounds`](@ref) — so `SOUTH_WEST` is the corner of the bounding box, which for a region with
a notch in that corner is a point the region does not contain. A [`Point`](@ref) is used as
given, and may be anywhere in the frame.

The result has the same number of pieces, and its area is the old area times `east * north`.
Unlike [`transform`](@ref), the rectangles it is held as **are** the images of the ones it
held before: a positive scale is monotone on each axis separately, so it moves the strip
boundaries without reordering or merging them.

An empty footprint scales to itself, whatever `about` says — there is nothing to hold still
and nothing to move.

Throws `ArgumentError` unless both factors are strictly positive.

# Examples
```jldoctest
julia> scale(Footprint(AARect(0, 0, 4, 2)), 2; about = SOUTH_WEST)
Footprint(AARect(0.0, 0.0, 8.0, 4.0))

julia> area(scale(Footprint(AARect(0, 0, 4, 2)), 3, 2))
48.0
```

See also [`Handle`](@ref), [`bounds`](@ref) and [`transform`](@ref).
"""
function scale(
    footprint::Footprint, east::Real, north::Real; about::Union{Handle,Point}=CENTRE
)
    _check_scale(east, north)
    isempty(footprint) && return footprint
    fixed = _fixed_point(bounds(footprint), about)
    return Footprint(AARect[_scale(rect, east, north, fixed) for rect in footprint.rects])
end

function scale(footprint::Footprint, factor::Real; about::Union{Handle,Point}=CENTRE)
    return scale(footprint, factor, factor; about=about)
end

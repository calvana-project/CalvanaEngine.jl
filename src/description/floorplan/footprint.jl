# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Footprint(rects::Vector{Rect})
    Footprint(rects::Rect...)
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
julia> Footprint(Rect(0, 0, 1, 1), Rect(1, 0, 2, 1))
Footprint(Rect(0.0, 0.0, 2.0, 1.0))

julia> area(Footprint(Rect(0, 0, 4, 3)))
12.0
```

See also [`Rect`](@ref).
"""
struct Footprint
    "The region's rectangles, normalised, west to east and then south to north."
    rects::Vector{Rect}

    # Takes the vector on trust, and trusts specifically that it is already normalised. It is
    # reachable only from this file, and every caller here hands it the normaliser's output,
    # so there is no way to hold an unnormalised footprint -- which every operation below,
    # and equality itself, depends on.
    global _footprint(rects::Vector{Rect}) = new(rects)
end

Footprint() = _footprint(Rect[])
Footprint(rects::Vector{Rect}) = _footprint(_normalise(rects))
Footprint(rect::Rect, rest::Rect...) = _footprint(_normalise(Rect[rect, rest...]))

Base.:(==)(a::Footprint, b::Footprint) = a.rects == b.rects
Base.hash(footprint::Footprint, h::UInt) = hash(footprint.rects, hash(:Footprint, h))
Base.isempty(footprint::Footprint) = isempty(footprint.rects)

function Base.show(io::IO, footprint::Footprint)
    print(io, "Footprint(")
    join(io, footprint.rects, ", ")
    return print(io, ")")
end

"""
    _coordinates(rects::Vector{Rect}) -> (Vector{Float64}, Vector{Float64})

Return the sorted distinct `x` and then `y` coordinates of every edge of `rects`.

Consecutive pairs of each are the columns and rows of the grid the other helpers here work
on, so there is one fewer of each than there are coordinates.
"""
function _coordinates(rects::Vector{Rect})
    xs = Vector{Float64}(undef, 2 * length(rects))
    ys = Vector{Float64}(undef, 2 * length(rects))
    for (index, rect) in enumerate(rects)
        xs[2 * index - 1] = rect.west
        xs[2 * index] = rect.east
        ys[2 * index - 1] = rect.south
        ys[2 * index] = rect.north
    end
    return unique!(sort!(xs)), unique!(sort!(ys))
end

"""
    _mark!(occupied::BitMatrix, xs::Vector{Float64}, ys::Vector{Float64}, rects) -> BitMatrix

Set every cell of `occupied` that `rects` covers, and return it.

Cells are indexed `[row, column]`, row `r` spanning `ys[r]` to `ys[r + 1]` and column `c`
spanning `xs[c]` to `xs[c + 1]`. Every edge of every rectangle must appear in `xs` or `ys`, so
that a rectangle covers whole cells and never part of one.
"""
function _mark!(
    occupied::BitMatrix, xs::Vector{Float64}, ys::Vector{Float64}, rects::Vector{Rect}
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
    _merge(xs::Vector{Float64}, ys::Vector{Float64}, occupied::BitMatrix) -> Vector{Rect}

Return the set cells of `occupied` as maximal vertical strips, west to east and then south to
north.
"""
function _merge(xs::Vector{Float64}, ys::Vector{Float64}, occupied::BitMatrix)
    columns = size(occupied, 2)
    runs = [_runs(occupied, column) for column in 1:columns]
    merged = Rect[]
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
            push!(merged, Rect(xs[column], ys[south], xs[stop + 1], ys[north + 1]))
        end
        column = stop + 1
    end
    return merged
end

"""
    _normalise(rects::Vector{Rect}) -> Vector{Rect}

Return the region `rects` covers as its one canonical set of rectangles.

Overlaps are absorbed and shared edges dissolved, so the result is disjoint and depends only
on the region covered.
"""
function _normalise(rects::Vector{Rect})
    isempty(rects) && return Rect[]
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
    area(footprint::Footprint) -> Float64

Return the area `footprint` covers, counting no point twice.

The rectangles a footprint holds are disjoint, so this is their areas added up rather than an
inclusion-exclusion over what was drawn.
"""
area(footprint::Footprint) = sum(area, footprint.rects; init=0.0)

"""
    bounds(footprint::Footprint) -> Rect

Return the smallest rectangle containing `footprint`.

Throws `ArgumentError` for an empty footprint, which has no bounding rectangle rather than a
degenerate one.

!!! warning "A bounding box is not an extent"
    It is by construction the smallest region containing what is there, so it drops exactly
    the unpopulated area that a declared extent exists to keep.

# Examples
```jldoctest
julia> bounds(Footprint(Rect(0, 0, 1, 1), Rect(3, 2, 4, 5)))
Rect(0.0, 0.0, 4.0, 5.0)
```
"""
function bounds(footprint::Footprint)
    isempty(footprint) &&
        throw(ArgumentError("an empty footprint has no bounds; nothing encloses no points"))
    rects = footprint.rects
    return Rect(
        minimum(rect -> rect.west, rects),
        minimum(rect -> rect.south, rects),
        maximum(rect -> rect.east, rects),
        maximum(rect -> rect.north, rects),
    )
end

"""
    _isnegligible(footprint::Footprint, tolerance::Real) -> Bool

Return whether every rectangle of `footprint` is thinner than `tolerance` in at least one
axis.

This is what "within the tolerance" means for a region: not that its area is small, but that
it is a sliver — because a long thin overlap of a hundredth of a micron is authoring noise
whatever its area adds up to, and a compact region of the same area is not.
"""
function _isnegligible(footprint::Footprint, tolerance::Real)
    return all(
        rect -> width(rect) <= tolerance || height(rect) <= tolerance, footprint.rects
    )
end

"""
    overlaps(a::Footprint, b::Footprint; tolerance::Real=0) -> Bool

Return whether `a` and `b` share a region that is not a sliver at `tolerance`.

Two footprints that touch along an edge do **not** overlap: they share a region of no area.
Nor do two that overlap by less than `tolerance` in one axis, which is what makes this usable
on coordinates that were measured rather than computed.

!!! note "Tolerance makes an overlap harder to find, and a connection easier"
    Raising it reports fewer overlaps here and more connections in [`pieces`](@ref). Both
    follow from the same reading — that a difference smaller than the tolerance is not a
    difference — and they move in opposite directions because one asks whether two regions
    collide and the other whether they meet.

# Examples
```jldoctest
julia> overlaps(Footprint(Rect(0, 0, 2, 2)), Footprint(Rect(1, 1, 3, 3)))
true

julia> overlaps(Footprint(Rect(0, 0, 2, 2)), Footprint(Rect(2, 0, 4, 2)))
false

julia> overlaps(Footprint(Rect(0, 0, 2, 2)), Footprint(Rect(1.99, 0, 4, 2)); tolerance=0.1)
false
```
"""
function overlaps(a::Footprint, b::Footprint; tolerance::Real=0)
    tolerance >= 0 ||
        throw(ArgumentError("tolerance must not be negative, got $(tolerance)"))
    return !_isnegligible(intersect(a, b), tolerance)
end

"""
    issubset(a::Footprint, b::Footprint; tolerance::Real=0) -> Bool

Return whether `b` contains `a`, allowing `a` to escape it by slivers thinner than
`tolerance`.

`a ⊆ b` is the same call with no tolerance. This is the containment an extent is checked
with: a declared extent has to contain what sits inside it, and coordinates that were
measured will miss by a little.

# Examples
```jldoctest
julia> Footprint(Rect(1, 1, 2, 2)) ⊆ Footprint(Rect(0, 0, 3, 3))
true

julia> issubset(Footprint(Rect(0, 0, 3.01, 3)), Footprint(Rect(0, 0, 3, 3)); tolerance=0.1)
true
```
"""
function Base.issubset(a::Footprint, b::Footprint; tolerance::Real=0)
    tolerance >= 0 ||
        throw(ArgumentError("tolerance must not be negative, got $(tolerance)"))
    return _isnegligible(setdiff(a, b), tolerance)
end

"""
    _touching(a::Rect, b::Rect, tolerance::Real) -> Bool

Return whether `a` and `b` meet or overlap, counting a gap of at most `tolerance` as meeting.

Rectangles that share only a corner count: the region they make is connected there, which is
the question this answers.
"""
function _touching(a::Rect, b::Rect, tolerance::Real)
    return a.west - tolerance <= b.east &&
           b.west - tolerance <= a.east &&
           a.south - tolerance <= b.north &&
           b.south - tolerance <= a.north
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
julia> length(pieces(Footprint(Rect(0, 0, 1, 1), Rect(5, 5, 6, 6))))
2

julia> length(pieces(Footprint(Rect(0, 0, 1, 1), Rect(1, 0, 2, 1))))
1

julia> length(pieces(Footprint(Rect(0, 0, 1, 1), Rect(1.01, 0, 2, 1)); tolerance=0.1))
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
    grouped = Dict{Int,Vector{Rect}}()
    for index in 1:total
        root = _root(parent, index)
        if !haskey(grouped, root)
            push!(order, root)
            grouped[root] = Rect[]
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
    return Footprint(Rect[translate(rect, east, north) for rect in footprint.rects])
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
julia> transform(R180, Footprint(Rect(0, 0, 2, 1)))
Footprint(Rect(-2.0, -1.0, 0.0, 0.0))
```
"""
function transform(orientation::Orientation, footprint::Footprint)
    isempty(footprint) && return footprint
    return Footprint(Rect[transform(orientation, rect) for rect in footprint.rects])
end

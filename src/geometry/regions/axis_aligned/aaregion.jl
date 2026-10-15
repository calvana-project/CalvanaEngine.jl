# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AARegion(rects::Vector{AARect})
    AARegion(rects::AARect...)
    AARegion()

A *Region* made of axis-aligned rectangles: any finite union of them, possibly disconnected
and with holes. Its pieces are `AARect`s only; no other kind of *Shape* can be one.

**A *Region* is normalised when it is built**, into the one decomposition its point set
admits: maximal vertical strips, ordered west to east and then south to north. Two *Regions*
covering the same points therefore hold the same rectangles, compare equal and hash alike,
however they were drawn. An L written as two rectangles and the same L written as three are
the same *Region*, and neither remembers how it arrived. Edges shared by two rectangles, and
parts of no area, disappear.

- **Set operations** are `union`, `intersect` and `setdiff`, with `∪` and `∩`. Each takes
  rectangles or *Regions* and returns an `AARegion`.
- **[`area`](@ref)** measures it and **[`boundingbox`](@ref)** encloses it; its rectangles
  are its [`shapes`](@ref).

An empty *Region* is allowed, and is what `setdiff` returns when nothing is left. Note that
it is not the same thing as a *Leaf* having no *Footprint* on a *Layer*, which is an absence
rather than an empty *Region*.

# Examples
```jldoctest
julia> AARegion(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1))
AARegion(AARect(0.0, 0.0, 2.0, 1.0))

julia> area(AARect(0, 0, 2, 2) ∪ AARect(1, 1, 3, 3))
7.0
```
"""
struct AARegion <: AbstractRegion
    "The *Region*'s rectangles, normalised: maximal vertical strips, west to east, then south to north."
    rects::Vector{AARect}

    # Hides construction behind a trusted internal name, which takes the vector as already
    # normalised. Every caller in this file hands it the normaliser's output, so no region can
    # hold an unnormalised vector, which every operation and equality itself rely on.
    global _aaregion(rects::Vector{AARect}) = new(rects)
end

AARegion() = _aaregion(AARect[])
AARegion(rects::Vector{AARect}) = _aaregion(_normalise(rects))
AARegion(rect::AARect, rest::AARect...) = _aaregion(_normalise(AARect[rect, rest...]))
AARegion(region::AARegion) = region

shapes(region::AARegion) = region.rects

Base.:(==)(a::AARegion, b::AARegion) = a.rects == b.rects
Base.hash(region::AARegion, h::UInt) = hash(region.rects, hash(:AARegion, h))

function Base.show(io::IO, region::AARegion)
    print(io, "AARegion(")
    join(io, region.rects, ", ")
    return print(io, ")")
end

"""
    _coordinates(rects::Vector{AARect}) -> (Vector{Coordinate}, Vector{Coordinate})

Return the sorted distinct `x` and then `y` *Coordinates* of every edge of `rects`.

Consecutive pairs of each are the columns and rows of the grid the other helpers here work
on, so there is one fewer of each than there are *Coordinates*.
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
spanning `xs[c]` to `xs[c + 1]`. Every edge of every rectangle must appear in `xs` or `ys`,
so that a rectangle covers whole cells and never part of one.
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

Return the first and last row of each maximal run of set cells down `column`, south to
north.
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
# put between them. That is how the boundary between two abutting drawn rectangles
# disappears, and why the result depends on the region rather than on how it was written.
"""
    _merge(xs::Vector{Coordinate}, ys::Vector{Coordinate}, occupied::BitMatrix) -> Vector{AARect}

Return the set cells of `occupied` as maximal vertical strips, west to east and then south
to north.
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

Return the *Region* `rects` covers as its one canonical set of rectangles.

Overlaps are absorbed and shared edges dissolved, so the result is disjoint and depends only
on the *Region* covered.
"""
function _normalise(rects::Vector{AARect})
    isempty(rects) && return AARect[]
    xs, ys = _coordinates(rects)
    occupied = falses(length(ys) - 1, length(xs) - 1)
    _mark!(occupied, xs, ys, rects)
    return _merge(xs, ys, occupied)
end

"""
    _AxisAligned

The *Shapes* and *Regions* the strip form can combine: an [`AARect`](@ref) or an
[`AARegion`](@ref).
"""
const _AxisAligned = Union{AARect,AARegion}

"""
    _combine(predicate, a::_AxisAligned, b::_AxisAligned) -> AARegion

Return the *Region* of every point where `predicate` holds of whether `a` and whether `b`
covers it.
"""
function _combine(predicate, a::_AxisAligned, b::_AxisAligned)
    left, right = collect(AARect, shapes(a)), collect(AARect, shapes(b))
    isempty(left) && isempty(right) && return AARegion()
    xs, ys = _coordinates(vcat(left, right))
    shape = (length(ys) - 1, length(xs) - 1)
    ina = _mark!(falses(shape), xs, ys, left)
    inb = _mark!(falses(shape), xs, ys, right)
    return _aaregion(_merge(xs, ys, predicate.(ina, inb)))
end

"""
    union(a, b, rest...) -> AARegion

Return the *Region* covering every point that any of the rectangles or *Regions* covers.
"""
Base.union(a::_AxisAligned, b::_AxisAligned) = _combine(|, a, b)

"""
    intersect(a, b, rest...) -> AARegion

Return the *Region* covering every point that all of the rectangles or *Regions* cover.

Two that merely touch intersect in no area, which normalises away, so the result is empty
rather than a zero-width sliver.
"""
Base.intersect(a::_AxisAligned, b::_AxisAligned) = _combine(&, a, b)

"""
    setdiff(a, b, rest...) -> AARegion

Return the *Region* covering every point of `a` that none of the others covers.

Note that it can return an empty *Region*, and one held as more rectangles than `a`: cutting
a hole is what does that.
"""
function Base.setdiff(a::_AxisAligned, b::_AxisAligned)
    return _combine((left, right) -> left & !right, a, b)
end

function Base.union(a::_AxisAligned, b::_AxisAligned, rest::_AxisAligned...)
    return foldl(union, rest; init=union(a, b))
end
function Base.intersect(a::_AxisAligned, b::_AxisAligned, rest::_AxisAligned...)
    return foldl(intersect, rest; init=intersect(a, b))
end
function Base.setdiff(a::_AxisAligned, b::_AxisAligned, rest::_AxisAligned...)
    return foldl(setdiff, rest; init=setdiff(a, b))
end

"""
    issubset(a, b; tolerance::Real) -> Bool

Return whether `a` lies inside `b`: whether every point of `a` is within `tolerance` of `b`
in both directions. A sliver that rounding leaves along an edge still counts as inside.
Each of `a` and `b` is a rectangle or a *Region*.

`tolerance` is required: there is no exact form.

# Examples
```jldoctest
julia> box = AARegion(AARect(0, 0, 10, 10));

julia> issubset(AARect(6, 1, 10 + 1e-12, 7), box; tolerance=1e-9)
true

julia> issubset(AARect(8, 1, 12, 7), box; tolerance=1e-9)
false
```
"""
function Base.issubset(a::_AxisAligned, b::_AxisAligned; tolerance::Real)
    # `b` grown by the tolerance on every side holds exactly the points within the tolerance
    # of `b`, so nothing of `a` may lie outside it.
    grown = AARect[
        AARect(
            rect.west - tolerance,
            rect.south - tolerance,
            rect.east + tolerance,
            rect.north + tolerance,
        ) for rect in shapes(b)
    ]
    return isempty(setdiff(a, AARegion(grown...)))
end

function grid(region::_AxisAligned, columns::Integer, rows::Integer)
    (columns >= 1 && rows >= 1) || throw(
        ArgumentError(
            "a grid needs at least one column and one row, got $(columns) × $(rows)"
        ),
    )
    isempty(region) && return AARegion[]
    box = boundingbox(region)
    xs = range(box.west, box.east; length=Int(columns) + 1)
    ys = range(box.south, box.north; length=Int(rows) + 1)
    cells = AARegion[]
    for row in 1:rows, column in 1:columns
        cell = intersect(region, AARect(xs[column], ys[row], xs[column + 1], ys[row + 1]))
        isempty(cell) || push!(cells, cell)
    end
    return cells
end

# Each operation maps the rectangles and normalises the result again. Moving or turning a
# region cannot merge or split it in exact arithmetic, but rounding can make two coordinates
# that differed equal, and normalising is what keeps the form canonical then too.
function translate(region::AARegion, offset::Point)
    isempty(region) && return region
    return AARegion(AARect[translate(rect, offset) for rect in region.rects])
end

function transform(
    region::AARegion, orientation::Orientation; about::Union{Handle,Point}=Point(0, 0)
)
    isempty(region) && return region
    fixed = _fixed_point(region, about)
    return AARegion(
        AARect[transform(rect, orientation; about=fixed) for rect in region.rects]
    )
end

function scale(
    region::AARegion, factors::Tuple{Real,Real}; about::Union{Handle,Point}=CENTRE
)
    _check_factors(factors)
    isempty(region) && return region
    fixed = _fixed_point(region, about)
    return AARegion(AARect[_scale(rect, factors, fixed) for rect in region.rects])
end

"""
    _tagged_rects(regions::AbstractVector{AARegion}) -> (; rects, owners)

Return every rectangle of `regions`, with beside each the position of the region it belongs
to.
"""
function _tagged_rects(regions::AbstractVector{AARegion})
    rects = AARect[]
    owners = Int[]
    for (owner, region) in pairs(regions), rect in shapes(region)
        push!(rects, rect)
        push!(owners, owner)
    end
    return (; rects, owners)
end

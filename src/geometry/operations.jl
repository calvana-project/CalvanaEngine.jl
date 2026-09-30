# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Each operation is declared once here with its one docstring, and each type's file adds its
# methods without a docstring of their own. The contract is read here; how a rectangle or a
# region carries it out is read in `aarect.jl` or `region.jl`.

"""
    shapes(region) -> collection of shapes

Return the *Shapes* `region` is held as: *Shapes* whose union is `region` and whose
interiors are pairwise disjoint. A *Shape* is its own only *Shape*, so
`shapes(rect) == (rect,)`.

An [`AARegion`](@ref) returns its rectangles in its one canonical order, west to east and
then south to north, so two equal *Regions* return equal collections.

!!! warning "The result may be the region's own storage"
    Writing to it corrupts the *Region*, which every operation and equality itself rely on.
"""
function shapes end

"""
    boundingbox(region) -> AARect

Return the smallest axis-aligned rectangle containing `region`.

Throws `ArgumentError` for an empty *Region*, which has no *Bounding box* rather than a
degenerate one.

!!! warning "A bounding box is not an extent"
    It is the smallest rectangle around what is there, so it drops exactly the unpopulated
    area that a declared *Extent* exists to keep.

# Examples
```jldoctest
julia> boundingbox(AARegion(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5)))
AARect(0.0, 0.0, 4.0, 5.0)
```
"""
function boundingbox end

"""
    area(region) -> Coordinate

Return the area `region` covers, counting no point twice.

The result is in the square of whatever unit the *Coordinates* were written in; nothing here
carries a unit.
"""
function area end

"""
    handle_point(region, handle::Handle) -> Point

Return the point that `handle` names on the [`boundingbox`](@ref) of `region`.

A corner is a corner of the box exactly; an edge midpoint and the centre are halfway along.
Note that for a *Region* with a notch at a corner, that corner's *Handle* is a point the
*Region* does not contain.

# Examples
```jldoctest
julia> handle_point(AARect(0, 0, 4, 2), NORTH_EAST)
Point(4.0, 2.0)

julia> handle_point(AARect(0, 0, 4, 2), CENTRE)
Point(2.0, 1.0)
```
"""
function handle_point end

"""
    translate(x, offset::Point)
    translate(x, offset::Tuple{Real,Real})

Return `x`, a point, *Shape* or *Region*, moved by `offset`: every point of it moves by the
same amount, `offset.x` east and `offset.y` north.

`offset` is a displacement, a [`Point`](@ref) or the pair `(x, y)`. The result has the type
of `x`, except that a *Region* may come back held as different rectangles.

# Examples
```jldoctest
julia> translate(AARect(0, 0, 2, 1), (3, -1))
AARect(3.0, -1.0, 5.0, 0.0)
```
"""
function translate end

"""
    transform(x, orientation::Orientation; about=Point(0, 0))

Return `x` placed under `orientation`, turned or reflected about the point `about`.

`x` is a point, a *Shape*, a *Region* or a [`Handle`](@ref). `about` is a [`Point`](@ref),
or, for a *Shape* or a *Region*, a `Handle` read on its [`boundingbox`](@ref);
`transform(rect, R90; about=CENTRE)` turns a rectangle in place. For a *Handle* the result
is the *Handle* a named point becomes when what carries it is placed under `orientation`,
and `about` does not apply.

The default is the origin, where [`scale`](@ref) defaults to the centre, because *Frames*
compose through this function: a child's *Frame* is its parent's turned about the parent's
origin, so every turn in a chain of *Frames* is about the same point.

An axis-aligned *Shape* stays axis-aligned under all eight *Orientations*. Note that its
edges swap roles: what was the northern edge of a rectangle turned by [`R90`](@ref) is its
western edge.

# Examples
```jldoctest
julia> transform(AARect(0, 0, 4, 2), R90)
AARect(-2.0, 0.0, 0.0, 4.0)

julia> transform(AARect(0, 0, 4, 2), R90; about=CENTRE)
AARect(1.0, -1.0, 3.0, 3.0)

julia> transform(NORTH_EAST, R90)
NORTH_WEST
```
"""
function transform end

"""
    scale(x, factor::Real; about=CENTRE)
    scale(x, factors::Tuple{Real,Real}; about=CENTRE)

Return the *Shape* or *Region* `x` resized by `factor` in both axes, or by `factors[1]` in
`x` and `factors[2]` in `y`, holding the point `about` still.

`about` is a [`Handle`](@ref) read on the [`boundingbox`](@ref) of `x`, or a [`Point`](@ref)
anywhere in the *Frame*. About `SOUTH_WEST` a *Shape* grows north and east from that corner;
about `CENTRE`, the default, it grows in every direction at once.

A negative factor also mirrors `x` across the line through `about`, so
`scale(rect, (-1, 1); about=p)` is `rect` reflected across the vertical line through `p`.

Throws `ArgumentError` for a factor of zero, which would collapse `x` to nothing.

# Examples
```jldoctest
julia> scale(AARect(0, 0, 4, 2), 2; about=SOUTH_WEST)
AARect(0.0, 0.0, 8.0, 4.0)

julia> scale(AARect(0, 0, 4, 2), (2, 1))
AARect(-2.0, 0.0, 6.0, 2.0)

julia> scale(AARect(0, 0, 4, 2), (-1, 1); about=Point(5, 0))
AARect(6.0, 0.0, 10.0, 2.0)
```
"""
function scale end

"""
    grid(region, columns::Integer, rows::Integer) -> Vector{AARegion}

Return the cells of `region` on a grid of `columns` × `rows` equal cells laid over its
[`boundingbox`](@ref): each cell of the grid intersected with `region`, and those left empty
dropped.

The cells come row by row from the south-west: west to east along the southern row, then the
next row north. A cell may be more than one rectangle, or two separate pieces, where
`region` is not a rectangle. An empty `region` has no cells.

Throws `ArgumentError` for fewer than one column or row.

# Examples
```jldoctest
julia> grid(AARect(0, 0, 4, 2), 2, 1)
2-element Vector{AARegion}:
 AARegion(AARect(0.0, 0.0, 2.0, 2.0))
 AARegion(AARect(2.0, 0.0, 4.0, 2.0))

julia> length(grid(AARegion(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2)), 2, 2))
3
```
"""
function grid end

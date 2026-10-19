# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Geometry

*Shapes* and *Regions* in the plane, the words for placing one against another, and where
*Regions* meet.

A *Region* is any set of points in a *Layer*'s plane, and an [`AbstractRegion`](@ref). A
*Shape* is one connected drawing primitive, an [`AbstractShape`](@ref); every *Shape* is a
*Region*, so every operation on *Regions* accepts a *Shape*. [`AARect`](@ref), an
axis-aligned rectangle, is a *Shape*. [`AARegion`](@ref) is a *Region* made of any number of
them.

An `AARegion` is made of `AARect`s only. Its normal form, its set operations and the search
for where *Regions* meet all rely on every edge being horizontal or vertical, so a *Shape* of
another kind cannot be one of its pieces: it would need a composite *Region* type, and
algorithms, of its own.

| File | Holds |
|---|---|
| `operations.jl` | the verbs every point, *Shape* and *Region* answers, each declared once: [`shapes`](@ref), [`boundingbox`](@ref), [`area`](@ref), [`handle_point`](@ref), [`translate`](@ref), [`transform`](@ref), [`scale`](@ref), [`grid`](@ref) |
| `space/precision.jl` | [`Coordinate`](@ref), the number type every *Coordinate* is held in |
| `space/orientation.jl` | [`Orientation`](@ref), the eight positions an axis-aligned *Shape* can be placed in |
| `space/point.jl` | [`Point`](@ref), one point, which is also a displacement |
| `space/handle.jl` | [`Handle`](@ref), the nine named points of a *Bounding box*, by which one thing is placed against another |
| `regions/region.jl` | [`AbstractRegion`](@ref) and [`AbstractShape`](@ref), what every *Region* answers through its *Shapes*, and [`handle_origin`](@ref), which places one against another |
| `regions/axis_aligned/aarect.jl` | [`AARect`](@ref), and [`Axis`](@ref), the two axes a rectangle is read along |
| `regions/axis_aligned/aaregion.jl` | [`AARegion`](@ref), with `union`, `intersect` and `setdiff` |
| `topology/facing.jl` | [`find_adjacency`](@ref), where *Regions* of one plane face each other: a length, along their sides |
| `topology/overlap.jl` | [`find_overlap`](@ref), where *Regions* of two planes overlap: an area |

*Shapes* and *Regions* are immutable values: an operation returns a new one.

Nothing here names a tree *Node*, a *Site* or a *Layer*. Nothing is exported: qualify a name
as `CalvanaEngine.Geometry.R90`, or import it by name.
"""
module Geometry

# --- types ------------------------------------------------------------------------------
public AbstractRegion, AbstractShape, AARect, AARegion, Point, Coordinate

# --- orientations -----------------------------------------------------------------------
public Orientation, ORIENTATIONS, R0, R90, R180, R270, MX, MY, MXR90, MYR90, isreflection

# --- handles ----------------------------------------------------------------------------
public Handle, HANDLES, SOUTH_WEST, SOUTH, SOUTH_EAST, WEST, CENTRE, EAST, NORTH_WEST, NORTH
public NORTH_EAST, opposite, handle_point, handle_origin

# --- operations -------------------------------------------------------------------------
public shapes, boundingbox, area, width, height, distance, translate, transform, scale, grid

# --- topology ---------------------------------------------------------------------------
public find_adjacency, find_overlap, EdgeType, Coincident, Sub, Super, Partial, Distant
public Axis, X_AXIS, Y_AXIS

# The verbs first, declared once; then the plane and its words for position; then the Region
# types and what every Region answers, the axis-aligned Regions, and the relations between
# Regions.
include("operations.jl")
include("space/precision.jl")
include("space/orientation.jl")
include("space/point.jl")
include("space/handle.jl")
include("regions/region.jl")
include("regions/axis_aligned/aarect.jl")
include("regions/axis_aligned/aaregion.jl")
include("topology/facing.jl")
include("topology/overlap.jl")

end # module Geometry

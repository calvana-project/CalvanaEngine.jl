# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Geometry

*Shapes* and *Regions* in the plane, and the words for placing one against another.

A *Region* is any set of points in a *Layer*'s plane. A *Shape* is one connected drawing
primitive, and every *Shape* is a *Region*, so every operation on *Regions* accepts a
*Shape*. The *Shape* is [`AARect`](@ref), and the composite *Region* is [`AARegion`](@ref),
a *Region* held as axis-aligned rectangles.

| Holds | |
|---|---|
| [`Coordinate`](@ref) | the number type every *Coordinate* is held in |
| [`Orientation`](@ref) | the eight positions an axis-aligned *Shape* can be placed in |
| [`Handle`](@ref) | the nine named points of a *Bounding box*, by which one thing is placed against another |
| [`Point`](@ref) | one point, which is also a displacement |
| [`AARect`](@ref) | one axis-aligned rectangle |
| [`AARegion`](@ref) | a *Region* made of axis-aligned rectangles, with union, intersection and difference |

The operations every *Region* answers are [`shapes`](@ref), [`boundingbox`](@ref),
[`area`](@ref), [`handle_point`](@ref), [`translate`](@ref), [`transform`](@ref),
[`scale`](@ref) and [`grid`](@ref). *Shapes* and *Regions* are immutable values: an operation returns a new
one.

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
include("topology/adjacency.jl")

end # module Geometry

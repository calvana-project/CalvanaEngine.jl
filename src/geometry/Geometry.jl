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

include("operations.jl")
include("precision.jl")
include("orientation.jl")
include("point.jl")
include("handle.jl")
include("aarect.jl")
include("region.jl")
include("adjacency.jl")

end # module Geometry

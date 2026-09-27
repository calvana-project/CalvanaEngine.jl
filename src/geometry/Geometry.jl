# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Geometry

Shapes and regions in the plane, and the words for placing one against another.

A *Region* is any set of points in a layer's plane. A *Shape* is one connected drawing
primitive, and every shape is a region, so every operation on regions accepts a shape. The
one shape so far is [`AARect`](@ref), and the one composite region is [`AARegion`](@ref), a
region held as axis-aligned rectangles.

| Holds | |
|---|---|
| [`Coordinate`](@ref) | the number type every coordinate is held in |
| [`Orientation`](@ref) | the eight positions an axis-aligned shape can be placed in |
| [`Handle`](@ref) | the nine named points of a bounding box, by which one thing is placed against another |
| [`Point`](@ref) | one point, which is also a displacement |
| [`AARect`](@ref) | one axis-aligned rectangle |
| [`AARegion`](@ref) | a region made of axis-aligned rectangles, with union, intersection and difference |

The operations every region answers are [`shapes`](@ref), [`boundingbox`](@ref),
[`area`](@ref), [`handle_point`](@ref), [`translate`](@ref), [`transform`](@ref) and
[`scale`](@ref). Shapes and regions are immutable values: an operation returns a new one.

Nothing here names a tree node, a site or a layer. Nothing is exported: qualify a name as
`CalvanaEngine.Geometry.R90`, or import it by name.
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
public shapes, boundingbox, area, width, height, distance, translate, transform, scale

"""
    AbstractRegion

Any set of points in a layer's plane: the supertype of shapes and of the composite regions
made of them.

A region answers [`shapes`](@ref), and through it [`boundingbox`](@ref), [`area`](@ref),
[`handle_point`](@ref) and `isempty`; each concrete region also answers [`translate`](@ref),
[`transform`](@ref) and [`scale`](@ref).
"""
abstract type AbstractRegion end

"""
    AbstractShape <: AbstractRegion

One connected drawing primitive, such as [`AARect`](@ref).

A shape is a region of one shape, so everything that takes a region takes a shape: its
[`shapes`](@ref) are itself alone. Set operations over shapes return a composite region,
since a union or a difference of two shapes is in general no single shape.
"""
abstract type AbstractShape <: AbstractRegion end

include("operations.jl")
include("precision.jl")
include("orientation.jl")
include("point.jl")
include("handle.jl")
include("aarect.jl")
include("region.jl")

end # module Geometry

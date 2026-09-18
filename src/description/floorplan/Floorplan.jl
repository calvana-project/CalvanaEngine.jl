# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Floorplan

Where the leaves of a logical tree sit on the layers of a stack, and the words that say so.

| Holds | |
|---|---|
| [`Coordinate`](@ref) | the precision every floorplan number is held at |
| [`Orientation`](@ref) | the eight positions an axis-aligned shape can be placed in |
| [`Handle`](@ref) | the nine named points one thing is positioned against another by |
| [`Point`](@ref) | one point, and [`Segment`](@ref) the straight run between two |
| [`AARect`](@ref) | one axis-aligned rectangle, the primitive a region is stored as |
| [`Footprint`](@ref) | a region of one layer, and the operations over it |
| `tolerance.jl` | what "close enough" means, gathered in one place |

A floorplan is authored and read against a tree but does not contain one: it names nodes by
path, and a path is syntax until something resolves it.

Nothing here is exported — qualify a name as `CalvanaEngine.Floorplan.R90`, or import it by
name.
"""
module Floorplan

using ..Layout: NodePath
using ..Vocabulary: Subdivision

include("precision.jl")
include("orientation.jl")
include("point.jl")
include("handle.jl")
include("aarect.jl")
include("footprint.jl")
include("placement.jl")
include("site.jl")
include("build.jl")
include("tolerance.jl")

public AARect,
    AbstractFootprint,
    AbstractPoint,
    AbstractRect,
    CENTRE,
    Coordinate,
    EAST,
    Footprint,
    HANDLES,
    Handle,
    Layer,
    MX,
    MXR90,
    MY,
    MYR90,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Orientation,
    Point,
    R0,
    R180,
    R270,
    R90,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    Segment,
    Site,
    WEST,
    area,
    bind!,
    bounds,
    distance,
    extent,
    footprint,
    geometry,
    handle_origin,
    handle_point,
    height,
    isbound,
    isreflection,
    opposite,
    orient!,
    overlaps,
    pieces,
    rects,
    scale,
    scale!,
    template,
    transform,
    translate,
    translate!,
    width

end # module Floorplan

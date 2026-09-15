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
| [`Rect`](@ref) | one axis-aligned rectangle, the primitive a region is stored as |
| [`Footprint`](@ref) | a region of one layer, and the operations over it |
| `tolerance.jl` | what "close enough" means, gathered in one place |

A floorplan is authored and read against a tree but does not contain one: it names nodes by
path, and a path is syntax until something resolves it.

Nothing here is exported — qualify a name as `CalvanaEngine.Floorplan.R90`, or import it by
name.
"""
module Floorplan

include("precision.jl")
include("orientation.jl")
include("handle.jl")
include("rect.jl")
include("footprint.jl")
include("tolerance.jl")

public AbstractFootprint,
    AbstractRect,
    CENTRE,
    Coordinate,
    EAST,
    Footprint,
    HANDLES,
    Handle,
    MX,
    MXR90,
    MY,
    MYR90,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Orientation,
    R0,
    R90,
    R180,
    R270,
    Rect,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    area,
    bounds,
    handle_point,
    height,
    isreflection,
    opposite,
    overlaps,
    pieces,
    rects,
    transform,
    translate,
    width

end # module Floorplan

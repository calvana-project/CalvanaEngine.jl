# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Geometry

Shapes in the plane, and the words for placing one against another.

| Holds | |
|---|---|
| [`Coordinate`](@ref) | the precision every coordinate is held at |
| [`Orientation`](@ref) | the eight positions an axis-aligned shape can be placed in |
| [`Handle`](@ref) | the nine named points one thing is positioned against another by |
| [`Point`](@ref) | one point, and [`Segment`](@ref) the straight run between two |
| [`AARect`](@ref) | one axis-aligned rectangle, the primitive a region is stored as |
| [`Footprint`](@ref) | a region of one layer, and the operations over it |
| `tolerance.jl` | what "close enough" means, gathered in one place |

Nothing here names a tree node, a site or a layer.

Nothing here is exported. Qualify a name as `CalvanaEngine.Geometry.R90`, or import it by name.
"""
module Geometry

include("precision.jl")
include("orientation.jl")
include("point.jl")
include("segment.jl")
include("handle.jl")
include("aarect.jl")
include("footprint.jl")
include("placement.jl")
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
    WEST,
    area,
    bounds,
    distance,
    handle_origin,
    handle_point,
    height,
    isreflection,
    opposite,
    overlaps,
    pieces,
    rects,
    scale,
    transform,
    translate,
    width

end # module Geometry

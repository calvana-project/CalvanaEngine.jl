# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Floorplan

Where the leaves of a logical tree sit on the layers of a stack, and the words that say so.

| Holds | |
|---|---|
| [`Site`](@ref) | one entry of a floorplan: a frame, a region, and the sites it holds |
| [`Layer`](@ref) | the root of what a floorplan puts on one layer of the stack |

The shapes a site is drawn with are [`Geometry`](@ref)'s.

A floorplan is authored and read against a tree but does not contain one: it names nodes by
path, and a path is syntax until something resolves it.

Nothing here is exported — qualify a name as `CalvanaEngine.Floorplan.Site`, or import it by
name.
"""
module Floorplan

using ...Geometry:
    AARect,
    AbstractFootprint,
    CENTRE,
    Coordinate,
    Footprint,
    Handle,
    Orientation,
    Point,
    R0,
    SOUTH_WEST,
    WEST,
    area,
    bounds,
    handle_origin,
    scale,
    transform,
    translate,
    _canonical,
    _check_scale,
    _fixed_point
using ..Paths: NodePath
using ..Vocabulary: Subdivision

include("site.jl")
include("build.jl")

public Layer,
    Site, bind!, extent, footprint, geometry, isbound, orient!, scale!, template, translate!

end # module Floorplan

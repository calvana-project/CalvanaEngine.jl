# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Floorplan

Where the parts of a chip sit on the layers of its stack, written against the logical tree.

A [`ChipFloorplan`](@ref) holds one root [`Site`](@ref) per layer, by the layer's name. The
sites below a root are the floorplan's entries: each may name a node of the logical tree by
path, and says where it sits and what region it occupies or claims. Sites nest, and a site
inside another is drawn in its parent's frame.

| File | Holds |
|---|---|
| `site.jl` | [`Site`](@ref), and what can be read off one: [`extent`](@ref), [`footprint`](@ref), [`haspath`](@ref) |
| `placement.jl` | where a site placed by handle goes, and the box its handles are read on |
| `edit.jl` | the verbs that build and change a floorplan: `push!`, [`bind!`](@ref), [`translate!`](@ref), [`orient!`](@ref), [`transform!`](@ref), [`scale!`](@ref) |
| `chip_floorplan.jl` | [`ChipFloorplan`](@ref), and [`validate_floorplan`](@ref), which checks that its sites can be read back and compiled |

The shapes a site is drawn with are [`Geometry`](@ref CalvanaEngine.Geometry)'s. A floorplan
does not contain a tree: it names nodes by path, and a path is only syntax until something
resolves it against a tree.

Nothing here is exported: qualify a name as `CalvanaEngine.Floorplan.Site`, or import it by
name.
"""
module Floorplan

using ...Geometry:
    AARect,
    AARegion,
    CENTRE,
    Coordinate,
    Handle,
    Orientation,
    Point,
    R0,
    boundingbox,
    handle_origin,
    handle_point,
    scale,
    transform,
    translate
using ..Paths: NodePath
using ..Vocabulary: Subdivision

include("site.jl")
include("placement.jl")
include("edit.jl")
include("chip_floorplan.jl")

# --- types ------------------------------------------------------------------------------
public ChipFloorplan, Site, validate_floorplan

# --- reading a site ---------------------------------------------------------------------
public extent, footprint, geometry, haspath, template

# --- editing ----------------------------------------------------------------------------
public bind!, orient!, scale!, transform!, translate!

end # module Floorplan

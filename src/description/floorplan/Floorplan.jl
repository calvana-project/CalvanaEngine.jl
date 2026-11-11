# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Floorplan

Where the parts of a chip sit on the *Layers* of its *Stack*, written against the logical
tree.

A [`ChipFloorplan`](@ref) holds one root [`Site`](@ref) per *Layer*, by the *Layer*'s name.
The *Sites* below a root are the *Floorplan*'s entries: each may name a *Node* of the
logical tree by *Path*, and says where it sits and what *Region* it occupies or claims.
*Sites* nest, and a *Site* inside another is drawn in its parent's *Frame*.

| File | Holds |
|---|---|
| `subdivision.jl` | [`Subdivision`](@ref), the schemes the engine can cut a *Footprint* or an *Outline* by, and [`cut`](@ref), which applies one |
| `site.jl` | [`Site`](@ref), and what can be read off one: [`extent`](@ref), [`footprint`](@ref), [`haspath`](@ref) |
| `placement.jl` | where a *Site* placed by *Handle* goes, and the box its *Handles* are read on |
| `edit.jl` | the verbs that build and change a *Floorplan*: `push!`, [`bind!`](@ref), [`translate!`](@ref), [`orient!`](@ref), [`transform!`](@ref), [`scale!`](@ref) |
| `chip_floorplan.jl` | [`ChipFloorplan`](@ref), and [`validate_floorplan`](@ref), which checks that its *Sites* can be read back and compiled |
| `flat_floorplan.jl` | where each *Site* that names a *Node* lands in the global *Frame*: [`FlatFloorplan`](@ref), [`FlatSite`](@ref), [`claims`](@ref), and [`tolerance`](@ref), the *Tolerance* its comparisons use |

The *Shapes* a *Site* is drawn with are [`Geometry`](@ref CalvanaEngine.Geometry)'s. A
*Floorplan* does not contain a tree: it names *Nodes* by *Path*, and a *Path* is only syntax
until something resolves it against a tree.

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
    grid,
    handle_origin,
    handle_point,
    height,
    scale,
    transform,
    translate,
    width
using ..Paths: NodePath
using ...Utilities: _as_written

include("subdivision.jl")
include("site.jl")
include("placement.jl")
include("edit.jl")
include("chip_floorplan.jl")
include("flat_floorplan.jl")

# --- types ------------------------------------------------------------------------------
public ChipFloorplan, FlatFloorplan, FlatSite, Site, Subdivision, claims, validate_floorplan
public tolerance

# --- subdivisions -----------------------------------------------------------------------
public cut

# --- reading a site ---------------------------------------------------------------------
public extent, footprint, geometry, haspath, template

# --- editing ----------------------------------------------------------------------------
public bind!, orient!, scale!, transform!, translate!

end # module Floorplan

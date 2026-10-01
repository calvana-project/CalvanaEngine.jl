# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Compile

Turns a chip's two documents, a
[`ChipDescription`](@ref CalvanaEngine.Description.ChipDescription) and a
[`ChipFloorplan`](@ref CalvanaEngine.Description.Floorplan.ChipFloorplan), into what a
simulation runs on.

| File | Holds |
|---|---|
| `link.jl` | [`validate_chip`](@ref), which checks the two documents against each other: every name the *Floorplan* uses is looked up in the *Chip document* |
| `split.jl` | the *Footprints*, and the *Outlines* of *Layers* without *Footprints*, cut into the shapes of their *Tiles* |
| `tile_indices.jl` | [`TileIndices`](@ref), every *Tile* by number with its names as codes, and the numbering that builds it |

Nothing here is exported: qualify a name as `CalvanaEngine.Compile.validate_chip`, or import
it by name.
"""
module Compile

using ..Description: ChipDescription
using ..Geometry: AARegion
using ..Description.Floorplan: ChipFloorplan, FlatFloorplan, FlatSite, Subdivision, cut
using ..Description.Paths: NodePath
using ..Description.Stack: ChipStack, elevation, validate_stack
using ..Description.Tree:
    ChipTree,
    Node,
    descendants,
    domain_of,
    isleaf,
    resolved_attribute,
    tryresolve_node,
    validate_tree
using ..Description.Vocabulary:
    AbstractTypedSymbol, Class, ClockDomain, PowerModel, VoltageDomain, declared_symbols

include("link.jl")
include("split.jl")
include("tile_indices.jl")

public validate_chip

end # module Compile

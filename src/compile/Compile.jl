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
| `compiled_chip.jl` | [`CompiledChip`](@ref), the chip in numbers only, and the functions that read it |
| `compile.jl` | [`compile`](@ref), which runs the stages above and returns the chip and its catalog |

Nothing here is exported: qualify a name as `CalvanaEngine.Compile.compile`, or import it by
name.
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
using ..Catalog: CompiledCatalog, TileCodes

include("link.jl")
include("split.jl")
include("tile_indices.jl")
include("compiled_chip.jl")
include("compile.jl")

# --- compiling --------------------------------------------------------------------------
public compile, validate_chip

# --- the compiled chip ------------------------------------------------------------------
public CompiledChip, nstates, ntiles, region, regions

end # module Compile

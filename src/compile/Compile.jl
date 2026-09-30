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

Nothing here is exported: qualify a name as `CalvanaEngine.Compile.validate_chip`, or import
it by name.
"""
module Compile

using ..Description: ChipDescription
using ..Description.Floorplan: ChipFloorplan, FlatFloorplan, FlatSite
using ..Description.Paths: NodePath
using ..Description.Stack: validate_stack
using ..Description.Tree:
    ChipTree, Node, descendants, isleaf, resolved_attribute, tryresolve_node, validate_tree
using ..Description.Vocabulary: Subdivision, isdeclared

include("link.jl")

public validate_chip

end # module Compile

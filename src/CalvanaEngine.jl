# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CalvanaEngine

Core computational engine of the Calvana family.

[`Description`](@ref) holds the chip description layer: a vocabulary of typed symbols, the
logical tree, the stack, the floorplan, and the YAML format over them. Its submodules are
aliased here, so `CalvanaEngine.Tree` and `CalvanaEngine.Description.Tree` name the same
module. [`Geometry`](@ref) holds the shapes a floorplan is drawn with.

A chip description is normally written as YAML and read with [`load_config`](@ref), which
returns a [`ChipDescription`](@ref) holding the vocabulary, the [`ChipTree`](@ref) and the
stack. Those three are the only exported names; every other name is `public`, reached by
qualifying it or importing it by name.

```julia
using CalvanaEngine                                  # ChipDescription, ChipTree, load_config

description = load_config("chip.yaml")
CalvanaEngine.Tree.voltage_domain(description.tree, "SOCKET_0/CCD_0/CORE_0")

using CalvanaEngine.Tree: select, resolved_attribute
```
"""
module CalvanaEngine

include("geometry/Geometry.jl")
include("description/Description.jl")

using .Description: Description, ChipDescription

# These aliases are the path users write, so a name can move between submodules without
# breaking a caller. Renaming or dropping one is a breaking change even if the submodule
# behind it is untouched.
const Grammar = Description.Grammar
const Vocabulary = Description.Vocabulary
const Paths = Description.Paths
const Tree = Description.Tree
const Floorplan = Description.Floorplan
const Stack = Description.Stack
const Format = Description.Format

using .Description.Vocabulary:
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModel,
    Subdivision,
    VoltageDomain,
    declare!,
    declared_symbols,
    isdeclared
using .Description.Paths: NodePath
using .Description.Tree: ChipTree, KindTable, Node, NodeKind, Selection
using .Description.Stack: ChipStack
using .Description.Format: emit_config, load_config, parse_config

export ChipDescription, ChipTree, load_config

public Description,
    Floorplan,
    Format,
    Geometry,
    Grammar,
    Paths,
    Stack,
    Tree,
    Vocabulary,
    ChipStack,
    ChipVocabulary,
    Class,
    ClockDomain,
    KindTable,
    Node,
    NodeKind,
    NodePath,
    PowerModel,
    Selection,
    Subdivision,
    VoltageDomain,
    declare!,
    declared_symbols,
    emit_config,
    isdeclared,
    parse_config

end

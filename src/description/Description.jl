# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Description

The two documents a chip is described in, and what reading them builds: the chip document's
[`ChipDescription`](@ref), holding its vocabulary, logical tree and stack, and the floorplan.

| Submodule | Holds |
|---|---|
| [`Grammar`](@ref) | the words the format spends on structure — section names and keys |
| [`Vocabulary`](@ref) | typed symbols and the table that declares them |
| [`Paths`](@ref) | the address of a node, written as its names from the root down |
| [`Tree`](@ref) | the logical tree: kinds, nodes, attributes, selection, domains |
| [`Floorplan`](@ref) | where the tree's leaves sit on the stack's layers |
| [`Stack`](@ref) | the layers, what each is made of, and what it rests on |
| [`Format`](@ref) | the YAML reader and writer of both documents |

Reach a submodule's `public` names by qualifying them — `Description.Tree.select`, or
`CalvanaEngine.Tree.select` through the alias in [`CalvanaEngine`](@ref).
"""
module Description

# Include order is the dependency order: a submodule may `using ..X` only for an `X`
# included above it. Reordering these leaves a submodule reaching for a module that does
# not exist yet.
include("grammar/Grammar.jl")
include("vocabulary/Vocabulary.jl")
include("paths/Paths.jl")
include("tree/Tree.jl")
include("floorplan/Floorplan.jl")
include("stack/Stack.jl")

using .Vocabulary: ChipVocabulary
using .Tree: ChipTree
using .Stack: ChipStack

include("chip_description.jl")
include("format/Format.jl")

# --- the chip document ------------------------------------------------------------------
public ChipDescription

# --- submodules -------------------------------------------------------------------------
public Floorplan, Format, Grammar, Paths, Stack, Tree, Vocabulary

end # module Description

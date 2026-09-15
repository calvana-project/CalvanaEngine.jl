# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Description

Everything that turns a chip description into a validated in-memory tree, and the tree itself.

| Submodule | Holds |
|---|---|
| [`Grammar`](@ref) | the words the format spends on structure — section names and keys |
| [`Vocabulary`](@ref) | typed symbols and the table that declares them |
| [`Layout`](@ref) | the logical tree: kinds, nodes, attributes, paths, selection, domains |
| [`Floorplan`](@ref) | where the tree's leaves sit on the stack's layers |
| [`Format`](@ref) | the YAML reader and writer over a tree |

Reach a submodule's `public` names by qualifying them — `Description.Layout.select`, or
`CalvanaEngine.Layout.select` through the alias in [`CalvanaEngine`](@ref).
"""
module Description

# Include order is the dependency order: a submodule may `using ..X` only for an `X`
# included above it. Reordering these leaves a submodule reaching for a module that does
# not exist yet.
include("grammar/Grammar.jl")
include("vocabulary/Vocabulary.jl")
include("layout/Layout.jl")
include("floorplan/Floorplan.jl")
include("format/Format.jl")

public Floorplan, Format, Grammar, Layout, Vocabulary

end # module Description

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Catalog

The names of a compiled chip: which *Tiles* a *Path*, a *Layer*, a domain, a class or an
*Activity* has, and what each *Tile* is, by name. Part of
[`Compile`](@ref CalvanaEngine.Compile)'s build phase, and reachable as
`CalvanaEngine.Catalog`.

| File | Holds |
|---|---|
| `compiled_catalog.jl` | [`CompiledCatalog`](@ref), and the questions asked of it: [`tiles`](@ref), [`leafpath`](@ref), [`layername`](@ref), and each *Tile*'s domains and *Activities* |
| `align.jl` | [`align`](@ref), which puts what a caller holds by name in the order of the codes |

Nothing here is exported: qualify a name as `CalvanaEngine.Catalog.tiles`, or import it by
name.
"""
module Catalog

using ..Compile: CompiledChip, TileCodes, TileIndices, _used
using ...Description.Paths: NodePath
using ...Description.Tree: Node
using ...Description.Vocabulary:
    AbstractTypedSymbol, ActivityName, Class, ClockDomain, PowerModelType, VoltageDomain
import ...Description.Tree: activities, clock_domain, domain_of, power_model, voltage_domain
import ...Description.Vocabulary: declared_symbols
using SparseArrays: nzrange, rowvals
using ...Utilities: _as_written

include("compiled_catalog.jl")
include("align.jl")

# --- types ------------------------------------------------------------------------------
public CompiledCatalog

# --- questions by name ------------------------------------------------------------------
public tiles, leafpath, layername, align

# `describe` is used by `Workload` and is not public: it is the one place that writes a code
# as a name in a message, kept internal until a caller outside the package asks for it.

end # module Catalog

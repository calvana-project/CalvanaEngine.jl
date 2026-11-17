# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Catalog

The names of a compiled chip: which *Tiles* a *Path*, a *Layer*, a domain or a class has, and
what each *Tile* is, by name. Part of [`Compile`](@ref CalvanaEngine.Compile)'s build phase,
and reachable as `CalvanaEngine.Catalog`.

| File | Holds |
|---|---|
| `compiled_catalog.jl` | [`CompiledCatalog`](@ref), and the questions asked of it: [`tiles`](@ref), [`leafpath`](@ref), [`layername`](@ref), and each *Tile*'s domains |
| `align.jl` | [`align`](@ref), which puts what a caller holds by name in the order of the codes |

Nothing here is exported: qualify a name as `CalvanaEngine.Catalog.tiles`, or import it by
name.
"""
module Catalog

using ..Compile: CompiledChip, TileCodes, TileIndices
using ...Description.Paths: NodePath
using ...Description.Tree: Node
using ...Description.Vocabulary:
    AbstractTypedSymbol, Class, ClockDomain, PowerModelType, VoltageDomain
import ...Description.Tree: clock_domain, domain_of, power_model, voltage_domain
using ...Utilities: _as_written

include("compiled_catalog.jl")
include("align.jl")

# --- types ------------------------------------------------------------------------------
public CompiledCatalog

# --- questions by name ------------------------------------------------------------------
public tiles, leafpath, layername, align

end # module Catalog

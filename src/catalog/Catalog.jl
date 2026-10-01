# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Catalog

The names of a compiled chip: which *Tiles* a *Path*, a *Layer*, a domain or a class has,
and what each *Tile* is, by name. [`compile`](@ref CalvanaEngine.Compile.compile) returns a
[`CompiledCatalog`](@ref) beside the chip, which holds numbers only.

| File | Holds |
|---|---|
| `tile_codes.jl` | [`TileCodes`](@ref), every *Tile*'s value of one kind of name as an integer code |
| `compiled_catalog.jl` | [`CompiledCatalog`](@ref), and the questions asked of it: [`tiles`](@ref), [`leafpath`](@ref), [`layername`](@ref), and each *Tile*'s domains |
| `align.jl` | [`align`](@ref), which turns what a caller holds by name into a vector indexed by code |

Nothing here is exported: qualify a name as `CalvanaEngine.Catalog.tiles`, or import it by
name.
"""
module Catalog

using ..Description.Paths: NodePath
using ..Description.Tree: Node
using ..Description.Vocabulary:
    AbstractTypedSymbol, Class, ClockDomain, PowerModel, VoltageDomain
import ..Description.Tree: clock_domain, domain_of, voltage_domain

include("tile_codes.jl")
include("compiled_catalog.jl")
include("align.jl")

# --- types ------------------------------------------------------------------------------
public CompiledCatalog, TileCodes

# --- questions by name ------------------------------------------------------------------
public tiles, leafpath, layername, align

end # module Catalog

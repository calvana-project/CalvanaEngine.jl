# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CalvanaEngine

Core computational engine of the Calvana family.

| Module | Directory | Holds |
|---|---|---|
| [`Geometry`](@ref) | `geometry/` | the *Shapes* and *Regions* a *Floorplan* is drawn with, and where *Regions* meet |
| [`Description`](@ref) | `description/` | what a chip is described with: a *Vocabulary* of *Typed symbols*, the logical tree, the *Stack*, the *Floorplan*, and the YAML format over them, one submodule each |
| [`Compile`](@ref CalvanaEngine.Compile) | `compile/` | the two documents turned into numbered *Tiles*: [`compile_chip`](@ref CalvanaEngine.Compile.compile_chip_chip) and what it returns |
| [`Catalog`](@ref CalvanaEngine.Compile.Catalog) | `compile/catalog/` | the names of a compiled chip: which *Tiles* a *Node*, a *Layer* or a *Domain* has, and back |
| [`Thermal`](@ref CalvanaEngine.Thermal) | `thermal/` | a compiled chip's continuous thermal model, and the conductance models it is built through |
| [`Power`](@ref CalvanaEngine.Power) | `power/` | what a power model is, a dynamic and a static model together, and the models the engine ships |
| [`Workload`](@ref CalvanaEngine.Workload) | `workload/` | what writes the *Activity* values a chip's power reads: workload models, and the *Lanes* and *Entries* they run |

The submodules of `Description`, and `Catalog`, are aliased here, so `CalvanaEngine.Tree` and
`CalvanaEngine.Description.Tree` name the same module.

A chip is described in two YAML documents. The *Chip document* is read with
[`load_config`](@ref), which returns a [`ChipDescription`](@ref) holding the *Vocabulary*,
the [`ChipTree`](@ref) and the *Stack*; `load_config`, `ChipDescription` and `ChipTree` are
exported. The *Floorplan*
is read with [`load_floorplan`](@ref). This module also publishes the other types a document
is read into and the functions that read and write both documents; every other name is
reached through its submodule, by qualifying it or importing it by name.

A run is set up from the chip document, the *Floorplan* and the *Scenario* with
[`load_setup`](@ref), the fourth exported name.

```julia
using CalvanaEngine        # ChipDescription, ChipTree, load_config, load_setup

description = load_config("chip.yaml")
CalvanaEngine.Tree.voltage_domain(description.tree, "SOCKET_0/CCD_0/CORE_0")
floorplan = CalvanaEngine.load_floorplan("floorplan.yaml")

using CalvanaEngine.Tree: select, resolved_attribute
```
"""
module CalvanaEngine

include("utilities.jl")
include("geometry/Geometry.jl")
include("description/Description.jl")
include("compile/Compile.jl")
include("thermal/Thermal.jl")
include("power/Power.jl")
include("workload/Workload.jl")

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
const Catalog = Compile.Catalog

using .Description.Vocabulary: ChipVocabulary
using .Description.Tree: ChipTree
using .Description.Floorplan: ChipFloorplan
using .Description.Stack: ChipStack
using .Description.Format:
    emit_config, emit_floorplan, load_config, load_floorplan, parse_config, parse_floorplan

# What `load_setup` calls and names, the stages in order.
using .Vocabulary: PowerModelType
using .Compile: compile_chip
using .Catalog: align, align_power_models, resolve_workload_streams
using .Power: PowerModel, load_power_models, power, power_model_library
using .Workload: load_scenario, workload

include("user_api.jl")

# --- the types a chip document is read into ---------------------------------------------
export ChipDescription, ChipTree

# --- reading the documents and the run's files ------------------------------------------
export load_config, load_floorplan, load_power_models, load_scenario, load_setup

# --- the stages that turn documents into what a run is set up from ----------------------
export align_power_models, compile_chip, resolve_workload_streams

# --- the models the engine ships ---------------------------------------------------------
export power_model_library

# --- submodules -------------------------------------------------------------------------
public Catalog,
    Compile,
    Description,
    Floorplan,
    Format,
    Geometry,
    Grammar,
    Paths,
    Power,
    Stack,
    Thermal,
    Tree,
    Vocabulary,
    Workload

# --- what the documents are read into ---------------------------------------------------
public ChipFloorplan, ChipStack, ChipVocabulary

# --- reading and writing the documents --------------------------------------------------
public emit_config, emit_floorplan, parse_config, parse_floorplan

end

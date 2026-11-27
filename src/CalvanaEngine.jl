# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CalvanaEngine

Core computational engine of the Calvana family.

| Module | Directory | Holds |
|---|---|---|
| [`Geometry`](@ref) | `geometry/` | the *Shapes* and *Regions* a *Floorplan* is drawn with, and where *Regions* meet |
| [`Description`](@ref) | `description/` | what a chip is described with: a *Vocabulary* of *Typed symbols*, the logical tree, the *Stack*, the *Floorplan*, and the YAML format over them, one submodule each |
| [`Compile`](@ref CalvanaEngine.Compile) | `compile/` | the two documents turned into numbered *Tiles*: [`compile_chip`](@ref CalvanaEngine.Compile.compile_chip) and what it returns |
| [`Catalog`](@ref CalvanaEngine.Compile.Catalog) | `compile/catalog/` | the names of a compiled chip: which *Tiles* a *Node*, a *Layer* or a *Domain* has, and back |
| [`Thermal`](@ref CalvanaEngine.Thermal) | `thermal/` | a compiled chip's continuous thermal model, and the conductance models it is built through |
| [`Power`](@ref CalvanaEngine.Power) | `power/` | what a power model is, a dynamic and a static model together, and the models the engine ships |
| [`Workload`](@ref CalvanaEngine.Workload) | `workload/` | what writes the *Activity* values a chip's power reads: workload models, and the *Lanes* and *Entries* they run |
| [`Simulation`](@ref CalvanaEngine.Simulation) | `simulation/` | a chip's thermal model stepped in time with its power and workload: one *Simulation* a call, and its record |

The submodules of `Description`, and `Catalog`, are aliased here, so `CalvanaEngine.Tree` and
`CalvanaEngine.Description.Tree` name the same module.

A chip is described in two YAML documents. The *Chip document* is read with
[`load_config`](@ref), which returns a [`ChipDescription`](@ref) holding the *Vocabulary*,
the [`ChipTree`](@ref) and the *Stack*; the *Floorplan* is read with
[`load_floorplan`](@ref). This module exports names of two families, by the verb they start
with, and a few of their own:

- **`load_*`** read a document or a run's files: `load_config`, `load_floorplan`,
  `load_power_models`, `load_scenario`, `load_setup`, which reads the three files of a run
  and sets it up with the calls below, and `load_run`, which builds a [`ChipRun`](@ref) from
  them at the settings the scenario gives;
- **`build_*`** set up what a run steps, from a compiled chip: `build_power`, `build_workload`
  and `build_thermal`; and `build_run`, which sets up a [`ChipRun`](@ref) from what
  `load_setup` returns: *Simulations* in turn, checked, by name and by duration;
- **`compile_chip`**, which turns the two documents into numbers, and, for what the stages take
  by code, **`align_power_models`** and **`resolve_workload_streams`**;
- **`simulate!`**, one function for both layers: a [`ChipRun`](@ref)'s next *Simulation*,
  and the base layer's, in [`Simulation`](@ref CalvanaEngine.Simulation);
- **`ChipDescription`**, **`ChipTree`** and **`power_model_library`**, the engine's own power
  models.

This module also publishes the other types a document is read into, the functions that read
and write both documents, and `ChipRun` and `records`; every other name is reached through
its submodule, by qualifying it or importing it by name.

```julia
using CalvanaEngine        # the names above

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
include("simulation/Simulation.jl")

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
using .Power: PowerModel, load_power_models, build_power, power_model_library
using .Thermal: build_thermal
using .Workload: load_scenario, build_workload

# What a run calls and extends: the base simulation, and the names `F` and `V` are given by.
using .Vocabulary: ClockDomain, VoltageDomain, declared_symbols
using .Compile: CompiledChip, nominal, ntiles, used_codes
using .Catalog: Aligned, CompiledCatalog
using .Power: dynamic_map, static_map
using .Simulation:
    AbstractCoupling,
    AbstractDiscretization,
    AutoDiscretization,
    BackwardEuler,
    ChipSimulator,
    CrankNicolson,
    ExplicitCoupling,
    ForwardEuler,
    SimulationRecord,
    ThetaCoupling,
    ZeroOrderHold,
    build_simulator,
    discretize,
    time_to_steps
import .Simulation:
    dynamic_power_per_event,
    dynamic_power_per_step,
    dynamic_power_rows,
    event_numbers,
    event_per_step,
    simulate!,
    static_power_per_step,
    static_power_rows,
    steps_per_event,
    temperature_rows,
    temperatures,
    tile_temperatures,
    times
import .Workload: reset!

# What the reports read and extend: the power on the Tiles, a record's power, and the names
# they sum by.
using .Vocabulary: Class
using .Paths: NodePath
using .Catalog: leafpath, tiles
using .Power: TilePower, power_density
import .Power: tile_power
# Internal to Simulation, used here so that a record is checked against its simulator by one
# function with one message, whichever layer reads it.
using .Simulation: _check_record
using SparseArrays: SparseMatrixCSC, sparse

include("user_api.jl")
include("run.jl")
include("reports.jl")

# --- the types a chip document is read into ---------------------------------------------
export ChipDescription, ChipTree

# --- reading the documents and the run's files ------------------------------------------
export load_config, load_floorplan, load_power_models, load_scenario, load_setup

# --- the stages that turn documents into what a run is set up from ----------------------
export align_power_models, compile_chip, resolve_workload_streams

# --- the stages that build what a run steps ----------------------------------------------
export build_power, build_thermal, build_workload

# --- a run, checked -----------------------------------------------------------------------
export build_run, load_run, simulate!

# --- the models the engine ships ---------------------------------------------------------
export power_model_library

# --- the power reports --------------------------------------------------------------------
public TilePower, tile_power, power_density, domain_power, component_power, node_power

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
    Simulation,
    Stack,
    Thermal,
    Tree,
    Vocabulary,
    Workload

# --- what the documents are read into ---------------------------------------------------
public ChipFloorplan, ChipStack, ChipVocabulary

# --- reading and writing the documents --------------------------------------------------
public emit_config, emit_floorplan, parse_config, parse_floorplan

# --- a run --------------------------------------------------------------------------------
public ChipRun, records

end

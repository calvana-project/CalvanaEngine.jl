# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Workload

What writes the *Activity* values a chip's power reads: workload models, and
[`build_workload`](@ref), which sets up the workloads of a chip's power for a simulation to advance.
A workload holds, or draws, one or more *Sequences* of *Quanta*. Each *Activity* it feeds
reads one, through one *Entry* per clock domain, and the manager turns their *Quanta* into each
step's values at the frequencies and voltages the simulation runs at: the *Activity*'s
*Stream*.

| File | Holds |
|---|---|
| `interface.jl` | [`AbstractWorkloadModel`](@ref) and the methods a model adds: [`next_quantum!`](@ref), [`requirement_type`](@ref), [`rewind!`](@ref), and optionally [`barrier_type`](@ref), [`idle_activity`](@ref) and [`default_report`](@ref), with [`AbstractWorkloadReport`](@ref); and the methods a value a model is built from adds: [`instantiate`](@ref CalvanaEngine.Power.instantiate), a function of `Power`, [`activity_type`](@ref CalvanaEngine.Power.activity_type), and optionally `idle_activity` |
| `requirement.jl` | [`AbstractRequirement`](@ref), how much a *Quantum* asks for, [`Seconds`](@ref) and [`Cycles`](@ref), and [`amount`](@ref) and [`service_rate`](@ref) |
| `quantum.jl` | [`Quantum`](@ref), a *Quantum* that carries what it waits for before it starts, and [`AllOf`](@ref) and [`AnyOf`](@ref), the conditions it combines |
| `chip_workload.jl` | [`ChipWorkload`](@ref), a chip's workloads set up, its call [`next_input!`](@ref), when the workloads end, [`reset!`](@ref), and what it is read through: [`activity_values`](@ref), [`report`](@ref), [`history`](@ref), [`entries`](@ref) |
| `stepping.jl` | how the manager turns every model's *Quanta* into steps: mixing, waiting and ending within a step |
| `workload_setup.jl` | [`build_workload`](@ref), which builds the *Entries* from the chip and checks that every *Activity* driving a dynamic *Channel* is run by a workload that writes what its power models read |
| `tools.jl` | [`validate_workload_model`](@ref), which checks a model's interface, [`dry_run`](@ref), which runs workloads with no power computed, and [`as_trace`](@ref) and [`frozen_trace`](@ref), which turn a run into traces, of its *Quanta* and of its steps |
| `sampling.jl` | [`ShapedGaussian`](@ref), a distribution of values within a range, gathered around its centre as tightly as asked |
| `value_table.jl` | how a workload's labels are given their values by a table: [`ValueTable`](@ref), a trace's labels coded once, and the checks of labels |
| `models/stochastic.jl` | [`SampleLibrary`](@ref), a library of samples, and [`StochasticWorkload`](@ref), the closed-loop workload model built from it for one chip, drawing its sequences at random |
| `models/trace_replay.jl` | [`TraceData`](@ref), a sequence of *Quanta* given in advance, and [`TraceReplay`](@ref), the workload model built from it for one chip, replaying it |
| `scenario.jl` | [`load_scenario`](@ref), the workloads of a *Scenario* built for a chip, typed by the models of the *Activities* they feed, by *Activity* name; [`WORKLOAD_KINDS`](@ref) and [`DISTRIBUTIONS`](@ref), the keys a file names them by |
| `trace_file.jl` | [`save_trace`](@ref), a trace written as a *Workload file* and its CSV data files, for a scenario to replay |
| `models/roofline/` | the roofline, an add-on built on the interface any model uses: [`Roofline`](@ref), a kind of requirement bound by the clock up to a [`knee`](@ref) and by memory above it, and [`RooflineKernels`](@ref), kernels written as a trace, as one piece or with the core and its memory apart; its power is [`RooflineDynamic`](@ref CalvanaEngine.Power.RooflineDynamic), in `Power` |

Nothing here is exported by the module; `using CalvanaEngine` gives [`build_workload`](@ref) and
[`load_scenario`](@ref). Qualify another name as `CalvanaEngine.Workload.TraceData`, or import
it by name.
"""
module Workload

# How the module is split. A workload model says only what happens: each Entry's next Quantum,
# a value and how much work it holds, in cycles or seconds (`next_quantum!`). The manager,
# `ChipWorkload`, owns every question of time for every model alike: rounding to the step,
# mixing within it, serving at the frequency, cutting at control intervals, ends, barriers and
# the account of progress. Those are functions of the Quanta alone, so written once here they
# hold for every model, and a model is a short file. The whole design, with its formulas, is in
# `docs/src/workload/structure.md`.

using Random: Random, AbstractRNG, SamplerTrivial, Xoshiro, randn
using ..Description.Vocabulary: ActivityName, ClockDomain, PowerModelType, declared_symbols
using ..Description: Grammar
using ..Description.Format: load_scenario_document, load_workload_document
using ..Description.Format: load_value_table_document, save_workload_document
using ..Compile: CompiledChip, activity_map, nominal, used_codes
using ..Compile.Catalog: Aligned, CompiledCatalog, describe
using ..Power:
    AbstractActivity,
    PowerModel,
    RooflineActivity,
    activity_type,
    combine_activities,
    dynamic_channels,
    weighted_field_mean
import ..Power: activity_type, instantiate
using ..Utilities: _as_written

include("interface.jl")
include("requirement.jl")
include("quantum.jl")
include("chip_workload.jl")
include("stepping.jl")
include("workload_setup.jl")
include("tools.jl")
include("sampling.jl")
include("value_table.jl")
include("models/trace_replay.jl")
include("models/stochastic.jl")
include("models/roofline/roofline.jl")
include("models/roofline/kernels.jl")
include("scenario.jl")
include("trace_file.jl")

"""
    instantiate(w, setup) -> AbstractWorkloadModel

Return the workload model `w` stands for, built for the *Entries* `setup` describes. `w` is a
workload model, or what one is built from, such as a [`TraceData`](@ref) or a
[`SampleLibrary`](@ref). A workload model that needs nothing of the *Entries* adds no method:
it is returned as it is.

An *Entry* is a cursor to the model: a reader of one of its sequences, which keeps its own
position in it. `setup` holds:

- **`nsequences`**, the number of `w`'s sequences: as many as it has where it holds a set
  number, as a trace does, else the highest its *Streams* read, by default one per *Stream*,
  numbered in the order it was given them;
- **`sequence`**, each *Entry*'s sequence number, in the order of the *Entries*: several
  *Entries* may read one sequence, of one *Stream* on several clocks or of several *Streams*
  (`sequence` in [`build_workload`](@ref)), each at its own pace;
- **`seed`**, a `UInt64` of `w`'s own, from which a workload that draws builds its generators.

Nothing else of the chip reaches a model: which *Stream* an *Entry* feeds, its clock, nominal
frequency, how it waits for its *Stream*'s other *Entries* and its idle value are the
manager's.
"""
instantiate(w::AbstractWorkloadModel, setup) = w

# --- what a workload model is ---------------------------------------------------------------
public AbstractWorkloadModel, AbstractWorkloadReport
public next_quantum!, Quantum, AllOf, AnyOf, requirement_type, rewind!, barrier_type
public default_report, idle_activity

# --- what a Quantum asks for -------------------------------------------------------------------
public AbstractRequirement, Seconds, Cycles, amount, service_rate

# --- the stage and its manager --------------------------------------------------------------
public build_workload,
    build_workload_models,
    ChipWorkload,
    next_input!,
    reset!,
    activity_values,
    report,
    history,
    entries

# --- writing and checking a workload ---------------------------------------------------------
public validate_workload_model, dry_run, as_trace, frozen_trace

# --- the models ------------------------------------------------------------------------------
public TraceData, TraceReplay
public SampleLibrary, StochasticWorkload, ShapedGaussian

# --- the roofline, an add-on ------------------------------------------------------------------
public Roofline, knee, RooflineKernels

# --- the scenario ---------------------------------------------------------------------------
public load_scenario, WORKLOAD_KINDS, DISTRIBUTIONS, save_trace

end # module Workload

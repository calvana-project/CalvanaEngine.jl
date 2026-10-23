# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Workload

What writes the *Activity* values a chip's power reads: workload models, and
[`workload`](@ref), which sets up the workloads of a chip's power for a simulation to advance.
A workload runs *Streams*, one per *Activity*; it is given one *Entry* per *Stream* and clock
domain, writes the values of each, and says for how many steps they hold, given the
frequencies and voltages the simulation runs at.

| File | Holds |
|---|---|
| `interface.jl` | [`AbstractWorkloadModel`](@ref) and [`AbstractWorkloadReport`](@ref), and the methods a workload adds: [`next_input!`](@ref), [`default_report`](@ref), [`rewind!`](@ref), [`progress_unit`](@ref), [`progress`](@ref), [`nominal_progress`](@ref) and [`idle_activity`](@ref) |
| `chip_workload.jl` | [`ChipWorkload`](@ref), a chip's workloads set up, its call, what a *Stream* does at its end, [`reset!`](@ref), and what it is read through: [`activity_values`](@ref), [`report`](@ref), [`history`](@ref) |
| `workload_setup.jl` | [`workload`](@ref), which builds the *Entries* and checks that every *Stream* is run, once, by a workload that writes what its power models read |
| `reroute.jl` | [`Reroute`](@ref), a workload made to feed power models reading another *Activity* type, through a function the caller gives |
| `tools.jl` | [`validate_workload_model`](@ref), which checks a new workload on a small case, [`dry_run`](@ref), which runs one with no power computed, and [`as_trace`](@ref), which turns a run into traces |
| `sampling.jl` | [`shaped_gaussian`](@ref), a random value within a range, gathered around its centre as tightly as asked |
| `models/stochastic.jl` | [`SampleLibrary`](@ref), a library of samples, and [`StochasticWorkload`](@ref), the closed-loop workload model built from it for one chip, drawing its sequences at random |
| `models/trace_replay.jl` | [`TraceData`](@ref), a trace of phases, and [`TraceReplay`](@ref), the open-loop workload model built from it for one chip, replaying it |

Nothing here is exported: qualify a name as `CalvanaEngine.Workload.workload`, or import it by
name.
"""
module Workload

using Random: AbstractRNG, Xoshiro, default_rng, randn
using ..Power:
    AbstractActivity,
    ChipPower,
    NoActivity,
    PowerModel,
    activity_names,
    activity_type,
    dynamic_channels
import ..Power: activity_type, instantiate

include("interface.jl")
include("chip_workload.jl")
include("workload_setup.jl")
include("reroute.jl")
include("tools.jl")
include("sampling.jl")
include("models/trace_replay.jl")
include("models/stochastic.jl")

"""
    instantiate(w, setup) -> AbstractWorkloadModel

Return the workload model `w` stands for, built for the *Entries* `setup` describes. `w` is a
workload model, or what one is built from, such as a [`TraceData`](@ref) or a
[`SampleLibrary`](@ref). A workload model that needs nothing of the *Entries* adds no method:
it is returned as it is.

- **`nstreams`**, the number of *Streams* `w` runs, numbered in the order it was given them;
- **`stream`** and **`clock`**, each *Entry*'s *Stream* number and clock domain code, `0` for
  none, in the order of the *Entries*;
- **`nominal_frequency`**, each *Entry*'s nominal frequency, in Hz, that of its clock domain:
  what its nominal progress is measured at; `NaN` where none is known;
- **`rng`**, a generator of `w`'s own;
- **`multiclock`**, for each *Stream*, `:duplicate` or `:link`: whether its *Entries*, one per
  clock domain, run its sequence each at its own pace, or wait for each other at each end of a
  phase, which `w` implements;
- **`idle`**, for each *Stream*, the value an *Entry* holds while it waits, or `nothing`.
"""
instantiate(w::AbstractWorkloadModel, setup) = w

# --- what a workload is ---------------------------------------------------------------------
public AbstractWorkloadModel, AbstractWorkloadReport
public next_input!,
    default_report, rewind!, reset!, progress_unit, progress, nominal_progress
public idle_activity

# --- the stage and its manager --------------------------------------------------------------
public workload, ChipWorkload, activity_values, report, history, Reroute

# --- writing and checking a workload ---------------------------------------------------------
public validate_workload_model, dry_run, as_trace

# --- the models ------------------------------------------------------------------------------
public TraceData, TraceReplay, TraceReplayReport
public SampleLibrary, StochasticWorkload, StochasticWorkloadReport, shaped_gaussian

end # module Workload

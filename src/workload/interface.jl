# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractWorkloadModel

The supertype of a workload model: a model with its own state that writes the *Activity*
values of the *Streams* it runs, and says for how many steps they hold, built for one chip's
*Entries*, one per *Stream* and clock domain. What a caller writes, without a chip, is a value
it is built from, such as a [`TraceData`](@ref) or a [`SampleLibrary`](@ref), which
[`workload`](@ref) builds the model from.

A workload model is a subtype with methods of:

- [`activity_type`](@ref CalvanaEngine.Power.activity_type)`(w)`, the
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) it writes;
- [`next_input!`](@ref), which writes the next values of the *Entries* whose values have run
  out;
- [`default_report`](@ref), its report, and [`progress_unit`](@ref), the unit of its
  progress;
- [`rewind!`](@ref), which puts one of its *Entries* back at the start of its sequence.

The value it is built from adds a method of
[`instantiate`](@ref CalvanaEngine.Power.instantiate)`(x, setup)` returning it, and of
`activity_type` and, if it gives one, [`idle_activity`](@ref); a model that needs nothing of
the *Entries* is its own, as the example below.

Add the methods to the functions of their modules, by `import` or by qualifying them: a
function of the same name defined elsewhere is a different function, and the engine never
calls it. [`validate_workload_model`](@ref) checks a new workload on a small case.

# Examples
A workload holding one value for ever, each event lasting until the next control instant:
```jldoctest
julia> import CalvanaEngine.Power: activity_type, instantiate

julia> import CalvanaEngine.Workload:
           default_report, next_input!, nominal_progress, progress, progress_unit, rewind!

julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: AbstractWorkloadModel, AbstractWorkloadReport, validate_workload_model

julia> struct Constant <: AbstractWorkloadModel
           value::CMOSActivity
           entries::Int
       end

julia> mutable struct Seconds <: AbstractWorkloadReport
           seconds::Vector{Float64}
       end

julia> activity_type(::Constant) = CMOSActivity;

julia> instantiate(w::Constant, setup) = Constant(w.value, length(setup.stream));

julia> default_report(w::Constant) = Seconds(zeros(w.entries));

julia> progress(r::Seconds) = r.seconds; nominal_progress(r::Seconds) = r.seconds;

julia> progress_unit(::Constant) = :seconds; rewind!(w::Constant, e) = w;

julia> function next_input!(w::Constant, out, held, report, F, V, steps_left, dt)
           for e in eachindex(held)
               iszero(held[e]) || continue
               out[e], held[e] = w.value, steps_left
               report.seconds[e] = steps_left * dt
           end
           return nothing
       end;

julia> validate_workload_model(Constant(CMOSActivity(1e-9, 0.0, 0.1), 0))
Constant(CMOSActivity(1.0e-9, 0.0, 0.1), 0)
```
"""
abstract type AbstractWorkloadModel end

"""
    AbstractWorkloadReport

The supertype of a workload's report: what the model records of each *Entry*'s current
event, its result, which a run keeps and may read while it runs. A report is a mutable struct
the model defines, updated in place by [`next_input!`](@ref); it holds anything the model
wants, and answers [`progress`](@ref) and [`nominal_progress`](@ref).
"""
abstract type AbstractWorkloadReport end

"""
    next_input!(w::AbstractWorkloadModel, out, held, report, F, V, steps_left, dt) -> Nothing

Write, for each *Entry* whose values have run out, its next *Activity* values and the number
of steps they hold. A workload adds a method.

- **`out`** holds each *Entry*'s values, of the type [`activity_type`](@ref
  CalvanaEngine.Power.activity_type)`(w)` returns.
- **`held`** holds, for each *Entry*, the steps its current values still hold. Write only the
  *Entries* at `0`: set `out[e]` and `held[e]`, the steps the new values hold, at least `1`
  while the *Entry*'s *Stream* runs and `0` where it has ended. Leave the other *Entries* as
  they are.
- **`report`**, the workload's [`AbstractWorkloadReport`](@ref), is updated for the *Entries*
  written.
- **`F`** holds each *Entry*'s frequency, in Hz, `0` for an *Entry* with no clock domain, and
  **`V`** each voltage domain's voltage, in V, by code.
- **`steps_left`**, at least `1`, is the number of steps to the next instant at which `F` or
  `V` may change: no *Entry* is written to hold longer. An event cut short is continued at the
  next call.
- **`dt`** is the length of a step, in s.

Values whose events end within a step are written as the step's mix, held `1` step. A method
allocates nothing: the simulation calls it whenever an *Entry*'s values run out.
"""
function next_input! end

"""
    default_report(w::AbstractWorkloadModel) -> AbstractWorkloadReport

Return a new report for `w`, in its state before the first event. Called on the form of `w`
built for one chip, once its *Entries* are known. A workload adds a method.
"""
function default_report end

"""
    rewind!(w::AbstractWorkloadModel, e::Int) -> w

Put *Entry* `e` of `w` back at the start of its *Stream*'s sequence, as when `w` was built, and
return `w`; every other *Entry* is left as it is. The next [`next_input!`](@ref) that writes `e`
writes its sequence's first values again. A workload adds a method, which allocates nothing:
the manager calls it at each restart, and every *Entry* at [`reset!`](@ref).
"""
function rewind! end

"""
    progress_unit(w::AbstractWorkloadModel) -> Symbol

Return the unit `w` counts its progress in, such as `:cycles`, `:instructions` or `:seconds`.
A workload adds a method.
"""
function progress_unit end

"""
    progress(report::AbstractWorkloadReport) -> AbstractVector{Float64}

Return the work each *Entry*'s current event does, one value per *Entry*, in the unit
[`progress_unit`](@ref) names. A report adds a method.
"""
function progress end

"""
    nominal_progress(report::AbstractWorkloadReport) -> AbstractVector{Float64}

Return the work each *Entry*'s current event would do in the same steps at the *Entry*'s
nominal frequency, one value per *Entry*, in the unit [`progress_unit`](@ref) names: the
measure [`progress`](@ref) is compared against. A report adds a method.
"""
function nominal_progress end

"""
    idle_activity(w) -> AbstractActivity, or nothing

Return the *Activity* value an *Entry* of `w` holds while it waits for the other *Entries* of
its *Stream*, or `nothing` where `w` gives none. `w` is a workload model, or what one is built
from; either may add a method, and without one gives none.
"""
idle_activity(w) = nothing

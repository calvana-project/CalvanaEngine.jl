# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractWorkloadModel

The supertype of a workload model: a model with its own state that gives each of its
*Entries*, one per *Stream* and clock domain, a sequence of *Quanta*, each an *Activity* value
and how much it asks for, until the sequence ends. The manager, [`ChipWorkload`](@ref), turns
the *Quanta* into steps for every model alike: it rounds them to the step, mixes those that fall
within one, serves each at its *Entry*'s frequency, cuts them at control instants, waits at
barriers, and counts the progress.

What a caller writes, without a chip, is a value a model is built from, such as a
[`TraceData`](@ref) or a [`SampleLibrary`](@ref), which [`build_workload`](@ref) builds the model
from by [`instantiate`](@ref CalvanaEngine.Power.instantiate); a model that needs nothing of
its *Entries* is its own, as the example below.

A workload model is a subtype with methods of:

- [`next_quantum!`](@ref), which gives an *Entry*'s next *Quantum*;
- [`rewind!`](@ref), which puts an *Entry* back at the start of its sequence;
- [`activity_type`](@ref CalvanaEngine.Power.activity_type)`(w)`, the
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) it gives, and
  [`requirement_type`](@ref)`(w)`, the [`AbstractRequirement`](@ref) its *Quanta* ask for.

It may add one of [`idle_activity`](@ref), its default idle value; of [`barrier_type`](@ref),
where its *Quanta* wait for other *Streams* (see [`Quantum`](@ref)); and of
[`default_report`](@ref), a report of its own.

A value a model is built from, for a model that is not its own, adds methods of:

- [`instantiate`](@ref CalvanaEngine.Power.instantiate)`(w, setup)`, a function of `Power`,
  which returns the model built for the *Entries* `setup` describes;
- [`activity_type`](@ref CalvanaEngine.Power.activity_type)`(w)`, the same type as the built
  model's, which [`build_workload`](@ref) reads before it builds anything;
- optionally [`idle_activity`](@ref)`(w)`, the default idle value, read there too.

Add the methods to the functions of their modules, by `import` or by qualifying them: a
function of the same name defined elsewhere is a different function, and the engine never
calls it. [`validate_workload_model`](@ref) checks a new model's interface.

# Examples
A workload holding one value for ever:
```jldoctest
julia> import CalvanaEngine.Power: activity_type

julia> import CalvanaEngine.Workload: next_quantum!, requirement_type, rewind!

julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: AbstractWorkloadModel, Seconds, validate_workload_model

julia> struct Constant <: AbstractWorkloadModel
           value::CMOSActivity
       end

julia> activity_type(::Constant) = CMOSActivity; requirement_type(::Constant) = Seconds;

julia> next_quantum!(w::Constant, e) = w.value => Seconds(Inf);

julia> rewind!(w::Constant, e) = w;

julia> validate_workload_model(Constant(CMOSActivity(1e-9, 0.0, 0.1)))
Constant(CMOSActivity(1.0e-9, 0.0, 0.1))
```
"""
abstract type AbstractWorkloadModel end

"""
    AbstractWorkloadReport

The supertype of a workload model's own report: what the model records of each *Entry*, beyond
the progress the manager counts for every model. A report is a mutable struct the model defines
and updates in [`next_quantum!`](@ref); a model gives one through [`default_report`](@ref).
"""
abstract type AbstractWorkloadReport end

"""
    next_quantum!(w::AbstractWorkloadModel, e::Int) -> Pair, Quantum, or nothing

Return *Entry* `e`'s next *Quantum*: `value => requirement`, the *Activity* value it holds, of
[`activity_type`](@ref CalvanaEngine.Power.activity_type)`(w)`, and how much it asks for, of
[`requirement_type`](@ref)`(w)`; or a [`Quantum`](@ref), which also carries what it waits for
before it starts, of [`barrier_type`](@ref)`(w)`; or `nothing` where `e`'s sequence has ended.
A workload model adds a method.

- **`e` is a cursor**, one reader of its *Stream*'s sequence: the *Entries* of one *Stream* each
  read the same sequence, each at its own pace, and `w` keeps each one's position.
- **It is not told the frequency or the voltage.** How long a *Quantum* lasts at a frequency is
  its requirement's law, [`service_rate`](@ref), which the manager evaluates at each frequency
  the *Quantum* is served at; what comes next does not depend on how the run goes.
- **The *Quanta* follow each other**: the manager asks again once a *Quantum* has been served,
  and a requirement of `Inf` holds its value for ever. A requirement of `0` is served at once.

The manager calls it inside the simulation's loop, so a method allocates nothing.
"""
function next_quantum! end

"""
    requirement_type(w::AbstractWorkloadModel) -> Type{<:AbstractRequirement}

Return the type of the requirements `w`'s *Quanta* ask for, such as [`Cycles`](@ref), or a small
`Union` of them, such as `Union{Cycles,Seconds}`, where its *Quanta* are of several kinds. A
workload model adds a method.
"""
function requirement_type end

"""
    rewind!(w::AbstractWorkloadModel, e::Int) -> w

Put *Entry* `e` of `w` back at the start of its *Stream*'s sequence, as when `w` was built, and
return `w`; every other *Entry* is left as it is. The next [`next_quantum!`](@ref) for `e` gives
its sequence's first *Quantum* again. A workload model adds a method, which allocates nothing:
the manager calls it at each restart, and for every *Entry* at [`reset!`](@ref).
"""
function rewind! end

"""
    barrier_type(w::AbstractWorkloadModel) -> Type{<:Tuple}

Return the type of the barriers `w`'s *Quanta* carry, the `after` of each [`Quantum`](@ref):
`Tuple{}`, unless a method says otherwise, for a model whose *Quanta* never wait; a tuple type
such as `Tuple{Pair{Int,Int}}`, for one whose every *Quantum* names one *Stream*, or
`Tuple{AnyOf{Tuple{Pair{Int,Int},Pair{Int,Int}}}}`, for one that waits for either of two; or a
small `Union` of them, such as `Union{Tuple{},Tuple{Pair{Int,Int}}}`, where some *Quanta* wait
and others do not. A model whose *Quanta* wait adds a method.
"""
barrier_type(w::AbstractWorkloadModel) = Tuple{}

"""
    default_report(w::AbstractWorkloadModel) -> AbstractWorkloadReport, or nothing

Return a new report of `w`'s own, in its state before the first *Quantum*, or `nothing` where
`w` keeps none. Called on `w` once it is built for its *Entries*. A workload model may add a
method; without one, it keeps none.
"""
default_report(w::AbstractWorkloadModel) = nothing

"""
    idle_activity(w) -> AbstractActivity, or nothing

Return the *Activity* value an *Entry* of `w` holds while it waits, or `nothing` where `w`
gives none. `w` is a workload model, or what one is built from; either may add a method, and
without one gives none.
"""
idle_activity(w) = nothing

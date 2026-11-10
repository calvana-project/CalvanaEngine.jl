# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _Same()

The delivery of a workload's values to a power model that reads them as they are.
"""
struct _Same end
(::_Same)(x, V, F) = x

"""
    _Route{D}

Where one workload's *Entries* go among one power model's dynamic *Channels*: entry `j` sends
*Entry* `entries[j]` to the model's *Channel* `channels[j]`, through `deliver`.
"""
struct _Route{D}
    "The workload's *Entries*, one per *Channel* fed."
    entries::Vector{Int}
    "The power model's dynamic *Channels*, numbered within the model, from 1."
    channels::Vector{Int}
    "What turns an *Entry*'s value into the *Channel*'s, given its `V` and `F`: `(x, V, F) -> y`."
    deliver::D
end

# The hold of an Entry that holds a value until something else happens: long enough never to be
# the fewest steps any Entry holds, short enough that taking steps off it never overflows.
const _FOREVER = typemax(Int) ÷ 4

"""
    _Given{T,R,B}

The *Quanta* a workload's *Entries* were given, kept for [`as_trace`](@ref) where its history is
recorded: each *Entry*'s values, requirements and barriers, in its sequence's first
repetition.
"""
mutable struct _Given{T,R,B}
    # Mutable so that `_Bound` holds it as one reference: every field of `_Bound` adds
    # instructions to every call, about 15 each, measured, whether or not the call reads it.
    "Whether its workload's history is recorded, and with it the *Quanta* given."
    const record::Bool
    "Each *Entry*'s *Quanta*'s values, as given."
    const values::Vector{Vector{T}}
    "Each *Entry*'s *Quanta*'s requirements, as given."
    const requirements::Vector{Vector{R}}
    "Each *Entry*'s *Quanta*'s barriers, as given."
    const afters::Vector{Vector{B}}
end

"""
    _Waits{B}

What a workload's *Entries* wait for, read only where they may wait: each *Stream*'s
*Entries*, those that are `link`ed, and each *Entry*'s next *Quantum* drawn and held back by
its barrier, with the *Quanta* each has served in its current repetition.
"""
mutable struct _Waits{B}
    # Behind one reference in `_Bound`, as `_Given` is, and for the same reason.
    "Each *Stream*'s *Entries*."
    const members::Vector{Vector{Int}}
    "The *Entries* of each *Stream* that wait for each other, `link`ed; empty where they do not."
    const linked::Vector{Vector{Int}}
    "Whether each *Entry* has drawn its next *Quantum*, which waits for its barrier to start."
    const pending::Vector{Bool}
    "The barrier of each *Entry*'s *Quantum* pending."
    const after::Vector{B}
    "The *Quanta* each *Entry* has served in its sequence's current repetition."
    const done::Vector{Int}
end

"""
    _Averaging{T}

The *Entries* of a workload that hold the *Long-run average* of a sequence repeating many
times a step, with what each holds and counts by, and what the manager keeps to find them:
where each *Entry* last ended in the step, how long it is left alone after a repetition that
was not averaged, and, in a copy of the workload run ahead to time its repetitions, the
instants of their ends.
"""
mutable struct _Averaging{T}
    # Behind one reference in `_Bound`, as `_Given` is, and for the same reason.
    "Whether each *Entry* holds its *Long-run average*."
    const on::Vector{Bool}
    "Each averaged *Entry*'s value: its *Quanta* and its idle value, mixed by their time."
    const mean::Vector{T}
    "Each averaged *Entry*'s long-run time from one repetition to the next, in steps."
    const period::Vector{Float64}
    "The progress one repetition of each averaged *Entry* makes, in s."
    const progress::Vector{Float64}
    "The time one repetition of each averaged *Entry* is served, in s."
    const nominal_progress::Vector{Float64}
    "The part of each averaged *Entry*'s repetition under way already past, from 0 to 1."
    const phase::Vector{Float64}
    "The repetitions each averaged *Entry* makes in the steps it holds, counted when they are over."
    const due::Vector{Int}
    "The frequency each averaged *Entry*'s average was taken at, in Hz."
    const frequency::Vector{Float64}
    "The step each averaged *Entry*'s average was taken at, in s."
    const dt::Vector{Float64}
    "Where in a step each *Entry*'s sequence last ended, as a fraction of it."
    const last_end::Vector{Float64}
    "Where in the step under way each *Entry* that waits for no other began to hold its average,
    as a fraction of it; `-1` for none."
    const from::Vector{Float64}
    "The ends each *Entry* still makes before its repetitions are timed again."
    const skip::Vector{Int}
    "The ends each *Entry* is left alone for after the next timing that averages nothing."
    const backoff::Vector{Int}
    "In a copy run ahead: the instants of each *Entry*'s ends, in the copy's steps."
    const ends::Vector{Vector{Float64}}
    "Whether this is a copy run ahead, which averages nothing itself."
    const probing::Bool
    "The *Quantum boundary snap*, a fraction of a step."
    const snap::Float64
    "The ends of each *Stream* the run waits for; `0` where it does not count ends."
    const goal::Int
    "The length of the step under way, in s."
    step::Float64
    "How many *Entries* hold their average."
    count::Int
    "How many *Entries* that wait for no other began to hold their average in this step."
    entered::Int
    "In a copy run ahead: the copy's steps run so far."
    clock::Float64
end

"""
    _Bound{W,T,R,B,M,P,H}

One workload model built for a chip, with everything the manager keeps for it: its *Streams*
and *Entries*, what each *Stream* does at its end, its buffers, the state of each *Entry*'s
current *Quantum*, the account of progress, the model's own report, its routes to the power
models, and its history.
"""
struct _Bound{W<:AbstractWorkloadModel,T,R,B,M,P<:Tuple,H<:NamedTuple}
    "The workload model, built for its *Entries*."
    workload::W
    "Its *Streams*' names, in the order it numbers them."
    streams::Vector{Symbol}
    "Each *Entry*'s *Stream*, by its number in `streams`."
    stream::Vector{Int}
    "Each *Entry*'s clock domain code, `0` for none."
    clock::Vector{Int}
    "Each *Entry*'s nominal frequency, in Hz; `NaN` where it is not known."
    nominal::Vector{Float64}
    "What each *Stream* does at its end: `:restart`, `:restart_together`, `:hold` or `:idle`."
    at_end::Vector{Symbol}
    "Each *Stream*'s idle value."
    idle::Vector{T}
    "What its *Entries* wait for: `link`, and the barriers of its *Quanta*."
    waits::_Waits{B}
    "Whether any of its *Entries* may wait for another: `link`ed, under `:restart_together`, or
    held back by a barrier its model's *Quanta* may carry (see [`barrier_type`](@ref))."
    coupled::Bool
    "Each *Entry*'s current values."
    out::Vector{T}
    "Each *Entry*'s steps still held."
    held::Vector{Int}
    "Whether each *Entry*'s values changed at the latest call, for delivery."
    fresh::Vector{Bool}
    "Whether each *Entry* is written in the call under way."
    writing::Vector{Bool}
    "How many times each *Entry* has reached its end."
    ended::Vector{Int}
    "Each *Entry*'s repetition of its *Stream*'s sequence, from 1."
    repetition::Vector{Int}
    "Each *Entry*'s frequency, in Hz, gathered at each call."
    frequency::Vector{Float64}
    "Each *Entry*'s current *Quantum*'s value, or the last one's."
    value::Vector{T}
    "Each *Entry*'s current *Quantum*'s requirement."
    kind::Vector{R}
    "What is left of each *Entry*'s current *Quantum*, as the steps it takes at `pace`: `left`
    times `pace` in its requirement's unit."
    left::Vector{Float64}
    "Whether each *Entry* has a current *Quantum*."
    live::Vector{Bool}
    "Whether each *Entry*'s sequence has ended and it holds what its `at_end` gives."
    over::Vector{Bool}
    "Whether time has passed in each *Entry*'s current repetition, running or waiting: a
    repetition that ends where it started took none."
    had::Vector{Bool}
    "Whether each *Entry* waits: for what its next *Quantum* waits for, or to restart together."
    waiting::Vector{Bool}
    "The *Quanta* each *Entry* has served since the start."
    served::Vector{Int}
    "The service a step gave each *Entry*'s current *Quantum* when `left` was last counted, in
    its requirement's unit: `1` as drawn, `left` then being its amount."
    pace::Vector{Float64}
    "The time, in steps, each *Entry*'s next *Quantum* end is moved by: what the snap moved
    earlier ends by, within the Quantum boundary snap."
    carry::Vector{Float64}
    "The fraction of the step under way each *Entry* has filled."
    filled::Vector{Float64}
    "Where in the step under way each *Entry*'s sequence ended, as a fraction of it; `-1` for
    none."
    ended_at::Vector{Float64}
    "Each *Entry*'s progress in its current event: the time, in s, its work would take at its
    nominal frequency."
    progress::Vector{Float64}
    "Each *Entry*'s progress in the same time at its nominal frequency: the time, in s, it was
    served."
    nominal_progress::Vector{Float64}
    "Who wrote each *Entry*'s values in its current event: `:run`, `:hold`, `:idle` or `:wait`."
    state::Vector{Symbol}
    "Each *Entry*'s row of the history still open, holding until it is written again; `0` for none."
    open_row::Vector{Int}
    "The model's own report, or `nothing`."
    report::M
    "Its routes, one per power model, in the order of the chip's power models."
    routes::P
    "Its history, one row per (event, *Entry*)."
    history::H
    "The *Quanta* its *Entries* were given, kept where its history is recorded."
    given::_Given{T,R,B}
    "Its *Entries* that hold the *Long-run average* of a sequence repeating many times a step."
    averaging::_Averaging{T}
end

"""
    ChipWorkload

The workloads of a chip, set up by [`workload`](@ref) for one chip's power: each workload
model built for its *Entries*, the state of each *Entry*'s current *Quantum*, the routes from
*Entries* to the power models' dynamic *Channels*, the buffers, the account of progress and the
history, held together so that they stay consistent with each other. Advance it with
[`next_input!`](@ref), which allocates nothing where no history is recorded, and read
[`activity_values`](@ref) for [`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!),
[`report`](@ref) and [`history`](@ref).

Note that the values are buffers it holds: they change at the next call, and one
`ChipWorkload` is not used from two threads at once.
"""
mutable struct ChipWorkload{B<:Tuple,V<:Tuple}
    "The workloads, each built for its *Entries*, with what the manager keeps for it."
    const bound::B
    "Each power model's dynamic *Channels*' *Activity* values, in the order of the models."
    const values::V
    "Each power model's dynamic *Channels*' voltage domain codes, `0` for none."
    const channel_voltage::Vector{Vector{Int}}
    "Each power model's dynamic *Channels*' clock domain codes, `0` for none."
    const channel_clock::Vector{Vector{Int}}
    "Whether a history is recorded."
    const record::Bool
    "When the run ends: `:first`, `:last`, `:limit`, or a number of repetitions."
    const until::Union{Symbol,Int}
    "The Quantum boundary snap: how near a step boundary a *Quantum*'s end is read as on it, as
    a fraction of a step."
    const quantum_boundary_snap::Float64
    "The steps run since the start."
    now::Int
    "The calls since the start."
    events::Int
    "Whether the run ends at the next call: its deciding end fell inside the step just given."
    closing::Bool
end

function Base.show(io::IO, wl::ChipWorkload)
    entries = sum(b -> length(b.stream), wl.bound; init=0)
    streams = sum(b -> length(b.streams), wl.bound; init=0)
    n = length(wl.bound)
    print(io, "ChipWorkload: ", n, " workload", n == 1 ? "" : "s", ", ")
    print(io, streams, " Stream", streams == 1 ? "" : "s", ", ", entries, " Entr")
    print(io, entries == 1 ? "y" : "ies")
    return nothing
end

"""
    activity_values(wl::ChipWorkload) -> Tuple

Return the *Activity* values of each power model's dynamic *Channels*, as
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) takes them: one vector per model,
in the order of the chip's power models. They are buffers `wl` holds, rewritten by each
[`next_input!`](@ref): read them; do not modify them.
"""
activity_values(wl::ChipWorkload) = wl.values

"""
    report(wl::ChipWorkload) -> Tuple

Return each workload's live account, in the order [`workload`](@ref) was given them, as the
latest [`next_input!`](@ref) left it and readable while the run goes on: a `NamedTuple` with,
for each *Entry*, the work of its current event,

- **`progress`**, the time, in s, the work done would take at its nominal frequency: a
  *Quantum* of [`Cycles`](@ref) served for `τ` seconds at `F` counts `τ F / F_nominal`, one of
  [`Seconds`](@ref) counts `τ` at any frequency;
- **`nominal_progress`**, the progress the same time would make at its nominal frequency: the
  time, in s, its *Quanta* were served;

and **`model`**, the workload model's own report, or `nothing` where it keeps none. Read them;
do not modify them.
"""
function report(wl::ChipWorkload)
    return map(b -> (; b.progress, b.nominal_progress, model=b.report), wl.bound)
end

"""
    history(wl::ChipWorkload) -> Tuple

Return each workload's history, in the order [`workload`](@ref) was given them: a
`NamedTuple` of `Vector`s, one row per (event, *Entry*), with the columns

- **`event`**, the number of the call that wrote the row, from 1, and **`entry`**, the *Entry*'s
  number in its workload, whose *Stream* and clock [`entries`](@ref) gives;
- **`state`**, what the values are: `:run`, the model's *Quanta*; `:hold` or `:idle`, its last
  value or its idle value after its *Stream*'s end, as `at_end` says; `:wait`, its idle value
  while it waits for other *Entries*, or to start again with them;
- **`repetition`**, the repetition of the *Stream*'s sequence the row starts in, from 1;
- **`start`**, the step its values start at, from 0, and **`steps_held`**, the steps they hold;
- **`progress`** and **`nominal_progress`**, the event's work, as [`report`](@ref) gives it;
- one column per field of the values.

**Each *Entry*'s rows cover every step run, one after the other, with no gap:** a row starts
where the one before it ends, from step 0 to the current step. A row holding until the *Entry*
is written again grows with the run, and ends where the run ends. Empty where `wl` was built
with `record=false`. A `NamedTuple` of `Vector`s is a table to any package reading Tables.jl
tables, such as `DataFrame(history(wl)[1])`. Read it; do not modify it.
"""
history(wl::ChipWorkload) = map(b -> b.history, wl.bound)

"""
    entries(wl::ChipWorkload) -> Tuple

Return what each workload's *Entries* are, in the order [`workload`](@ref) was given them: a
`NamedTuple` of `Vector`s, one row per *Entry*, in the order [`history`](@ref) numbers them,
with the columns **`stream`**, its *Stream*'s name, **`clock`**, its clock domain code, `0` for
none, and **`nominal_frequency`**, in Hz, `NaN` where it is not known. A table, as the history
is. Read it; do not modify it.
"""
function entries(wl::ChipWorkload)
    return map(
        b -> (;
            stream=b.streams[b.stream],
            clock=copy(b.clock),
            nominal_frequency=copy(b.nominal),
        ),
        wl.bound,
    )
end

"""
    _each_bound(f, bound::Tuple) -> Nothing

Call `f(b)` for each of `bound`, unrolled so that each call is to a workload of a known type.
"""
_each_bound(f, ::Tuple{}) = nothing
function _each_bound(f, bound::Tuple)
    f(first(bound))
    return _each_bound(f, Base.tail(bound))
end

"""
    _fan_out!(values::Tuple, routes::Tuple, b::_Bound, wl::ChipWorkload, V, F, j) -> Nothing

Write, for each power model in turn, the values of `b`'s *Entries* written at the latest call
into the model's dynamic *Channels* they feed, each through its route's delivery at the
*Channel*'s own voltage and frequency; `j` numbers the models, from 1.
"""
_fan_out!(::Tuple{}, ::Tuple{}, b, wl, V, F, j) = nothing
function _fan_out!(values::Tuple, routes::Tuple, b, wl, V, F, j)
    a, route = first(values), first(routes)
    voltage, clock = wl.channel_voltage[j], wl.channel_clock[j]
    for (e, c) in zip(route.entries, route.channels)
        b.fresh[e] || continue
        v = iszero(voltage[c]) ? 0.0 : Float64(V[voltage[c]])
        f = iszero(clock[c]) ? 0.0 : Float64(F[clock[c]])
        a[c] = route.deliver(b.out[e], v, f)
    end
    return _fan_out!(Base.tail(values), Base.tail(routes), b, wl, V, F, j + 1)
end

"""
    _record!(b::_Bound, wl::ChipWorkload) -> Nothing

Add a row to `b`'s history for each of its *Entries* written in the call under way, closing the
row it held open; a row whose values hold until the *Entry* is written again is left open, to
grow with the run.
"""
function _record!(b::_Bound, wl::ChipWorkload)
    h = b.history
    for e in eachindex(b.writing)
        b.writing[e] || continue
        push!(h.event, wl.events)
        push!(h.entry, e)
        push!(h.state, b.state[e])
        push!(h.repetition, b.repetition[e])
        push!(h.start, wl.now)
        open = b.held[e] >= _FOREVER
        push!(h.steps_held, open ? 0 : b.held[e])
        push!(h.progress, b.progress[e])
        push!(h.nominal_progress, b.nominal_progress[e])
        _record_values!(h, b.out[e])
        b.open_row[e] = open ? length(h.entry) : 0
    end
    return nothing
end

"""
    _grow_open!(bound::Tuple, n::Int) -> Nothing

Add the `n` steps about to run to every row held open.
"""
_grow_open!(::Tuple{}, n::Int) = nothing
function _grow_open!(bound::Tuple, n::Int)
    b = first(bound)
    for r in b.open_row
        r > 0 && (b.history.steps_held[r] += n)
    end
    return _grow_open!(Base.tail(bound), n)
end

"""
    _record_values!(h::NamedTuple, x) -> Nothing

Add `x`'s fields to the columns of `h` of the same names.
"""
@generated function _record_values!(h::NamedTuple, x)
    pushes = [:(push!(h.$(name), x.$(name))) for name in fieldnames(x)]
    return quote
        $(pushes...)
        return nothing
    end
end

# One call per event, not per step: only the Entries whose values ran out are written, and the
# call returns the fewest steps any Entry still holds. A hold never passes `steps_left`, the end
# of the control interval, and its work is taken off when it is written; so each interval starts
# by serving every Entry again at its new frequency, with no check of what changed. Holds taken
# back only where `F` changed would pay only for intervals a few steps long. See
# `docs/src/workload/structure.md`.

"""
    next_input!(wl::ChipWorkload, F, V, steps_left, dt) -> Int

Write the next *Activity* values of every *Entry* whose values have run out, deliver them to
the power models' dynamic *Channels*, and return the number of steps until the first values
run out: the steps the simulation runs before calling again.

- **`F`** holds each clock domain's frequency, in Hz, and **`V`** each voltage domain's
  voltage, in V, by code, as [`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!)
  takes them.
- **`steps_left`**, at least `1`, is the number of steps to the next instant at which `F` or
  `V` may change, or to the end of the run; the steps returned are never more.
- **`dt`** is the length of a step, in s.

**Each step's values are the mix of the *Quanta* served in it**, each weighted by its time in
the step, through [`combine_activities`](@ref CalvanaEngine.Power.combine_activities) at the
*Entry*'s frequency. A *Quantum* is served at its *Entry*'s frequency, and what is left of it is served at the new
frequency after a control instant. A *Quantum*'s end within the `quantum_boundary_snap` of a
step boundary (see [`workload`](@ref)) is read as on it, and the time this moves it by is
carried to the *Entry*'s next *Quantum*, so the error never accumulates.

**At its end**, an *Entry* does what its `at_end` says, from the moment its sequence ends,
inside the step if it ends there: it starts again, holds its last values, holds its idle
value, or holds its idle value until its workload's `:restart_together` *Streams* have all
ended and start again at once. **An *Entry* waiting** for what its next *Quantum* waits for (see
[`Quantum`](@ref)), or for its `link`ed *Entries*, holds its idle value, and starts at the
moment the last is met.

Returns `0` when the run ends, as `until` says: at the first *Stream*'s end, once every *Stream*
has reached its end, once each has a number of times, or never. A *Stream* that is not started
again has reached every number of ends once it ends. **A repetition that takes no time**, all
its *Quanta* of length zero, is not started again, under `:restart` or `:restart_together`: as the
limit of ever shorter repetitions, it has made all of them at that instant. **A sequence that
repeats in less than the `quantum_boundary_snap` of a step**, or than the few units in the last
place at a snap of `0`, is not served repetition by repetition: its *Entry* holds the long-run
average of its *Quanta* and of the idle value of its waits, each by its time, makes the
progress of that many repetitions, and counts their ends as time passes, the end `until` asks
for falling in the step its time comes in. It is served again when its frequency or `dt`
changes, from the start of its sequence. The run ends with the step
the deciding end falls in, or before it where the end falls at its start; the history then
ends there too, no row holding past it.

Records a history row for each *Entry* written, where `wl` records one; allocates nothing
otherwise.

# Errors

Throws `ArgumentError` where *Entries* wait for each other with none able to go on, naming
them.
"""
function next_input!(wl::ChipWorkload, F, V, steps_left::Integer, dt::Real)
    if wl.closing
        _close_history!(wl)
        return 0
    end
    wl.events += 1
    start = (; reached=false, any_at_start=false, all_at_start=true)
    ends = _call!(wl.bound, wl, F, V, Int(steps_left), Float64(dt), start)
    if _finished(wl)
        # The deciding end is the first under :first, the last of those this call saw otherwise.
        if wl.until === :first ? ends.any_at_start : ends.all_at_start
            wl.closing = true
            _close_history!(wl)
            return 0
        end
        wl.closing = true
    end
    n = _shortest(wl.bound, Int(steps_left))
    _spend!(wl.bound, n)
    wl.record && _grow_open!(wl.bound, n)
    wl.now += n
    return n
end

"""
    _close_history!(wl::ChipWorkload) -> Nothing

End every workload's history at the run's end: drop the rows that start at it, and cut those
that run past it to it.
"""
function _close_history!(wl::ChipWorkload)
    wl.record || return nothing
    _each_bound(wl.bound) do b
        h = b.history
        keep = [r for r in eachindex(h.start) if h.start[r] < wl.now]
        length(keep) == length(h.start) || foreach(column -> keepat!(column, keep), h)
        for r in eachindex(h.start)
            h.steps_held[r] = min(h.steps_held[r], wl.now - h.start[r])
        end
        fill!(b.open_row, 0)
        return nothing
    end
    return nothing
end

"""
    _finished(wl::ChipWorkload) -> Bool

Return whether the run has reached the end `wl`'s `until` says.
"""
function _finished(wl::ChipWorkload)
    until = wl.until
    until === :limit && return false
    times = until === :first || until === :last ? 1 : until
    until === :first && return _most_ends(wl.bound, 0) >= 1
    return _fewest_ends(wl.bound, typemax(Int)) >= times
end

"""
    _fewest_ends(bound::Tuple, n::Int) -> Int

Return the fewest times any *Entry* of `bound` has reached its end, and at most `n`.
"""
_fewest_ends(::Tuple{}, n::Int) = n
function _fewest_ends(bound::Tuple, n::Int)
    return _fewest_ends(Base.tail(bound), min(n, minimum(first(bound).ended)))
end

"""
    _most_ends(bound::Tuple, n::Int) -> Int

Return the most times any *Entry* of `bound` has reached its end, and at least `n`.
"""
_most_ends(::Tuple{}, n::Int) = n
function _most_ends(bound::Tuple, n::Int)
    return _most_ends(Base.tail(bound), max(n, maximum(first(bound).ended)))
end

"""
    _call!(bound, wl::ChipWorkload, F, V, steps_left::Int, dt::Float64, ends) -> NamedTuple

Step each workload of `bound` whose *Entries* include one whose values have run out, deliver
what changed and record it; return `ends`, `(; reached, any_at_start, all_at_start)`,
updated: whether a *Stream* reached its end at this call, and whether any, and every one, that
did reached it at the start of the step. `bound` is a `Tuple` of them, walked unrolled, or one.
"""
_call!(::Tuple{}, wl::ChipWorkload, F, V, steps_left, dt, ends) = ends
function _call!(bound::Tuple, wl::ChipWorkload, F, V, steps_left, dt, ends)
    ends = _call!(first(bound), wl, F, V, steps_left, dt, ends)
    return _call!(Base.tail(bound), wl, F, V, steps_left, dt, ends)
end
function _call!(b::_Bound, wl::ChipWorkload, F, V, steps_left, dt, ends)
    if !any(iszero, b.held)
        fill!(b.fresh, false)
        return ends
    end
    for e in eachindex(b.held)
        b.frequency[e] = iszero(b.clock[e]) ? 0.0 : Float64(F[b.clock[e]])
    end
    _step!(b, wl, steps_left, dt)
    for e in eachindex(b.ended_at)
        b.ended_at[e] < 0 && continue
        at_start = iszero(b.ended_at[e])
        ends = (;
            reached=true,
            any_at_start=ends.any_at_start | at_start,
            all_at_start=ends.all_at_start & at_start,
        )
    end
    wl.record && _record!(b, wl)
    _fan_out!(wl.values, b.routes, b, wl, V, F, 1)
    return ends
end

"""
    _shortest(bound::Tuple, n::Int) -> Int

Return the fewest steps any *Entry* of `bound` still holds, and at most `n`.
"""
_shortest(::Tuple{}, n::Int) = n
function _shortest(bound::Tuple, n::Int)
    return _shortest(Base.tail(bound), min(n, minimum(first(bound).held)))
end

"""
    _spend!(bound::Tuple, n::Int) -> Nothing

Take `n` steps off every *Entry*'s steps still held.
"""
_spend!(::Tuple{}, n::Int) = nothing
function _spend!(bound::Tuple, n::Int)
    first(bound).held .-= n
    return _spend!(Base.tail(bound), n)
end

"""
    reset!(wl::ChipWorkload) -> wl

Restart every workload of `wl` from its beginning, rewinding each of its *Entries*, clear its
history and its repetitions, and return it; the next [`next_input!`](@ref) writes every
*Entry*. Allocates nothing.
"""
function reset!(wl::ChipWorkload)
    _each_bound(wl.bound) do b
        for e in eachindex(b.held)
            rewind!(b.workload, e)
        end
        fill!(b.held, 0)
        fill!(b.ended, 0)
        fill!(b.repetition, 1)
        fill!(b.live, false)
        fill!(b.over, false)
        fill!(b.had, false)
        fill!(b.waiting, false)
        fill!(b.served, 0)
        fill!(b.pace, 1.0)
        fill!(b.carry, 0.0)
        a = b.averaging
        fill!(a.on, false)
        fill!(a.from, -1.0)
        fill!(a.skip, 0)
        fill!(a.backoff, 1)
        a.count = a.entered = 0
        fill!(b.open_row, 0)
        foreach(empty!, b.history)
        foreach(empty!, b.given.values)
        foreach(empty!, b.given.requirements)
        foreach(empty!, b.given.afters)
        fill!(b.waits.pending, false)
        fill!(b.waits.done, 0)
        return nothing
    end
    wl.now, wl.events, wl.closing = 0, 0, false
    return wl
end

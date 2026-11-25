# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _Route

Where one workload's *Entries* go among one power model's dynamic *Channels*: entry `j` sends
*Entry* `entries[j]`'s value to the model's *Channel* `channels[j]`, as it is.
"""
struct _Route
    "The workload's *Entries*, one per *Channel* fed."
    entries::Vector{Int}
    "The power model's dynamic *Channels*, numbered within the model, from 1."
    channels::Vector{Int}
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
struct _Given{T,R,B}
    "Whether its workload's history is recorded, and with it the *Quanta* given."
    record::Bool
    "Each *Entry*'s *Quanta*'s values, as given."
    values::Vector{Vector{T}}
    "Each *Entry*'s *Quanta*'s requirements, as given."
    requirements::Vector{Vector{R}}
    "Each *Entry*'s *Quanta*'s barriers, as given."
    afters::Vector{Vector{B}}
end

"""
    _Waits{B}

What a workload's *Entries* wait for, read only where they may wait: each *Stream*'s
*Entries*, those that are `link`ed, and each *Entry*'s next *Quantum* drawn and held back by
its barrier, with the *Quanta* each has served in its current repetition.
"""
struct _Waits{B}
    "Each sequence's *Entries*, those reading it, for any *Stream*."
    members::Vector{Vector{Int}}
    "The *Entries* of each *Stream* that wait for each other, `link`ed; empty where they do not."
    linked::Vector{Vector{Int}}
    "Whether each *Entry* has drawn its next *Quantum*, which waits for its barrier to start."
    pending::Vector{Bool}
    "The barrier of each *Entry*'s *Quantum* pending."
    after::Vector{B}
    "The *Quanta* each *Entry* has served in its sequence's current repetition."
    done::Vector{Int}
end

"""
    _Bound{W,T,R,B,M,P,H}

One workload model built for a chip, with everything the manager keeps for it: its *Streams*
and *Entries*, what each *Stream* does at its end, its buffers, the state of each *Entry*'s
current *Quantum*, the account of progress, the model's own report, its routes to the power
models, and its history.
"""
mutable struct _Bound{W<:AbstractWorkloadModel,T,R,B,M,P<:Tuple,H<:NamedTuple}
    # Mutable, though no field is ever replaced, so that each is one reference. The manager
    # holds its workloads in a tuple and walks it at every call, and an immutable struct of
    # this many fields stored there is copied whole on the way: measured, about 15
    # instructions a field, and a steady event fell from 2,331 to 1,675 instructions a call
    # once this was made a reference.
    "The workload model, built for its *Entries*."
    const workload::W
    "Its *Streams*' codes, in the order it numbers them."
    const streams::Vector{Int}
    "Each *Entry*'s *Stream*, by its number in `streams`."
    const stream::Vector{Int}
    "Each *Entry*'s clock domain code."
    const clock::Vector{Int}
    "Each *Entry*'s nominal frequency, in Hz; `NaN` where it is not known."
    const nominal::Vector{Float64}
    "What each *Stream* does at its end: `:restart`, `:restart_together`, `:hold` or `:idle`."
    const at_end::Vector{Symbol}
    "The ends of each *Stream* the run waits for; `0` where it does not count ends."
    const goal::Int
    "Each *Stream*'s idle value."
    const idle::Vector{T}
    "What its *Entries* wait for: `link`, and the barriers of its *Quanta*."
    const waits::_Waits{B}
    "Whether any of its *Entries* may wait for another: `link`ed, under `:restart_together`, or
    held back by a barrier its model's *Quanta* may carry (see [`barrier_type`](@ref))."
    const coupled::Bool
    "Each *Entry*'s current values."
    const out::Vector{T}
    "Each *Entry*'s steps still held."
    const held::Vector{Int}
    "Whether each *Entry*'s values changed at the latest call, for delivery."
    const fresh::Vector{Bool}
    "Whether each *Entry* is written in the call under way."
    const writing::Vector{Bool}
    "How many times each *Entry* has reached its end."
    const ended::Vector{Int}
    "Each *Entry*'s repetition of its *Stream*'s sequence, from 1."
    const repetition::Vector{Int}
    """
    The repetition each *Entry*'s values start in, in the call under way: the one in force at
    the step's start, or the next where an end falls exactly there.
    """
    const row_repetition::Vector{Int}
    "Each *Entry*'s frequency, in Hz, gathered at each call."
    const frequency::Vector{Float64}
    "Each *Entry*'s current *Quantum*'s value, or the last one's."
    const value::Vector{T}
    "Each *Entry*'s current *Quantum*'s requirement."
    const kind::Vector{R}
    "What is left of each *Entry*'s current *Quantum*, as the steps it takes at `pace`: `left`
    times `pace` in its requirement's unit."
    const left::Vector{Float64}
    "Whether each *Entry* has a current *Quantum*."
    const live::Vector{Bool}
    "Whether each *Entry*'s sequence has ended and it holds what its `at_end` gives."
    const over::Vector{Bool}
    "Whether time has passed in each *Entry*'s current repetition, running or waiting: a
    repetition that ends where it started took none."
    const had::Vector{Bool}
    "Whether each *Entry* waits: for what its next *Quantum* waits for, or to restart together."
    const waiting::Vector{Bool}
    "The *Quanta* each *Entry* has served since the start."
    const served::Vector{Int}
    "The service a step gave each *Entry*'s current *Quantum* when `left` was last counted, in
    its requirement's unit: `1` as drawn, `left` then being its amount."
    const pace::Vector{Float64}
    "The fraction of the step under way each *Entry* has filled."
    const filled::Vector{Float64}
    "Where in the step under way each *Entry* made the end that reached the number of ends the
    run waits for, its first end under `:first` and `:last`, as a fraction of the step; `-1`
    for none."
    const ended_at::Vector{Float64}
    "Where in the step under way each *Entry*'s sequence last ended, as a fraction of the step;
    `-1` for none."
    const last_end::Vector{Float64}
    "Each *Entry*'s progress in its current event: the time, in s, its work would take at its
    nominal frequency."
    const progress::Vector{Float64}
    "Each *Entry*'s progress in the same time at its nominal frequency: the time, in s, it was
    served."
    const nominal_progress::Vector{Float64}
    "Who wrote each *Entry*'s values in its current event: `:run`, `:hold`, `:idle` or `:wait`."
    const state::Vector{Symbol}
    "Each *Entry*'s row of the history still open, holding until it is written again; `0` for none."
    const open_row::Vector{Int}
    "The model's own report, or `nothing`."
    const report::M
    "Its routes, one per power model, in the order of the chip's power models."
    const routes::P
    "Its history, one row per (event, *Entry*)."
    const history::H
    "The *Quanta* its *Entries* were given, kept where its history is recorded."
    const given::_Given{T,R,B}
end

"""
    ChipWorkload

The workloads of a chip, set up by [`build_workload`](@ref) for one chip's power: each workload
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
    "Whether a history is recorded."
    const record::Bool
    "When the workloads end: `:first`, `:last`, `:limit`, or a number of repetitions."
    const until::Union{Symbol,Int}
    """
    The `CompiledChip` it was built for, compared by identity, or `nothing` for one `dry_run`
    built without a chip; it carries no data.
    """
    const chip::Union{Nothing,CompiledChip}
    "The steps run since the start."
    now::Int
    "The calls since the start."
    events::Int
    "Whether the workloads end at the next call: their deciding end fell in the step given."
    closing::Bool
end

function Base.show(io::IO, wl_manager::ChipWorkload)
    entries = sum(b -> length(b.stream), wl_manager.bound; init=0)
    streams = sum(b -> length(b.streams), wl_manager.bound; init=0)
    n = length(wl_manager.bound)
    print(io, "ChipWorkload: ", n, " workload", n == 1 ? "" : "s", ", ")
    print(io, streams, " Stream", streams == 1 ? "" : "s", ", ", entries, " Entr")
    print(io, entries == 1 ? "y" : "ies")
    return nothing
end

"""
    activity_values(wl_manager::ChipWorkload) -> Tuple

Return the *Activity* values of each power model's dynamic *Channels*, as
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) takes them: one vector per model,
in the order of the chip's power models. They are buffers `wl_manager` holds, rewritten by
each [`next_input!`](@ref): read them; do not modify them.
"""
activity_values(wl_manager::ChipWorkload) = wl_manager.values

"""
    report(wl_manager::ChipWorkload) -> Tuple

Return each workload's live account, in the order [`build_workload`](@ref) was given them, as the
latest [`next_input!`](@ref) left it and readable while the run goes on: a `NamedTuple` with,
for each *Entry*, the work of its current event,

- **`progress`**, the time, in s, the work done would take at its nominal frequency: a
  *Quantum* of [`Cycles`](@ref) served for `τ` seconds at `F` counts `τ F / F_nominal`, one of
  [`Seconds`](@ref) counts `τ` at any frequency. Where the *Entry*'s nominal frequency is not
  known, a *Quantum* of `Cycles` counts `NaN`, `Seconds` still `τ`, and a kind of one's own
  what its [`service_rate`](@ref) gives at a nominal frequency of `NaN`;
- **`nominal_progress`**, the progress the same time would make at its nominal frequency: the
  time, in s, its *Quanta* were served;

and **`model`**, the workload model's own report, or `nothing` where it keeps none. Read them;
do not modify them.
"""
function report(wl_manager::ChipWorkload)
    return map(b -> (; b.progress, b.nominal_progress, model=b.report), wl_manager.bound)
end

"""
    history(wl_manager::ChipWorkload) -> Tuple

Return each workload's history, in the order [`build_workload`](@ref) was given them: a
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
is written again grows as the workloads run, and ends where they end. Empty where `wl_manager`
was built with `record=false`. A `NamedTuple` of `Vector`s is a table to any package reading
Tables.jl tables, such as `DataFrame(history(wl_manager)[1])`. Read it; do not modify it.
"""
history(wl_manager::ChipWorkload) = map(b -> b.history, wl_manager.bound)

"""
    entries(wl_manager::ChipWorkload) -> Tuple

Return what each workload's *Entries* are, in the order [`build_workload`](@ref) was given them: a
`NamedTuple` of `Vector`s, one row per *Entry*, in the order [`history`](@ref) numbers them,
with the columns **`stream`**, its *Stream*'s code, **`clock`**, its clock domain code, and
**`nominal_frequency`**, in Hz, `NaN` where it is not known. A table, as the history is. Read
it; do not modify it.
"""
function entries(wl_manager::ChipWorkload)
    return map(
        b -> (;
            stream=b.streams[b.stream],
            clock=copy(b.clock),
            nominal_frequency=copy(b.nominal),
        ),
        wl_manager.bound,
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
    _fan_out!(values::Tuple, routes::Tuple, b::_Bound) -> Nothing

Copy, for each power model in turn, the values of `b`'s *Entries* written at the latest call
into the model's dynamic *Channels* they feed.
"""
_fan_out!(::Tuple{}, ::Tuple{}, b) = nothing
function _fan_out!(values::Tuple, routes::Tuple, b)
    a, route = first(values), first(routes)
    for (e, c) in zip(route.entries, route.channels)
        b.fresh[e] || continue
        a[c] = b.out[e]
    end
    return _fan_out!(Base.tail(values), Base.tail(routes), b)
end

"""
    _deliver_idle!(values::Tuple, routes::Tuple, b::_Bound) -> Nothing

Write, for each power model in turn, to each dynamic *Channel* `b` feeds, the idle value of the
*Entry* feeding it.
"""
_deliver_idle!(::Tuple{}, ::Tuple{}, b) = nothing
function _deliver_idle!(values::Tuple, routes::Tuple, b)
    a, route = first(values), first(routes)
    for (e, c) in zip(route.entries, route.channels)
        a[c] = _idle(b, e)
    end
    return _deliver_idle!(Base.tail(values), Base.tail(routes), b)
end

"""
    _record!(b::_Bound, wl_manager::ChipWorkload) -> Nothing

Add a row to `b`'s history for each of its *Entries* written in the call under way, closing the
row it held open; a row whose values hold until the *Entry* is written again is left open, to
grow as the workloads run.
"""
function _record!(b::_Bound, wl_manager::ChipWorkload)
    h = b.history
    for e in eachindex(b.writing)
        b.writing[e] || continue
        push!(h.event, wl_manager.events)
        push!(h.entry, e)
        push!(h.state, b.state[e])
        push!(h.repetition, b.row_repetition[e])
        push!(h.start, wl_manager.now)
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
    next_input!(wl_manager::ChipWorkload, F, V, steps_left, dt) -> Int

Write the next *Activity* values of every *Entry* whose values have run out, deliver them to
the power models' dynamic *Channels*, and return the number of steps until the first values
run out: the steps the simulation runs before calling again.

- **`F`** holds each clock domain's frequency, in Hz, and **`V`** each voltage domain's
  voltage, in V, by code, as [`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!)
  takes them. The workloads the engine ships read `F` alone.
- **`steps_left`**, at least `1`, is the number of steps to the next instant at which `F` or
  `V` may change, or to the end of the run; the steps returned are never more.
- **`dt`** is the length of a step, in s.

**Each step's values are the mix of the *Quanta* served in it**, each weighted by its time in
the step, through [`combine_activities`](@ref CalvanaEngine.Power.combine_activities) at the
*Entry*'s frequency. A *Quantum* is served at its *Entry*'s frequency, and what is left of it is served at the new
frequency after a control instant. A *Quantum*'s end within a billionth of a step of a step
boundary, relative to the boundary's distance, is read as on it, so that floating-point rounding
does not cost a whole step: `0.043` s holds 43 steps of `0.001` s.

**At its end**, an *Entry* does what its `at_end` says, from the moment its sequence ends,
inside the step if it ends there: it starts again, holds its last values, holds its idle
value, or holds its idle value until its workload's `:restart_together` *Streams* have all
ended and start again at once. **An *Entry* waiting** for what its next *Quantum* waits for (see
[`Quantum`](@ref)), or for its `link`ed *Entries*, holds its idle value, and starts at the
moment the last is met.

Returns `0` once the workloads have ended, as `until` says: at the first *Stream*'s end, once every *Stream*
has reached its end, once each has a number of times, or never. A *Stream* that is not started
again has reached every number of ends once it ends. **A repetition that takes no time**, all
its *Quanta* of length zero, is not started again, under `:restart` or `:restart_together`: as the
limit of ever shorter repetitions, it has made all of them at that instant. They end with the step
the deciding end falls in, or before it where the end falls at its start; the history then
ends there too, no row holding past it.

Records a history row for each *Entry* written, where `wl_manager` records one; allocates
nothing otherwise.

# Errors

Throws `ArgumentError`:

- where *Entries* wait for each other with none able to go on, naming them;
- where a *Stream* repeats in less than Float64 can resolve in a step, `eps(1.0)` of it, about
  2.2e-16: such a repetition takes time, yet adding it to an instant of the step leaves the
  instant where it was, so it would end and start again there for ever. The message names the
  *Stream*, its frequency and `dt`.
"""
function next_input!(wl_manager::ChipWorkload, F, V, steps_left::Integer, dt::Real)
    # `V` is taken, and read by nothing, so that the call keeps its place for a workload that
    # reacts to the voltage: the simulation holds both and passes them alike.
    if wl_manager.closing
        _close_history!(wl_manager)
        return 0
    end
    wl_manager.events += 1
    start = (; reached=false, any_at_start=false, all_at_start=true)
    ends = _call!(wl_manager.bound, wl_manager, F, Int(steps_left), Float64(dt), start)
    if _finished(wl_manager)
        # The deciding end is the first under :first, the last of those this call saw otherwise.
        if wl_manager.until === :first ? ends.any_at_start : ends.all_at_start
            wl_manager.closing = true
            _close_history!(wl_manager)
            return 0
        end
        wl_manager.closing = true
    end
    n = _shortest(wl_manager.bound, Int(steps_left))
    _spend!(wl_manager.bound, n)
    wl_manager.record && _grow_open!(wl_manager.bound, n)
    wl_manager.now += n
    return n
end

"""
    _close_history!(wl_manager::ChipWorkload) -> Nothing

End every workload's history where the workloads end: drop the rows that start at it, and cut those
that run past it to it.
"""
function _close_history!(wl_manager::ChipWorkload)
    wl_manager.record || return nothing
    _each_bound(wl_manager.bound) do b
        h = b.history
        keep = [r for r in eachindex(h.start) if h.start[r] < wl_manager.now]
        length(keep) == length(h.start) || foreach(column -> keepat!(column, keep), h)
        for r in eachindex(h.start)
            h.steps_held[r] = min(h.steps_held[r], wl_manager.now - h.start[r])
        end
        fill!(b.open_row, 0)
        return nothing
    end
    return nothing
end

"""
    _finished(wl_manager::ChipWorkload) -> Bool

Return whether the workloads have reached the end `wl_manager`'s `until` says.
"""
function _finished(wl_manager::ChipWorkload)
    until = wl_manager.until
    until === :limit && return false
    times = until === :first || until === :last ? 1 : until
    until === :first && return _most_ends(wl_manager.bound, 0) >= 1
    return _fewest_ends(wl_manager.bound, typemax(Int)) >= times
end

"""
    _fewest_ends(bound::Tuple, n::Int) -> Int

Return the fewest times any *Entry* of `bound` has reached its end, and at most `n`. A
workload with no *Entry* holds nothing back.
"""
_fewest_ends(::Tuple{}, n::Int) = n
function _fewest_ends(bound::Tuple, n::Int)
    return _fewest_ends(Base.tail(bound), minimum(first(bound).ended; init=n))
end

"""
    _most_ends(bound::Tuple, n::Int) -> Int

Return the most times any *Entry* of `bound` has reached its end, and at least `n`. A
workload with no *Entry* adds none.
"""
_most_ends(::Tuple{}, n::Int) = n
function _most_ends(bound::Tuple, n::Int)
    return _most_ends(Base.tail(bound), maximum(first(bound).ended; init=n))
end

"""
    _call!(bound, wl_manager::ChipWorkload, F, steps_left::Int, dt::Float64, ends)
        -> NamedTuple

Step each workload of `bound` whose *Entries* include one whose values have run out, deliver
what changed and record it; return `ends`, `(; reached, any_at_start, all_at_start)`,
updated: whether a *Stream* reached the number of ends the run waits for at this call, and
whether any, and every one, that did reached it at the start of the step. `bound` is a `Tuple` of them, walked unrolled, or one.
"""
_call!(::Tuple{}, wl_manager::ChipWorkload, F, steps_left, dt, ends) = ends
function _call!(bound::Tuple, wl_manager::ChipWorkload, F, steps_left, dt, ends)
    ends = _call!(first(bound), wl_manager, F, steps_left, dt, ends)
    return _call!(Base.tail(bound), wl_manager, F, steps_left, dt, ends)
end
function _call!(b::_Bound, wl_manager::ChipWorkload, F, steps_left, dt, ends)
    if !any(iszero, b.held)
        fill!(b.fresh, false)
        return ends
    end
    for e in eachindex(b.held)
        b.frequency[e] = Float64(F[b.clock[e]])
    end
    _step!(b, wl_manager, steps_left, dt)
    for e in eachindex(b.ended_at)
        b.ended_at[e] < 0 && continue
        at_start = iszero(b.ended_at[e])
        ends = (;
            reached=true,
            any_at_start=ends.any_at_start | at_start,
            all_at_start=ends.all_at_start & at_start,
        )
    end
    wl_manager.record && _record!(b, wl_manager)
    _fan_out!(wl_manager.values, b.routes, b)
    return ends
end

"""
    _shortest(bound::Tuple, n::Int) -> Int

Return the fewest steps any *Entry* of `bound` still holds, and at most `n`. A workload with
no *Entry*, all its *Streams* on no clock domain, holds nothing back.
"""
_shortest(::Tuple{}, n::Int) = n
function _shortest(bound::Tuple, n::Int)
    return _shortest(Base.tail(bound), minimum(first(bound).held; init=n))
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
    reset!(wl_manager::ChipWorkload) -> wl_manager

Restart every workload of `wl_manager` from its beginning, rewinding each of its *Entries*,
clear its history and its repetitions, and return it; the next [`next_input!`](@ref) writes
every *Entry*. Each *Entry*'s values, and those its power models' *Channels* read, start
again as its *Stream*'s idle value, as when `wl_manager` was set up. Allocates nothing.
"""
function reset!(wl_manager::ChipWorkload)
    _each_bound(wl_manager.bound) do b
        for e in eachindex(b.held)
            rewind!(b.workload, e)
        end
        fill!(b.held, 0)
        fill!(b.ended, 0)
        fill!(b.repetition, 1)
        fill!(b.row_repetition, 1)
        fill!(b.live, false)
        fill!(b.over, false)
        fill!(b.had, false)
        fill!(b.waiting, false)
        fill!(b.served, 0)
        fill!(b.pace, 1.0)
        fill!(b.open_row, 0)
        foreach(empty!, b.history)
        foreach(empty!, b.given.values)
        foreach(empty!, b.given.requirements)
        foreach(empty!, b.given.afters)
        fill!(b.waits.pending, false)
        fill!(b.waits.done, 0)
        for e in eachindex(b.held)
            b.out[e] = b.value[e] = _idle(b, e)
        end
        _deliver_idle!(wl_manager.values, b.routes, b)
        return nothing
    end
    wl_manager.now, wl_manager.events, wl_manager.closing = 0, 0, false
    return wl_manager
end

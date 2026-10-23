# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _Same()

The delivery of a workload's values to a power model that reads them as they are.
"""
struct _Same end
(::_Same)(x, V, F) = x

"""
    _Nothing()

The delivery of any workload's values to a power model reading [`NoActivity`](@ref
CalvanaEngine.Power.NoActivity), which needs nothing of them.
"""
struct _Nothing end
(::_Nothing)(x, V, F) = NoActivity()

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

"""
    _Bound{W,T,R,P,H}

One workload built for a chip, with everything the manager keeps for it: its *Streams* and
*Entries*, its buffers, its report, its routes to the power models, and its history.
"""
struct _Bound{W<:AbstractWorkload,T,R<:AbstractWorkloadReport,P<:Tuple,H<:NamedTuple}
    "The workload, built for its *Entries*."
    workload::W
    "Its *Streams*' names, in the order it numbers them."
    streams::Vector{Symbol}
    "Each *Entry*'s *Stream*, by its number in `streams`."
    stream::Vector{Int}
    "Each *Entry*'s clock domain code, `0` for none."
    clock::Vector{Int}
    "Each *Entry*'s current values."
    out::Vector{T}
    "Each *Entry*'s steps still held."
    held::Vector{Int}
    "Whether each *Entry* was written at the latest call."
    fresh::Vector{Bool}
    "Each *Entry*'s frequency, in Hz, gathered at each call."
    frequency::Vector{Float64}
    "The workload's report."
    report::R
    "Its routes, one per power model, in the order of the chip's power models."
    routes::P
    "Its history, one row per (event, *Entry*)."
    history::H
end

"""
    ChipWorkload

The workloads of a chip, set up by [`workload`](@ref) for one chip's power: each workload
built for its *Entries*, their values, the routes from *Entries* to the power models' dynamic
*Channels*, the buffers, the reports and the history, held together so that they stay
consistent with each other. Advance it with [`next_input!`](@ref), which allocates nothing
where no history is recorded, and read [`activity_values`](@ref) for
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!), [`report`](@ref) and
[`history`](@ref).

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
    "The steps run since the start."
    now::Int
    "The calls that wrote values since the start."
    events::Int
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

Return each workload's report, in the order [`workload`](@ref) was given them: the live
reports, as the latest [`next_input!`](@ref) left them, readable while the run goes on. Read
them; do not modify them.
"""
report(wl::ChipWorkload) = map(b -> b.report, wl.bound)

"""
    history(wl::ChipWorkload) -> Tuple

Return each workload's history, in the order [`workload`](@ref) was given them: a
`NamedTuple` of `Vector`s, one row per (event, *Entry*), with the columns

- **`event`**, the number of the call that wrote the row, from 1;
- **`entry`**, the *Entry*'s number in its workload, and **`stream`** and **`clock`**, its *Stream*
  and clock domain code;
- **`start`**, the step its values start at, from 0, and **`steps_held`**, the steps they hold;
- **`progress`** and **`nominal_progress`**, the event's work in the workload's
  [`progress_unit`](@ref);
- one column per field of the values the workload writes.

Empty where `wl` was built with `record=false`. A `NamedTuple` of `Vector`s is a table to any
package reading Tables.jl tables, such as `DataFrame(history(wl)[1])`. Read it; do not modify
it.
"""
history(wl::ChipWorkload) = map(b -> b.history, wl.bound)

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

Add a row to `b`'s history for each of its *Entries* written at the latest call; an *Entry*
whose *Stream* has ended was given nothing, and has none.
"""
function _record!(b::_Bound, wl::ChipWorkload)
    h, done, nominal = b.history, progress(b.report), nominal_progress(b.report)
    for e in eachindex(b.fresh)
        (b.fresh[e] && b.held[e] > 0) || continue
        push!(h.event, wl.events)
        push!(h.entry, e)
        push!(h.stream, b.streams[b.stream[e]])
        push!(h.clock, b.clock[e])
        push!(h.start, wl.now)
        push!(h.steps_held, b.held[e])
        push!(h.progress, done[e])
        push!(h.nominal_progress, nominal[e])
        _record_values!(h, b.out[e])
    end
    return nothing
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

Returns `0` once a *Stream* of any workload has ended: the workloads run together while every
*Stream* runs. Records a history row for each *Entry* written, where `wl` records one; allocates
nothing otherwise.
"""
function next_input!(wl::ChipWorkload, F, V, steps_left::Integer, dt::Real)
    wl.events += 1
    _call!(wl.bound, wl, F, V, Int(steps_left), Float64(dt)) && return 0
    n = _shortest(wl.bound, Int(steps_left))
    _spend!(wl.bound, n)
    wl.now += n
    return n
end

"""
    _call!(bound, wl::ChipWorkload, F, V, steps_left::Int, dt::Float64) -> Bool

Call each workload of `bound` whose *Entries* include one whose values have run out, deliver
what it writes and record it; return whether a *Stream* has ended. `bound` is a `Tuple` of them,
walked unrolled, or one.
"""
_call!(::Tuple{}, wl, F, V, steps_left, dt) = false
function _call!(bound::Tuple, wl, F, V, steps_left, dt)
    ended = _call!(first(bound), wl, F, V, steps_left, dt)
    return _call!(Base.tail(bound), wl, F, V, steps_left, dt) | ended
end
function _call!(b::_Bound, wl, F, V, steps_left, dt)
    if !any(iszero, b.held)
        fill!(b.fresh, false)
        return false
    end
    for e in eachindex(b.held)
        b.fresh[e] = iszero(b.held[e])
        b.frequency[e] = iszero(b.clock[e]) ? 0.0 : Float64(F[b.clock[e]])
    end
    next_input!(b.workload, b.out, b.held, b.report, b.frequency, V, steps_left, dt)
    _fan_out!(wl.values, b.routes, b, wl, V, F, 1)
    wl.record && _record!(b, wl)
    return any(iszero, b.held)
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

Restart every workload of `wl` from its beginning, clear its history, and return it; the next
[`next_input!`](@ref) writes every *Entry*.
"""
function reset!(wl::ChipWorkload)
    _each_bound(wl.bound) do b
        reset!(b.workload)
        fill!(b.held, 0)
        foreach(empty!, b.history)
        return nothing
    end
    wl.now, wl.events = 0, 0
    return wl
end

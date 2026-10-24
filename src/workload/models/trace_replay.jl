# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TraceData(streams; idle=nothing, waits=nothing)

A trace, for any chip: for each *Stream*, a sequence of *Quanta*, each an *Activity* value and
how much it asks for. It is not itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds a [`TraceReplay`](@ref) from it for
one chip's *Entries*, which [`workload`](@ref) does for each trace it is given.

- **`streams`** holds each *Stream*'s sequence in one of two forms. As phases, each a duration
  in s and the values it holds, `[0.002 => a, 0.0005 => b, …]`, which last the same at any
  frequency. Or as *Quanta*, each a value and its requirement, `[a => Cycles(2e6), b =>
  Seconds(5e-4), …]`, whose [`Cycles`](@ref) last longer at a lower frequency. The phase
  `d => a` is the *Quantum* `a => Seconds(d)`.
- **A duration or an amount of `Inf`** holds its *Quantum* for ever; one of `0` is skipped.
- **`idle`**, a value of the trace's type, is what an *Entry* holds while it waits for the other
  *Entries* of its *Stream*; left out, the trace gives none.
- **`waits`**, what each *Entry*'s *Quanta* wait for, as [`wait_for`](@ref) gives it: for each
  *Entry*, in the order [`workload`](@ref) numbers them, one collection of pairs `k => c` per
  *Quantum* it starts, counted from the start of the run; left out, none.
  [`as_trace`](@ref) gives them for a run whose model has barriers of its own. They name
  *Entries*, so they hold as recorded only where the trace runs the same *Streams* on the same
  clock domains. Built for another number of *Entries*, the trace warns and is replayed
  without them.

A trace asking for anything but [`Seconds`](@ref) needs a nominal frequency for each *Entry*
(see [`workload`](@ref)).

# Errors

Throws `ArgumentError` where a *Stream* has no phase or *Quantum*, or a duration or an amount is
negative or `NaN`, naming the *Stream* and the phase; and, when built for a chip, where it is
given a number of *Streams* other than the trace's.

# Examples
A trace of one *Stream*, built for one *Entry*: its phases are its *Quanta*.
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: Cycles, TraceData, next_quantum!

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0005 => quiet]]);

julia> w = instantiate(trace, (; nstreams=1, stream=[1]));

julia> next_quantum!(w, 1, 2e9, [0.8])    # 2 ms of busy, whatever the frequency
CMOSActivity(1.0e-9, 0.0, 0.0) => CalvanaEngine.Workload.Seconds(0.002)

julia> closed = instantiate(TraceData([[busy => Cycles(2e6)]]), (; nstreams=1, stream=[1]));

julia> next_quantum!(closed, 1, 2e9, [0.8])    # 1 ms at 2 GHz, 2 ms at 1 GHz
CMOSActivity(1.0e-9, 0.0, 0.0) => Cycles(2.0e6)
```
"""
struct TraceData{S<:AbstractActivity,R<:AbstractRequirement}
    "Each *Stream*'s *Quanta*'s values."
    values::Vector{Vector{S}}
    "Each *Stream*'s *Quanta*'s requirements, of the kinds the trace asks for."
    requirements::Vector{Vector{R}}
    "What each *Entry*'s *Quanta* wait for, one list of pairs per *Quantum*; empty for none."
    waits::Vector{Vector{Vector{Pair{Int,Int}}}}
    "The value an *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
end

function TraceData(
    streams::AbstractVector{<:AbstractVector{<:Pair{<:Real,S}}}; idle=nothing, waits=nothing
) where {S<:AbstractActivity}
    for (l, phases) in enumerate(streams)
        isempty(phases) && throw(ArgumentError("Stream $(l) of the trace has no phase"))
        for (p, (duration, _)) in enumerate(phases)
            (isnan(duration) || duration < 0) && throw(
                ArgumentError(
                    "phase $(p) of Stream $(l) of the trace lasts $(duration) s; a duration " *
                    "is 0 or more, or Inf",
                ),
            )
        end
    end
    quanta = [
        [value => Seconds(duration) for (duration, value) in phases] for phases in streams
    ]
    return TraceData(quanta; idle, waits)
end

function TraceData(
    streams::AbstractVector{<:AbstractVector{<:Pair{S,<:AbstractRequirement}}};
    idle=nothing,
    waits=nothing,
) where {S<:AbstractActivity}
    for (l, quanta) in enumerate(streams)
        isempty(quanta) && throw(ArgumentError("Stream $(l) of the trace has no Quantum"))
        for (p, (_, requirement)) in enumerate(quanta)
            r = amount(requirement)
            (isnan(r) || r < 0) && throw(
                ArgumentError(
                    "Quantum $(p) of Stream $(l) of the trace asks for $(r); an amount is 0 " *
                    "or more, or Inf",
                ),
            )
        end
    end
    # The kinds the trace asks for, as one type: a trace of one kind carries no other.
    R = Union{unique(typeof(last(q)) for quanta in streams for q in quanta)...}
    return TraceData{S,R}(
        [S[first(q) for q in quanta] for quanta in streams],
        [R[last(q) for q in quanta] for quanta in streams],
        [
            [collect(Pair{Int,Int}, pairs) for pairs in entry] for
            entry in something(waits, ())
        ],
        idle,
    )
end

"""
    TraceReplay{S,R}

The workload model replaying a [`TraceData`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream* and the
*Quantum* it is at. Its *Quanta* are the trace's, its [`requirement_type`](@ref) `R` the kinds
the trace asks for. A trace of [`Seconds`](@ref) alone is open-loop: the frequencies and
voltages change nothing, and every *Entry* of a *Stream* replays the *Stream*'s sequence in the
same time. One with [`Cycles`](@ref) is closed-loop, each *Entry* replaying at its own clock.
Where the trace holds barriers, each *Entry*'s *Quanta* wait for them as [`wait_for`](@ref)
says.
"""
struct TraceReplay{S<:AbstractActivity,R<:AbstractRequirement} <: AbstractWorkloadModel
    "The trace."
    trace::TraceData{S,R}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "Each *Entry*'s next *Quantum*, by its number in its *Stream*; past the last once it has
    ended."
    phase::Vector{Int}
end

activity_type(::Union{TraceData{S},TraceReplay{S}}) where {S} = S
requirement_type(::TraceReplay{S,R}) where {S,R} = R
idle_activity(w::TraceData) = w.idle
idle_activity(w::TraceReplay) = w.trace.idle

function instantiate(w::TraceData{S,R}, setup) where {S,R}
    streams = length(w.values)
    setup.nstreams == streams || throw(
        ArgumentError(
            "the trace has $(streams) Stream$(streams == 1 ? "" : "s") and is given " *
            "$(setup.nstreams) to run; pair it with as many Streams as it has",
        ),
    )
    n = length(setup.stream)
    trace = w
    if !isempty(w.waits) && length(w.waits) != n
        # Barriers name Entries: on another number of them, some would name an Entry that is
        # not there, so none is kept.
        @warn "the trace's barriers are for $(length(w.waits)) Entries, and it is given " *
            "$(n): it is replayed without them"
        trace = TraceData{S,R}(w.values, w.requirements, empty(w.waits), w.idle)
    end
    return TraceReplay(trace, collect(Int, setup.stream), ones(Int, n))
end

function next_quantum!(w::TraceReplay, e::Int, F, V)
    s, p = w.stream[e], w.phase[e]
    p > length(w.trace.values[s]) && return nothing
    w.phase[e] = p + 1
    return w.trace.values[s][p] => w.trace.requirements[s][p]
end

function rewind!(w::TraceReplay, e::Int)
    w.phase[e] = 1
    return w
end

# What a Quantum the trace holds no barrier for waits for: shared, and never written to.
const _NO_WAITS = Pair{Int,Int}[]

function wait_for(w::TraceReplay, e::Int, q::Int)
    waits = w.trace.waits
    (e <= length(waits) && q <= length(waits[e])) || return _NO_WAITS
    return waits[e][q]
end

_waits_for_quanta(w::TraceReplay) = !isempty(w.trace.waits)

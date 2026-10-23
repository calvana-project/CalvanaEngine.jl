# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TraceData(streams; idle=nothing)

A trace, for any chip: for each *Stream*, a sequence of phases, each a duration in s and the
*Activity* values it holds, `[0.002 => a, 0.0005 => b, …]`. It is not itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds a [`TraceReplay`](@ref) from it for
one chip's *Entries*, which [`workload`](@ref) does for each trace it is given.

- **A duration of `Inf`** holds its phase for ever; one of `0` is skipped.
- **`idle`**, a value of the trace's type, is what an *Entry* holds while it waits for the other
  *Entries* of its *Stream*; left out, the trace gives none.

# Errors

Throws `ArgumentError` where a *Stream* has no phase, or a duration is negative or `NaN`, naming
the *Stream* and the phase; and, when built for a chip, where it is given a number of *Streams*
other than the trace's.

# Examples
A trace of one *Stream*, built for one *Entry*: its phases are its *Quanta*.
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: TraceData, next_quantum!

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0005 => quiet]]);

julia> w = instantiate(trace, (; nstreams=1, stream=[1]));

julia> next_quantum!(w, 1, 2e9, [0.8])    # 2 ms of busy, whatever the frequency
CMOSActivity(1.0e-9, 0.0, 0.0) => CalvanaEngine.Workload.Seconds(0.002)
```
"""
struct TraceData{S<:AbstractActivity}
    "Each *Stream*'s phases' durations, in s."
    durations::Vector{Vector{Float64}}
    "Each *Stream*'s phases' values."
    values::Vector{Vector{S}}
    "The value an *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
end

function TraceData(
    streams::AbstractVector{<:AbstractVector{<:Pair{<:Real,S}}}; idle=nothing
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
    durations = [Float64[first(phase) for phase in phases] for phases in streams]
    values = [S[last(phase) for phase in phases] for phases in streams]
    return TraceData{S}(durations, values, idle)
end

"""
    TraceReplay{S}

The open-loop workload model replaying a [`TraceData`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream* and the phase it
is at. Each phase is a *Quantum* of [`Seconds`](@ref), so the frequencies and voltages do not
change it: every *Entry* of a *Stream* replays the *Stream*'s sequence in the same time, and
its *Entries* `link`ed never wait. Its progress is in seconds of the trace replayed.
"""
struct TraceReplay{S<:AbstractActivity} <: AbstractWorkloadModel
    "The trace."
    trace::TraceData{S}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "Each *Entry*'s next phase, by its number in its *Stream*; past the last once it has ended."
    phase::Vector{Int}
end

activity_type(::Union{TraceData{S},TraceReplay{S}}) where {S} = S
requirement_type(::TraceReplay) = Seconds
idle_activity(w::TraceData) = w.idle
idle_activity(w::TraceReplay) = w.trace.idle

function instantiate(w::TraceData, setup)
    streams = length(w.durations)
    setup.nstreams == streams || throw(
        ArgumentError(
            "the trace has $(streams) Stream$(streams == 1 ? "" : "s") and is given " *
            "$(setup.nstreams) to run; pair it with as many Streams as it has",
        ),
    )
    return TraceReplay(w, collect(Int, setup.stream), ones(Int, length(setup.stream)))
end

function next_quantum!(w::TraceReplay, e::Int, F, V)
    s, p = w.stream[e], w.phase[e]
    p > length(w.trace.durations[s]) && return nothing
    w.phase[e] = p + 1
    return w.trace.values[s][p] => Seconds(w.trace.durations[s][p])
end

function rewind!(w::TraceReplay, e::Int)
    w.phase[e] = 1
    return w
end

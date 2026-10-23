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
Built for one *Stream* on one clock, and replayed at steps of 1 ms:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: TraceData, default_report, next_input!

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0005 => quiet, 0.001 => busy]]);

julia> w = instantiate(trace, (; nstreams=1, stream=[1], clock=[1], rng=nothing));

julia> out, held, report = [busy], [0], default_report(w);

julia> next_input!(w, out, held, report, [2e9], [0.8], 100, 1e-3); held    # 2 ms of busy
1-element Vector{Int64}:
 2

julia> held[1] = 0; next_input!(w, out, held, report, [2e9], [0.8], 100, 1e-3);

julia> only(out)    # the third step: half a step quiet, then half busy
CMOSActivity(5.500000000000001e-10, 0.0, 0.05)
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
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream*, the phase it is
in, and the seconds it has spent in that phase. The frequencies and voltages do not change
it: every *Entry* of a *Stream* replays the *Stream*'s sequence in the same time.

- **A phase lasting whole steps** is held as one event; one ending within a step is mixed
  into the step with whatever follows it, each value weighted by its time in the step.
- **The *Stream* ends** with its last phase. A step its last phase ends within is filled with
  the mix of what the step held before the end.

Its progress is in seconds of the trace replayed, and its nominal progress the same.
"""
struct TraceReplay{S<:AbstractActivity} <: AbstractWorkloadModel
    "The trace."
    trace::TraceData{S}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "Each *Entry*'s phase, by its number in its *Stream*; past the last once the *Stream* ends."
    phase::Vector{Int}
    "Each *Entry*'s seconds spent in its phase."
    into::Vector{Float64}
end

"""
    TraceReplayReport

The report of a [`TraceReplay`](@ref): each *Entry*'s seconds of trace replayed in its current
event, in the field `seconds`.
"""
mutable struct TraceReplayReport <: AbstractWorkloadReport
    "Each *Entry*'s seconds of trace replayed in its current event."
    seconds::Vector{Float64}
end

activity_type(::Union{TraceData{S},TraceReplay{S}}) where {S} = S
idle_activity(w::Union{TraceData,TraceReplay}) = _trace(w).idle
progress_unit(::Union{TraceData,TraceReplay}) = :seconds
progress(r::TraceReplayReport) = r.seconds
nominal_progress(r::TraceReplayReport) = r.seconds

"""
    _trace(w::Union{TraceData,TraceReplay}) -> TraceData

Return the trace `w` replays.
"""
_trace(w::TraceData) = w
_trace(w::TraceReplay) = w.trace

function instantiate(w::TraceData, setup)
    streams = length(w.durations)
    setup.nstreams == streams || throw(
        ArgumentError(
            "the trace has $(streams) Stream$(streams == 1 ? "" : "s") and is given " *
            "$(setup.nstreams) to run; pair it with as many Streams as it has",
        ),
    )
    n = length(setup.stream)
    return TraceReplay(w, collect(Int, setup.stream), ones(Int, n), zeros(n))
end

default_report(w::TraceReplay) = TraceReplayReport(zeros(length(w.stream)))

function rewind!(w::TraceReplay, e::Int)
    w.phase[e] = 1
    w.into[e] = 0.0
    return w
end

# A step count within this fraction of a whole number is that number, so that phases summing
# to whole steps in exact arithmetic are not left a sliver short or over by rounding.
const _STEP_TOLERANCE = 1e-9

function next_input!(
    w::TraceReplay, out, held, report::TraceReplayReport, F, V, steps_left, dt
)
    (; durations, values) = w.trace
    for e in eachindex(held)
        iszero(held[e]) || continue
        stream = w.stream[e]
        _skip_spent!(w, e, dt)
        if w.phase[e] > length(durations[stream])
            report.seconds[e] = 0.0
            continue
        end
        steps = (durations[stream][w.phase[e]] - w.into[e]) / dt
        if steps >= 1 - _STEP_TOLERANCE
            n = steps >= steps_left ? steps_left : floor(Int, steps + _STEP_TOLERANCE)
            out[e] = values[stream][w.phase[e]]
            held[e] = n
            report.seconds[e] = n * dt
            _advance!(w, e, n * dt, dt)
        else
            value, covered = _mix!(w, e, dt)
            report.seconds[e] = covered
            # Only phases of no duration were left: the Stream has ended.
            iszero(covered) && continue
            out[e] = value
            held[e] = 1
        end
    end
    return nothing
end

"""
    _advance!(w::TraceReplay, e::Int, seconds::Float64, dt::Float64) -> Nothing

Move *Entry* `e` `seconds` into its phase, and on to the next phase where that ends it, within
a step's tolerance.
"""
function _advance!(w::TraceReplay, e::Int, seconds::Float64, dt::Float64)
    stream, phase = w.stream[e], w.phase[e]
    duration = w.trace.durations[stream][phase]
    w.into[e] += seconds
    # Never below the duration's own rounding, or a remainder taken whole could leave the
    # phase a few units in the last place short of its end. At Inf the slack is NaN, and
    # the phase never ends.
    slack = max(_STEP_TOLERANCE * dt, 4 * eps(duration))
    if w.into[e] >= duration - slack
        w.phase[e] = phase + 1
        w.into[e] = 0.0
    end
    return nothing
end

"""
    _skip_spent!(w::TraceReplay, e::Int, dt::Float64) -> Nothing

Move *Entry* `e` past every phase it has no time left in, such as one of no duration.
"""
function _skip_spent!(w::TraceReplay, e::Int, dt::Float64)
    durations = w.trace.durations[w.stream[e]]
    while w.phase[e] <= length(durations) && durations[w.phase[e]] - w.into[e] <= 0
        w.phase[e] += 1
        w.into[e] = 0.0
    end
    return nothing
end

"""
    _mix!(w::TraceReplay{S}, e::Int, dt::Float64) -> Tuple{S,Float64}

Replay one step of *Entry* `e` from where it is, through as many phases as end within it, and
return the step's value, each phase's weighted by its time in the step, and the seconds
replayed: `dt`, or less where the *Stream* ends within the step.
"""
function _mix!(w::TraceReplay{S}, e::Int, dt::Float64) where {S}
    durations, values = w.trace.durations[w.stream[e]], w.trace.values[w.stream[e]]
    total = _fields(first(values)) .* 0.0
    covered = 0.0
    while covered < dt * (1 - _STEP_TOLERANCE) && w.phase[e] <= length(durations)
        take = min(durations[w.phase[e]] - w.into[e], dt - covered)
        total = total .+ _fields(values[w.phase[e]]) .* take
        covered += take
        _advance!(w, e, take, dt)
    end
    return S((total ./ covered)...), covered
end

"""
    _fields(x) -> NTuple{N,Float64}

Return the fields of the *Activity* value `x` as a tuple of `Float64`.
"""
_fields(x) = ntuple(i -> Float64(getfield(x, i)), Val(fieldcount(typeof(x))))

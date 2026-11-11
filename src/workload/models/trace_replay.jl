# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TraceData(streams; idle=nothing)
    TraceData{S,R,B}(streams; idle=nothing)

A trace, for any chip: for each *Stream*, a sequence of *Quanta*, each an *Activity* value,
how much it asks for and, where it has one, its barrier. It is not itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds a [`TraceReplay`](@ref) from it for
one chip's *Entries*, which [`workload`](@ref) does for each trace it is given.

- **`streams`** holds each *Stream*'s sequence in one of three forms. As phases, each a duration
  in s and the values it holds, `[0.002 => a, 0.0005 => b, …]`, which last the same at any
  frequency. As *Quanta*, each a value and its requirement, `[a => Cycles(2e6), b =>
  Seconds(5e-4), …]`, whose [`Cycles`](@ref) last longer at a lower frequency; a requirement may
  be of any kind, a caller's own [`AbstractRequirement`](@ref) included. Or as
  [`Quantum`](@ref)s, which may carry a barrier, `[Quantum(a, Cycles(2e6), (1 => 3,)), …]`,
  its *Streams* numbered as the trace's. The phase `d => a` is the *Quantum* `a =>
  Seconds(d)`, and `a => r` is `Quantum(a, r)`, which waits for nothing; a sequence may mix
  the three forms, its values all of the first one's type.
- **A duration or an amount of `Inf`** holds its *Quantum* for ever; one of `0` is skipped.
- **A *Stream* of no *Quantum*, `[]`, or of none that lasts,** ends at once: under `:restart`
  it is not started again, a repetition of no time (see [`next_input!`](@ref)).
- **`idle`**, a value of the trace's type, is what an *Entry* holds while it waits; left out,
  the trace gives none.

Its type, `TraceData{S,R,B}`, says the type of its values `S`, the kinds of requirement `R` its
*Quanta* ask for and the type `B` of their barriers, and decides what replaying it compiles.
It follows from `streams`: [`Quantum`](@ref)s of one type give that type's, and phases
`Seconds` and no barrier, both known before the trace is built; any other `streams`, pairs of
several kinds or a mix of forms, give the kinds and barriers their *Quanta* hold, read off the
values once, when the trace is built. `TraceData{S,R,B}(streams)` gives the types instead.

The progress of its *Quanta* of anything but [`Seconds`](@ref) is measured at each *Entry*'s
nominal frequency, and is `NaN` for [`Cycles`](@ref) where none is given (see
[`workload`](@ref)).

# Errors

Throws `ArgumentError`:

- where a duration or an amount is negative or `NaN`, naming the *Stream* and the phase;
- where no *Stream* holds a *Quantum* and no `idle` is given, so that nothing gives the type
  of its values;
- where `S` is not a concrete type, or `R` is not stored inline, a concrete kind of inline
  fields or a `Union` of them, such as an abstract kind;
- where a *Quantum*'s barrier names a *Stream* the trace does not have, naming the *Quantum*
  and the *Stream*;
- when built for a chip, where it is given a number of *Streams* other than the trace's.

# Examples
A trace of one *Stream*, built for one *Entry*: its phases are its *Quanta*.
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: Cycles, TraceData, next_quantum!

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0005 => quiet]]);

julia> w = instantiate(trace, (; nstreams=1, stream=[1]));

julia> q = next_quantum!(w, 1);

julia> q.value, q.requirement    # 2 ms of busy, whatever the frequency
(CMOSActivity(1.0e-9, 0.0, 0.0), CalvanaEngine.Workload.Seconds(0.002))

julia> closed = instantiate(TraceData([[busy => Cycles(2e6)]]), (; nstreams=1, stream=[1]));

julia> next_quantum!(closed, 1).requirement    # 1 ms at 2 GHz, 2 ms at 1 GHz
Cycles(2.0e6)
```
"""
struct TraceData{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    "Each *Stream*'s *Quanta*'s values."
    values::Vector{Vector{S}}
    "Each *Stream*'s *Quanta*'s requirements, of the kinds the trace asks for."
    requirements::Vector{Vector{R}}
    "Each *Stream*'s *Quanta*'s barriers, `()` where one waits for nothing."
    afters::Vector{Vector{B}}
    "The value an *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
end

function TraceData{S,R,B}(
    streams::AbstractVector{<:AbstractVector}; idle=nothing
) where {S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    isconcretetype(S) || throw(
        ArgumentError(
            "the trace's values are of the type $(_as_written(S)), which is not concrete; " *
            "give values of one concrete Activity type",
        ),
    )
    _check_inline("requirements", R, "Quanta of concrete kinds, or a Union of them")
    quanta = [[_quantum(x) for x in sequence] for sequence in streams]
    n = length(quanta)
    for (l, sequence) in enumerate(quanta)
        for (p, q) in enumerate(sequence)
            r = amount(q.requirement)
            (isnan(r) || r < 0) && throw(
                ArgumentError(
                    "Quantum $(p) of Stream $(l) of the trace asks for $(r); an amount is 0 " *
                    "or more, or Inf",
                ),
            )
            for s in _named_streams(q.after)
                1 <= s <= n || throw(
                    ArgumentError(
                        "Quantum $(p) of Stream $(l) of the trace waits for Stream $(s), and " *
                        "the trace has $(n) Stream$(n == 1 ? "" : "s"); name one of its own",
                    ),
                )
            end
        end
    end
    return TraceData{S,R,B}(
        [S[q.value for q in sequence] for sequence in quanta],
        [R[q.requirement for q in sequence] for sequence in quanta],
        [B[q.after for q in sequence] for sequence in quanta],
        idle,
    )
end

function TraceData(
    streams::AbstractVector{<:AbstractVector{Quantum{S,R,B}}}; idle=nothing
) where {S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    return TraceData{S,R,B}(streams; idle)
end

function TraceData(
    streams::AbstractVector{<:AbstractVector{<:Pair{<:Real,S}}}; idle=nothing
) where {S<:AbstractActivity}
    for (l, phases) in enumerate(streams)
        for (p, (duration, _)) in enumerate(phases)
            (isnan(duration) || duration < 0) && throw(
                ArgumentError(
                    "phase $(p) of Stream $(l) of the trace lasts $(duration) s; a duration " *
                    "is 0 or more, or Inf",
                ),
            )
        end
    end
    return TraceData{S,Seconds,Tuple{}}(streams; idle)
end

function TraceData(streams::AbstractVector{<:AbstractVector}; idle=nothing)
    # Sequences whose element type does not say the trace's types come here: pairs of several
    # kinds, Quanta with barriers beside Quanta without, pairs beside Quanta, an empty one
    # beside others. The types are read off the values, once, as `collect` narrows an untyped
    # iterator.
    l = findfirst(!isempty, streams)
    S = if !isnothing(l)
        typeof(_quantum(first(streams[l])).value)
    elseif !isnothing(idle)
        typeof(idle)
    else
        throw(
            ArgumentError(
                "the trace holds no Quantum and no idle value, so nothing gives the type of " *
                "its values; give `idle`",
            ),
        )
    end
    R, B = _types_present(streams)
    return TraceData{S,R,B}(streams; idle)
end

"""
    _quantum(x) -> Quantum

Return `x`, a [`Quantum`](@ref), a *Quantum* `value => requirement` or a phase `duration =>
value`, as a `Quantum`.
"""
_quantum(q::Quantum) = q
function _quantum((value, requirement)::Pair{<:AbstractActivity,<:AbstractRequirement})
    return Quantum(value, requirement)
end
function _quantum((duration, value)::Pair{<:Real,<:AbstractActivity})
    return Quantum(value, Seconds(duration))
end

"""
    _types_present(streams) -> Tuple{Type,Type}

Return the kinds of requirement and the barriers the *Quanta* of `streams` hold, each as one
type: `Seconds` and `Tuple{}` where they hold none.
"""
function _types_present(streams)
    # Narrowed to what is present, so that a trace of Seconds alone carries no Cycles path and
    # one whose Quanta never wait carries no barrier.
    quanta = (_quantum(x) for sequence in streams for x in sequence)
    kinds = unique(typeof(q.requirement) for q in quanta)
    afters = unique(typeof(q.after) for q in quanta)
    return (
        isempty(kinds) ? Seconds : Union{kinds...},
        isempty(afters) ? Tuple{} : Union{afters...},
    )
end

"""
    _check_inline(role::String, T::Type, expected::String) -> Nothing

Throw `ArgumentError` where `T`, the type of a trace's `role`, is not stored inline, a
concrete type or a `Union` of them, naming it and saying what to give instead, `expected`.
"""
function _check_inline(role::String, T::Type, expected::String)
    # The manager keeps each Entry's requirement in a buffer it creates uninitialised, and an
    # Entry that waits for no other reads it before its first Quantum is drawn: only a type
    # stored inline can be read so, and an abstract one fails with an undefined reference.
    isbitstype(T) ||
        Base.isbitsunion(T) ||
        throw(
            ArgumentError(
                "the trace's $(role) are of the type $(_as_written(T)), which is not " *
                "stored inline; give $(expected)",
            ),
        )
    return nothing
end

"""
    _named_streams(after) -> Vector{Int}

Return the *Streams* a barrier `after`, or one of its conditions, names, at any depth.
"""
_named_streams(after::Tuple) = reduce(vcat, map(_named_streams, after); init=Int[])
_named_streams(c::Pair) = [Int(first(c))]
_named_streams(c::Union{AllOf,AnyOf}) = _named_streams(c.conditions)

"""
    TraceReplay{S,R,B}

The workload model replaying a [`TraceData`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream* and the
*Quantum* it is at. Its *Quanta* are the trace's, its [`requirement_type`](@ref) `R` the kinds
the trace asks for and its [`barrier_type`](@ref) `B` the barriers it holds. A trace of
[`Seconds`](@ref) alone is open-loop: the frequencies and voltages change nothing, and every
*Entry* of a *Stream* replays the *Stream*'s sequence in the same time. One with
[`Cycles`](@ref) is closed-loop, each *Entry* replaying at its own clock. A *Quantum* with a
barrier waits for it, as [`Quantum`](@ref) says.
"""
struct TraceReplay{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple} <:
       AbstractWorkloadModel
    "The trace."
    trace::TraceData{S,R,B}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "Each *Entry*'s next *Quantum*, by its number in its *Stream*; past the last once it has
    ended."
    phase::Vector{Int}
end

activity_type(::Union{TraceData{S},TraceReplay{S}}) where {S} = S
requirement_type(::TraceReplay{S,R}) where {S,R} = R
barrier_type(::TraceReplay{S,R,B}) where {S,R,B} = B
idle_activity(w::TraceData) = w.idle
idle_activity(w::TraceReplay) = w.trace.idle

function instantiate(w::TraceData, setup)
    streams = length(w.values)
    setup.nstreams == streams || throw(
        ArgumentError(
            "the trace has $(streams) Stream$(streams == 1 ? "" : "s") and is given " *
            "$(setup.nstreams) to run; pair it with as many Streams as it has",
        ),
    )
    return TraceReplay(w, collect(Int, setup.stream), ones(Int, length(setup.stream)))
end

function next_quantum!(w::TraceReplay{S,R,B}, e::Int) where {S,R,B}
    s, p = w.stream[e], w.phase[e]
    p > length(w.trace.values[s]) && return nothing
    w.phase[e] = p + 1
    t = w.trace
    # One concrete type, whatever kinds the trace mixes, so that the call is type-stable.
    return Quantum{S,R,B}(t.values[s][p], t.requirements[s][p], t.afters[s][p])
end

function rewind!(w::TraceReplay, e::Int)
    w.phase[e] = 1
    return w
end

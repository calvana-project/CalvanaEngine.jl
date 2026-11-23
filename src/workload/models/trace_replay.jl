# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TraceData(streams; idle=nothing)
    TraceData(streams, table; idle=nothing)
    TraceData{S,R,B}(streams; idle=nothing)

A trace, for any chip: one or more sequences of *Quanta*, each *Quantum* an *Activity* value
or a label standing for one, how much it asks for and, where it has one, its barrier, each
sequence read by the *Streams* that name it (`sequence` in [`build_workload`](@ref)). It is not
itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds a [`TraceReplay`](@ref) from it for
one chip's *Entries*, which [`build_workload`](@ref) does for each trace it is given.

- **`streams`** holds each sequence in one of three forms. As phases, each a duration
  in s and the values it holds, `[0.002 => a, 0.0005 => b, …]`, which last the same at any
  frequency. As *Quanta*, each a value and its requirement, `[a => Cycles(2e6), b =>
  Seconds(5e-4), …]`, whose [`Cycles`](@ref) last longer at a lower frequency; a requirement may
  be of any kind, a caller's own [`AbstractRequirement`](@ref) included. Or as
  [`Quantum`](@ref)s, which may carry a barrier, `[Quantum(a, Cycles(2e6), (1 => 3,)), …]`,
  its sequences numbered as the trace's. The phase `d => a` is the *Quantum* `a =>
  Seconds(d)`, and `a => r` is `Quantum(a, r)`, which waits for nothing; a sequence may mix
  the three forms, its values all of the first one's type.
- **A duration or an amount of `Inf`** holds its *Quantum* for ever; one of `0` is skipped.
- **A sequence of no *Quantum*, `[]`, or of none that lasts,** ends at once: under
  `:restart` it is not started again, a repetition of no time (see [`next_input!`](@ref)).
- **`table`**, given, makes the trace one of labels: each *Quantum* carries a label, a
  `Symbol`, in place of its value, `[0.002 => :busy, :quiet => Cycles(2e6), …]`, and `table`,
  an `AbstractDict` from each label to its value, gives the values, all of its value type.
  The trace keeps the labels and reads each *Quantum*'s value from the table as it replays
  it; a label the trace does not use may be in the table. A [`Quantum`](@ref) carries a
  value, so a trace of labels has no barrier.
- **`idle`**, a value of the trace's type, is what an *Entry* holds while it waits; left out,
  the trace gives none. It is a value in a trace of labels too: `idle = table[:quiet]`.

Its type, `TraceData{S,R,B,K,M}`, says the type of its values `S`, the kinds of requirement `R` its
*Quanta* ask for and the type `B` of their barriers, and decides what replaying it compiles.
It follows from `streams`: [`Quantum`](@ref)s of one type give that type's, and phases
`Seconds` and no barrier, both known before the trace is built; any other `streams`, pairs of
several kinds or a mix of forms, give the kinds and barriers their *Quanta* hold, read off the
values once, when the trace is built. `TraceData{S,R,B}(streams)` gives the types instead,
for a trace of values. `K` and `M` are how the trace holds its *Quanta*'s values: the values
themselves, or the labels coded as integers and the table they are read from.

The progress of its *Quanta* of anything but [`Seconds`](@ref) is measured at each *Entry*'s
nominal frequency, and is `NaN` for [`Cycles`](@ref) where none is given (see
[`build_workload`](@ref)).

# Errors

Throws `ArgumentError`:

- where a duration or an amount is negative or `NaN`, naming the sequence and the phase;
- where no sequence holds a *Quantum* and no `idle` is given, so that nothing gives the type
  of its values;
- where `S`, the type of the values or of `table`'s values, is not a concrete type, or `R`
  is not stored inline, a concrete kind of inline fields or a `Union` of them, such as an
  abstract kind;
- where a *Quantum* is a label and no `table` is given, or is a value and a `table` is
  given, naming the *Quantum* and the sequence: a trace holds values or labels, not both;
- where `table` has no value for some of the labels, naming every one;
- where a *Quantum*'s barrier names a sequence the trace does not have, naming the *Quantum*
  and the sequence;
- when built for a chip, where a *Stream* reads a sequence the trace does not have.

# Examples
A trace of one sequence, built for one *Entry*: its phases are its *Quanta*.
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: Cycles, TraceData, next_quantum!

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0005 => quiet]]);

julia> w = instantiate(trace, (; nsequences=1, sequence=[1]));

julia> q = next_quantum!(w, 1);

julia> q.value, q.requirement    # 2 ms of busy, whatever the frequency
(CMOSActivity(1.0e-9, 0.0, 0.0), CalvanaEngine.Workload.Seconds(0.002))

julia> closed = instantiate(TraceData([[busy => Cycles(2e6)]]), (; nsequences=1, sequence=[1]));

julia> next_quantum!(closed, 1).requirement    # 1 ms at 2 GHz, 2 ms at 1 GHz
Cycles(2.0e6)
```
The same trace written with labels, and a table giving their values; another table runs it
on another technology:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, instantiate

julia> using CalvanaEngine.Workload: TraceData, next_quantum!

julia> table = Dict(:busy => CMOSActivity(1e-9, 0.0, 0.0), :quiet => CMOSActivity(1e-10, 0.0, 0.1));

julia> trace = TraceData([[0.002 => :busy, 0.0005 => :quiet]], table; idle=table[:quiet]);

julia> w = instantiate(trace, (; nsequences=1, sequence=[1]));

julia> next_quantum!(w, 1).value
CMOSActivity(1.0e-9, 0.0, 0.0)

julia> TraceData([[0.002 => :busy, 0.001 => :copy]], table)
ERROR: ArgumentError: the table has no value for the label `:copy`, which the trace's Quanta carry; it values `:busy`, `:quiet`
[...]
```
"""
struct TraceData{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple,K,M}
    "Each sequence's *Quanta*'s keys: their values, or the codes of their labels."
    keys::Vector{Vector{K}}
    "Each sequence's *Quanta*'s requirements, of the kinds the trace asks for."
    requirements::Vector{Vector{R}}
    "Each sequence's *Quanta*'s barriers, `()` where one waits for nothing."
    afters::Vector{Vector{B}}
    "The value an *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
    "What gives a key its value: `identity` for values, a `ValueTable` for labels."
    mapping::M
end

function TraceData{S,R,B}(
    streams::AbstractVector{<:AbstractVector}; idle=nothing
) where {S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    _check_concrete(S)
    _check_inline("requirements", R, "Quanta of concrete kinds, or a Union of them")
    parts = _parts(streams)
    _check_unlabelled(parts)
    _check_quanta(parts)
    return TraceData{S,R,B,S,typeof(identity)}(
        [S[key for (key, _, _) in sequence] for sequence in parts],
        _requirements(R, parts),
        _afters(B, parts),
        idle,
        identity,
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
                    "phase $(p) of sequence $(l) of the trace lasts $(duration) s; a duration " *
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
    # beside others, labels given without their table. The types are read off the values,
    # once, as `collect` narrows an untyped iterator.
    parts = _parts(streams)
    _check_unlabelled(parts)
    l = findfirst(!isempty, parts)
    S = if !isnothing(l)
        typeof(first(first(parts[l])))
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

function TraceData(
    streams::AbstractVector{<:AbstractVector}, table::AbstractDict{Symbol}; idle=nothing
)
    S = valtype(table)
    _check_concrete(S)
    parts = _parts(streams)
    for (l, sequence) in enumerate(parts), (p, (key, _, _)) in enumerate(sequence)
        key isa Symbol || throw(
            ArgumentError(
                "Quantum $(p) of sequence $(l) of the trace is a $(_as_written(typeof(key))), " *
                "and a trace given a table holds labels only; write its label, or build " *
                "the trace from values with `TraceData(streams)`",
            ),
        )
    end
    R, B = _types_present(streams)
    _check_inline("requirements", R, "Quanta of concrete kinds, or a Union of them")
    _check_quanta(parts)
    labels = (key for sequence in parts for (key, _, _) in sequence)
    (; table, codes) = _coded(table, labels, "the trace's Quanta")
    return TraceData{S,R,B,Int32,ValueTable{S}}(
        [Int32[codes[key] for (key, _, _) in sequence] for sequence in parts],
        _requirements(R, parts),
        _afters(B, parts),
        idle,
        table,
    )
end

"""
    _parts(streams) -> Vector{Vector{Tuple}}

Return each *Quantum* of each sequence of `streams` as its key, a value or a label, its
requirement and its barrier.
"""
_parts(streams) = [[_parts_of(x) for x in sequence] for sequence in streams]

# What a Quantum written as a pair may carry: its value, or a label.
const _Key = Union{AbstractActivity,Symbol}

"""
    _parts_of(x) -> Tuple

Return `x`, a [`Quantum`](@ref), a *Quantum* `key => requirement` or a phase `duration =>
key`, as its key, its requirement and its barrier, `()` where it waits for nothing. A key is
an *Activity* value or a label.
"""
_parts_of(q::Quantum) = (q.value, q.requirement, q.after)
# A pair is read by what it holds, not by its type: a literal mixing phases and pairs, such
# as `[0.002 => a, a => Cycles(2e6)]`, is widened by Julia to `Pair{Any,Any}`, which says
# neither form.
_parts_of(p::Pair) = _pair_parts(first(p), last(p))

"""
    _pair_parts(first, last) -> Tuple

Return the two halves of a pair, `key => requirement` or `duration => key`, as
[`_parts_of`](@ref) does.
"""
_pair_parts(key::_Key, requirement::AbstractRequirement) = (key, requirement, ())
_pair_parts(duration::Real, key::_Key) = (key, Seconds(duration), ())

"""
    _requirements(R::Type, parts) -> Vector{Vector{R}}

Return the requirements of `parts`, as [`_parts`](@ref) gives them, typed `R`.
"""
_requirements(R::Type, parts) = [R[r for (_, r, _) in sequence] for sequence in parts]

"""
    _afters(B::Type, parts) -> Vector{Vector{B}}

Return the barriers of `parts`, as [`_parts`](@ref) gives them, typed `B`.
"""
_afters(B::Type, parts) = [B[after for (_, _, after) in sequence] for sequence in parts]

"""
    _check_concrete(S::Type) -> Nothing

Throw `ArgumentError` where `S`, the type of a trace's values, is not concrete, naming it.
"""
function _check_concrete(S::Type)
    isconcretetype(S) || throw(
        ArgumentError(
            "the trace's values are of the type $(_as_written(S)), which is not concrete; " *
            "give values of one concrete Activity type",
        ),
    )
    return nothing
end

"""
    _check_unlabelled(parts) -> Nothing

Throw `ArgumentError` where a *Quantum* of `parts`, as [`_parts`](@ref) gives them, is a
label, though the trace is given no table to value it, naming the *Quantum* and its
sequence.
"""
function _check_unlabelled(parts)
    for (l, sequence) in enumerate(parts), (p, (key, _, _)) in enumerate(sequence)
        key isa Symbol && throw(
            ArgumentError(
                "Quantum $(p) of sequence $(l) of the trace is the label `:$(key)`, and the " *
                "trace is given no table; give the table that values its labels, " *
                "`TraceData(streams, table)`",
            ),
        )
    end
    return nothing
end

"""
    _check_quanta(parts) -> Nothing

Throw `ArgumentError` where a *Quantum* of `parts`, as [`_parts`](@ref) gives them, asks for a
negative or `NaN` amount, or waits for a sequence the trace does not have, naming the
*Quantum* and its sequence.
"""
function _check_quanta(parts)
    n = length(parts)
    for (l, sequence) in enumerate(parts)
        for (p, (_, requirement, after)) in enumerate(sequence)
            r = amount(requirement)
            (isnan(r) || r < 0) && throw(
                ArgumentError(
                    "Quantum $(p) of sequence $(l) of the trace asks for $(r); an amount is 0 " *
                    "or more, or Inf",
                ),
            )
            for s in _named_streams(after)
                1 <= s <= n || throw(
                    ArgumentError(
                        "Quantum $(p) of sequence $(l) of the trace waits for sequence " *
                        "$(s), and the trace has $(n) sequence$(n == 1 ? "" : "s"); name " *
                        "one of its own",
                    ),
                )
            end
        end
    end
    return nothing
end

"""
    _types_present(streams) -> Tuple{Type,Type}

Return the kinds of requirement and the barriers the *Quanta* of `streams` hold, each as one
type: `Seconds` and `Tuple{}` where they hold none.
"""
function _types_present(streams)
    # Narrowed to what is present, so that a trace of Seconds alone carries no Cycles path and
    # one whose Quanta never wait carries no barrier.
    quanta = (_parts_of(x) for sequence in streams for x in sequence)
    kinds = unique(typeof(r) for (_, r, _) in quanta)
    afters = unique(typeof(after) for (_, _, after) in quanta)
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

Return the sequences a barrier `after`, or one of its conditions, names, at any depth.
"""
_named_streams(after::Tuple) = reduce(vcat, map(_named_streams, after); init=Int[])
_named_streams(c::Pair) = [Int(first(c))]
_named_streams(c::Union{AllOf,AnyOf}) = _named_streams(c.conditions)

"""
    TraceReplay{S,R,B,K,M}

The workload model replaying a [`TraceData`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s sequence and the
*Quantum* it is at. Its *Quanta* are the trace's, valued as the trace's `K` and `M` say, its
[`requirement_type`](@ref) `R` the kinds the trace asks for and its
[`barrier_type`](@ref) `B` the barriers it holds. A trace of
[`Seconds`](@ref) alone is open-loop: the frequencies and voltages change nothing, and every
*Entry* reading a sequence replays it in the same time. One with
[`Cycles`](@ref) is closed-loop, each *Entry* replaying at its own clock. A *Quantum* with a
barrier waits for it, as [`Quantum`](@ref) says.
"""
struct TraceReplay{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple,K,M} <:
       AbstractWorkloadModel
    "The trace."
    trace::TraceData{S,R,B,K,M}
    "Each *Entry*'s sequence."
    stream::Vector{Int}
    "Each *Entry*'s next *Quantum*, by its number in its sequence; past the last once it has
    ended."
    phase::Vector{Int}
end

activity_type(::Union{TraceData{S},TraceReplay{S}}) where {S} = S
requirement_type(::TraceReplay{S,R}) where {S,R} = R
barrier_type(::TraceReplay{S,R,B}) where {S,R,B} = B
idle_activity(w::TraceData) = w.idle
idle_activity(w::TraceReplay) = w.trace.idle

_sequence_count(w::TraceData) = length(w.keys)

function instantiate(w::TraceData, setup)
    sequences = length(w.keys)
    setup.nsequences == sequences || throw(
        ArgumentError(
            "the trace has $(sequences) sequence$(sequences == 1 ? "" : "s") and is given " *
            "$(setup.nsequences) to run; give it as many as it has",
        ),
    )
    return TraceReplay(w, collect(Int, setup.sequence), ones(Int, length(setup.sequence)))
end

function next_quantum!(w::TraceReplay{S,R,B}, e::Int) where {S,R,B}
    s, p = w.stream[e], w.phase[e]
    p > length(w.trace.keys[s]) && return nothing
    w.phase[e] = p + 1
    t = w.trace
    # One concrete type, whatever kinds the trace mixes, so that the call is type-stable.
    return Quantum{S,R,B}(
        _value(t.mapping, t.keys[s][p]), t.requirements[s][p], t.afters[s][p]
    )
end

function rewind!(w::TraceReplay, e::Int)
    w.phase[e] = 1
    return w
end

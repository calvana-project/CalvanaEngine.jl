# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    SampleLibrary(samples; mix=[1 => 1.0], length=nothing, idle=nothing)

A library of samples, for any chip, from which a [`StochasticWorkload`](@ref) draws each
*Stream*'s sequence at random. It is not itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds the workload from it for one chip's
*Entries*, which [`workload`](@ref) does for each library it is given.

- **`samples`** holds each sample as `(value = a, cycles = (m, shape, D), weight = (m, shape,
  D))`: its *Activity* value; the cycles it lasts, drawn as [`shaped_gaussian`](@ref)`(m,
  shape, D)`; and its weight, a score drawn the same way, which decides how likely it is to be
  chosen. A draw below 0 is read as 0.
- **`mix`** gives how many samples one event blends, and the probability of each count:
  `[1 => 0.8, 2 => 0.2]`. An event's value is its samples' values weighted by their cycles, and
  its length their cycles' sum.
- **`length`**, the number of events in a sequence, after which the *Stream* ends; left out, it
  never ends.
- **`idle`**, a value of the samples' type, is what a linked *Entry* holds while it waits;
  left out, the workload gives none.

# Errors

Throws `ArgumentError` where `samples` is empty, where `mix` is empty, gives a count below 1 or
a probability below 0, or probabilities summing to 0, or where `length` is below 1.

# Examples
Two kinds of work, one twice as long as the other, each event one of them:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: SampleLibrary, validate_workload_model

julia> samples = [
           (value = CMOSActivity(1e-9, 0.0, 0.0), cycles = (2e6, 0.5, 1e6), weight = (2.0, 0.5, 1.0)),
           (value = CMOSActivity(2e-10, 0.0, 0.1), cycles = (1e6, 0.5, 5e5), weight = (1.0, 0.5, 1.0)),
       ];

julia> w = SampleLibrary(samples; mix = [1 => 0.8, 2 => 0.2], length = 100);

julia> validate_workload_model(w) === w
true
```
"""
struct SampleLibrary{S<:AbstractActivity}
    "Each sample's *Activity* value."
    values::Vector{S}
    "Each sample's cycles, as `shaped_gaussian`'s `(m, shape, D)`."
    cycles::Vector{NTuple{3,Float64}}
    "Each sample's weight, as `shaped_gaussian`'s `(m, shape, D)`."
    weights::Vector{NTuple{3,Float64}}
    "The numbers of samples an event may blend."
    counts::Vector{Int}
    "The cumulative probability of each count, ending at 1."
    cumulative::Vector{Float64}
    "The events in a sequence; `typemax(Int)` where it never ends."
    length::Int
    "The value a linked *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
end

function SampleLibrary(
    samples::AbstractVector{<:NamedTuple};
    mix::AbstractVector{<:Pair{<:Integer,<:Real}}=[1 => 1.0],
    length::Union{Nothing,Integer}=nothing,
    idle=nothing,
)
    isempty(samples) &&
        throw(ArgumentError("a stochastic workload needs at least one sample"))
    isempty(mix) && throw(ArgumentError("`mix` is empty; give at least `[1 => 1.0]`"))
    for (count, p) in mix
        count >= 1 || throw(ArgumentError("`mix` blends $(count) samples; give 1 or more"))
        p >= 0 || throw(ArgumentError("`mix` gives $(count) samples a probability of $(p)"))
    end
    total = sum(last, mix)
    total > 0 || throw(ArgumentError("`mix`'s probabilities sum to 0"))
    isnothing(length) ||
        length >= 1 ||
        throw(ArgumentError("`length` is $(length); a sequence has 1 event or more"))
    S = typeof(first(samples).value)
    triple(x) = (Float64(x[1]), Float64(x[2]), Float64(x[3]))
    return SampleLibrary{S}(
        S[sample.value for sample in samples],
        [triple(sample.cycles) for sample in samples],
        [triple(sample.weight) for sample in samples],
        Int[count for (count, _) in mix],
        cumsum(Float64[p / total for (_, p) in mix]),
        isnothing(length) ? typemax(Int) : Int(length),
        idle,
    )
end

"""
    StochasticWorkload{S}

The closed-loop workload model drawing each *Stream*'s sequence at random from a
[`SampleLibrary`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream*, generator,
current event and the cycles left in it, and the events it has ended. Each event lasts a
number of clock cycles, so a *Stream* runs faster at a higher frequency.

How it runs:

- **Every *Entry* of a *Stream* draws from a generator seeded alike**, so a duplicated
  *Stream* runs the same sequence at each clock, each at its own pace, and an *Entry* rewound
  draws the same sequence again.
- **An event ending within a step** is mixed into the step with what follows it, each weighted
  by its cycles in the step.
- **On a linked *Stream*, an *Entry* that ends an event first holds the idle value** until every
  other *Entry* of the *Stream* has ended it too, and all start the next together; the step it
  ends the event within holds the idle value for the rest of the step.
- **An *Entry* at 0 Hz makes no progress**, and holds its values for every step left.

Its progress is in cycles; its nominal progress is the cycles the same steps would hold at the
*Entry*'s nominal frequency.
"""
struct StochasticWorkload{S<:AbstractActivity} <: AbstractWorkloadModel
    "The library its sequences are drawn from."
    library::SampleLibrary{S}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "The *Entries* of each *Stream*."
    partners::Vector{Vector{Int}}
    "Whether each *Entry*'s *Stream* is linked."
    linked::Vector{Bool}
    "Each *Stream*'s idle value, or `nothing`."
    idle::Vector{Union{Nothing,S}}
    "Each *Entry*'s nominal frequency, in Hz."
    nominal::Vector{Float64}
    "Each *Entry*'s generator."
    rng::Vector{Xoshiro}
    "Each *Entry*'s generator as built, which a rewind restores."
    start::Vector{Xoshiro}
    "Each *Entry*'s current event's value."
    current::Vector{S}
    "The cycles left in each *Entry*'s current event; `0` between events."
    left::Vector{Float64}
    "The events each *Entry* has ended."
    ended::Vector{Int}
    "The events each *Entry* has drawn."
    drawn::Vector{Int}
    "Each sample's weight at the latest draw, a buffer."
    scores::Vector{Float64}
end

"""
    StochasticWorkloadReport

The report of a [`StochasticWorkload`](@ref): each *Entry*'s cycles worked in its current
event, in the field `cycles`, and the cycles the same steps would hold at its nominal
frequency, in `nominal`.
"""
mutable struct StochasticWorkloadReport <: AbstractWorkloadReport
    "Each *Entry*'s cycles worked in its current event."
    cycles::Vector{Float64}
    "Each *Entry*'s cycles in the same steps at its nominal frequency."
    nominal::Vector{Float64}
end

function activity_type(::Union{SampleLibrary{S},StochasticWorkload{S}}) where {S}
    return S
end
idle_activity(w::SampleLibrary) = w.idle
idle_activity(w::StochasticWorkload) = w.library.idle
progress_unit(::Union{SampleLibrary,StochasticWorkload}) = :cycles
progress(r::StochasticWorkloadReport) = r.cycles
nominal_progress(r::StochasticWorkloadReport) = r.nominal

function instantiate(w::SampleLibrary{S}, setup) where {S}
    n = Base.length(setup.stream)
    # Every Entry of a Stream starts from its Stream's seed, so duplicates draw alike.
    seeds = [Xoshiro(rand(setup.rng, UInt64)) for _ in 1:(setup.nstreams)]
    start = [copy(seeds[setup.stream[e]]) for e in 1:n]
    return StochasticWorkload{S}(
        w,
        collect(Int, setup.stream),
        [findall(==(s), setup.stream) for s in 1:(setup.nstreams)],
        Bool[setup.multiclock[setup.stream[e]] === :link for e in 1:n],
        Union{Nothing,S}[x for x in setup.idle],
        collect(Float64, setup.nominal_frequency),
        [copy(x) for x in start],
        start,
        fill(first(w.values), n),
        zeros(n),
        zeros(Int, n),
        zeros(Int, n),
        zeros(Base.length(w.values)),
    )
end

function default_report(w::StochasticWorkload)
    n = Base.length(w.stream)
    return StochasticWorkloadReport(zeros(n), zeros(n))
end

function rewind!(w::StochasticWorkload, e::Int)
    copy!(w.rng[e], w.start[e])
    w.left[e] = 0.0
    w.ended[e] = 0
    w.drawn[e] = 0
    return w
end

function next_input!(
    w::StochasticWorkload, out, held, report::StochasticWorkloadReport, F, V, steps_left, dt
)
    for e in eachindex(held)
        iszero(held[e]) || continue
        report.cycles[e] = 0.0
        per_step = F[e] * dt
        if w.linked[e] && iszero(w.left[e]) && _behind(w, e, held)
            out[e] = something(w.idle[w.stream[e]])
            held[e] = _wait(w, e, held)
        elseif !_ensure!(w, e)
            # The sequence has ended: held stays 0.
            continue
        elseif per_step <= 0
            out[e] = w.current[e]
            held[e] = steps_left
        elseif w.left[e] >= per_step * (1 - _STEP_TOLERANCE)
            steps = w.left[e] / per_step
            n = steps >= steps_left ? steps_left : floor(Int, steps + _STEP_TOLERANCE)
            out[e] = w.current[e]
            held[e] = n
            report.cycles[e] = n * per_step
            _work!(w, e, n * per_step, per_step)
        else
            out[e], report.cycles[e] = _mix!(w, e, per_step)
            held[e] = 1
        end
        report.nominal[e] = w.nominal[e] * held[e] * dt
    end
    return nothing
end

"""
    _behind(w::StochasticWorkload, e::Int, held) -> Bool

Return whether another *Entry* of `e`'s *Stream* is still, in time, in an event `e` has ended.
"""
function _behind(w::StochasticWorkload, e::Int, held)
    for p in w.partners[w.stream[e]]
        _still_in(w, p, e, held) && return true
    end
    return false
end

"""
    _still_in(w::StochasticWorkload, p::Int, e::Int, held) -> Bool

Return whether *Entry* `p` is still, in time, in an event *Entry* `e` has ended: it has ended
fewer, or as many with the steps that end the last of them not yet run.
"""
function _still_in(w::StochasticWorkload, p::Int, e::Int, held)
    # An event counts as ended once its last cycles are given steps, which may still be ahead.
    w.ended[p] < w.ended[e] && return true
    return w.ended[p] == w.ended[e] && iszero(w.left[p]) && held[p] > 0
end

"""
    _wait(w::StochasticWorkload, e::Int, held) -> Int

Return the steps *Entry* `e` waits: as long as the longest the *Entries* of its *Stream* still
in an event `e` has ended hold, and at least 1, so that it looks again once they move.
"""
function _wait(w::StochasticWorkload, e::Int, held)
    longest = 1
    for p in w.partners[w.stream[e]]
        _still_in(w, p, e, held) && (longest = max(longest, held[p]))
    end
    return longest
end

"""
    _ensure!(w::StochasticWorkload, e::Int) -> Bool

Draw *Entry* `e` a new event where it is between events, skipping events of no cycles; return
whether it has an event, `false` once its sequence has ended.
"""
function _ensure!(w::StochasticWorkload, e::Int)
    while iszero(w.left[e])
        w.drawn[e] >= w.library.length && return false
        value, cycles = _draw!(w, e)
        if cycles > 0
            w.current[e], w.left[e] = value, cycles
        else
            w.ended[e] += 1
        end
    end
    return true
end

"""
    _work!(w::StochasticWorkload, e::Int, cycles::Float64, per_step::Float64) -> Nothing

Take `cycles` off *Entry* `e`'s current event, ending it where none are left, within a step's
tolerance.
"""
function _work!(w::StochasticWorkload, e::Int, cycles::Float64, per_step::Float64)
    w.left[e] -= cycles
    if w.left[e] <= _STEP_TOLERANCE * per_step
        w.left[e] = 0.0
        w.ended[e] += 1
    end
    return nothing
end

"""
    _mix!(w::StochasticWorkload{S}, e::Int, per_step::Float64) -> Tuple{S,Float64}

Run one step of *Entry* `e`, whose current event ends within it, and return the step's value,
each part weighted by its cycles in the step, and the cycles worked. What follows the event is
the next events, or, on a linked *Stream*, the idle value; where the sequence ends within the
step, the step is what it held before the end.
"""
function _mix!(w::StochasticWorkload{S}, e::Int, per_step::Float64) where {S}
    total = _fields(w.current[e]) .* w.left[e]
    covered = worked = w.left[e]
    _work!(w, e, w.left[e], per_step)
    if w.linked[e]
        total = total .+ _fields(something(w.idle[w.stream[e]])) .* (per_step - covered)
        covered = per_step
    else
        while covered < per_step * (1 - _STEP_TOLERANCE) && _ensure!(w, e)
            take = min(w.left[e], per_step - covered)
            total = total .+ _fields(w.current[e]) .* take
            covered += take
            worked += take
            _work!(w, e, take, per_step)
        end
    end
    return S((total ./ covered)...), worked
end

"""
    _draw!(w::StochasticWorkload{S}, e::Int) -> Tuple{S,Float64}

Draw *Entry* `e`'s next event from its generator: how many samples it blends, which, by their
weights, and each one's cycles; return its value, the samples' values weighted by their cycles,
and its cycles.
"""
function _draw!(w::StochasticWorkload{S}, e::Int) where {S}
    (; values, cycles, weights, counts, cumulative) = w.library
    rng = w.rng[e]
    w.drawn[e] += 1
    u = rand(rng)
    count = last(counts)
    for k in eachindex(cumulative)
        if u <= cumulative[k]
            count = counts[k]
            break
        end
    end
    sum_scores = 0.0
    for i in eachindex(weights)
        m, shape, D = weights[i]
        w.scores[i] = max(0.0, shaped_gaussian(m, shape, D; rng))
        sum_scores += w.scores[i]
    end
    total = _fields(first(values)) .* 0.0
    length_cycles = 0.0
    chosen = first(values)
    for _ in 1:count
        i = _choose(w.scores, sum_scores, rng)
        m, shape, D = cycles[i]
        c = max(0.0, shaped_gaussian(m, shape, D; rng))
        total = total .+ _fields(values[i]) .* c
        length_cycles += c
        chosen = values[i]
    end
    iszero(length_cycles) && return chosen, 0.0
    return S((total ./ length_cycles)...), length_cycles
end

"""
    _choose(scores::Vector{Float64}, total::Float64, rng) -> Int

Choose an index of `scores` with a probability in proportion to its score; uniformly where all
are 0.
"""
function _choose(scores::Vector{Float64}, total::Float64, rng)
    total > 0 || return rand(rng, eachindex(scores))
    r = rand(rng) * total
    for i in eachindex(scores)
        r -= scores[i]
        r < 0 && return i
    end
    return lastindex(scores)
end

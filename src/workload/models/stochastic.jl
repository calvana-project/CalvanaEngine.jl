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
- **`mix`** gives how many samples one *Quantum* blends, and the probability of each count:
  `[1 => 0.8, 2 => 0.2]`. A *Quantum*'s value is its samples' values weighted by their
  cycles, and its requirement their cycles' sum.
- **`length`**, the number of *Quanta* in a sequence, after which the *Stream* ends; left out,
  it never ends.
- **`seed`**, an integer, the seed its generators are built from; left out, the one
  [`workload`](@ref) derives from its own `seed`. **`generator`**, the type of its generators,
  `Xoshiro` unless given: any `AbstractRNG` built from an integer seed and copied by
  `copy!`.
- **`idle`**, a value of the samples' type, is what an *Entry* holds while it waits; left out,
  the library gives none.

# Errors

Throws `ArgumentError` where `samples` is empty, where `mix` is empty, gives a count below 1 or
a probability below 0, or probabilities summing to 0, or where `length` is below 1.

# Examples
Two kinds of work, one twice as long as the other, each *Quantum* one of them:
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
struct SampleLibrary{S<:AbstractActivity,R<:AbstractRNG}
    "Each sample's *Activity* value."
    values::Vector{S}
    "Each sample's cycles, as `shaped_gaussian`'s `(m, shape, D)`."
    cycles::Vector{NTuple{3,Float64}}
    "Each sample's weight, as `shaped_gaussian`'s `(m, shape, D)`."
    weights::Vector{NTuple{3,Float64}}
    "The numbers of samples a *Quantum* may blend."
    counts::Vector{Int}
    "The cumulative probability of each count, ending at 1."
    cumulative::Vector{Float64}
    "The *Quanta* in a sequence; `typemax(Int)` where it never ends."
    length::Int
    "The value an *Entry* holds while it waits, or `nothing`."
    idle::Union{Nothing,S}
    "The seed its generators are built from, overriding the one the stage gives; or `nothing`."
    seed::Union{Nothing,UInt64}
end

function SampleLibrary(
    samples::AbstractVector{<:NamedTuple};
    mix::AbstractVector{<:Pair{<:Integer,<:Real}}=[1 => 1.0],
    length::Union{Nothing,Integer}=nothing,
    idle=nothing,
    seed::Union{Nothing,Integer}=nothing,
    generator::Type{<:AbstractRNG}=Xoshiro,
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
    return SampleLibrary{S,generator}(
        S[sample.value for sample in samples],
        [triple(sample.cycles) for sample in samples],
        [triple(sample.weight) for sample in samples],
        Int[count for (count, _) in mix],
        cumsum(Float64[p / total for (_, p) in mix]),
        isnothing(length) ? typemax(Int) : Int(length),
        idle,
        isnothing(seed) ? nothing : UInt64(seed),
    )
end

"""
    StochasticWorkload{S,R}

The closed-loop workload model drawing each *Stream*'s sequence at random from a
[`SampleLibrary`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s *Stream*, its
generator, and the *Quanta* it has drawn. Each *Quantum* blends as many samples as `mix` draws,
chosen by their weights, its value their values weighted by their cycles, through
[`combine_activities`](@ref CalvanaEngine.Power.combine_activities), and asks for their cycles'
sum, as [`Cycles`](@ref): a *Stream* runs faster at a higher frequency, and at 0 Hz makes no
progress.

- **Every *Entry* of a *Stream* draws from a generator seeded alike**, so a duplicated
  *Stream* runs the same sequence at each clock, each at its own pace, and an *Entry* rewound
  draws the same sequence again.
- **A draw of no cycles is drawn again**, and not counted: a sequence of `length` holds that
  many *Quanta*.

Its progress is in cycles.
"""
struct StochasticWorkload{S<:AbstractActivity,R<:AbstractRNG} <: AbstractWorkloadModel
    "The library its sequences are drawn from."
    library::SampleLibrary{S,R}
    "Each *Entry*'s *Stream*."
    stream::Vector{Int}
    "Each *Entry*'s generator."
    rng::Vector{R}
    "Each *Entry*'s generator as built, which a rewind restores."
    start::Vector{R}
    "The *Quanta* each *Entry* has drawn since its sequence's start."
    drawn::Vector{Int}
    "Each sample's weight at the latest draw, a buffer."
    scores::Vector{Float64}
end

function activity_type(::Union{SampleLibrary{S},StochasticWorkload{S}}) where {S}
    return S
end
requirement_type(::StochasticWorkload) = Cycles
idle_activity(w::SampleLibrary) = w.idle
idle_activity(w::StochasticWorkload) = w.library.idle

function instantiate(w::SampleLibrary{S,R}, setup) where {S,R}
    n = Base.length(setup.stream)
    # Every Entry of a Stream starts from its Stream's seed, so duplicates draw alike.
    master = R(something(w.seed, setup.seed))
    seeds = [R(rand(master, UInt64)) for _ in 1:(setup.nstreams)]
    start = [copy(seeds[setup.stream[e]]) for e in 1:n]
    return StochasticWorkload{S,R}(
        w,
        collect(Int, setup.stream),
        [copy(x) for x in start],
        start,
        zeros(Int, n),
        zeros(Base.length(w.values)),
    )
end

function rewind!(w::StochasticWorkload, e::Int)
    copy!(w.rng[e], w.start[e])
    w.drawn[e] = 0
    return w
end

function next_quantum!(w::StochasticWorkload, e::Int, F, V)
    w.drawn[e] >= w.library.length && return nothing
    while true
        value, cycles = _draw!(w, e)
        if cycles > 0
            w.drawn[e] += 1
            return value => Cycles(cycles)
        end
    end
end

"""
    _draw!(w::StochasticWorkload{S}, e::Int) -> Tuple{S,Float64}

Draw *Entry* `e`'s next *Quantum* from its generator: how many samples it blends, which, by
their weights, and each one's cycles; return its value, the samples' values weighted by their
cycles, and its cycles.
"""
function _draw!(w::StochasticWorkload{S}, e::Int) where {S}
    (; values, cycles, weights, counts, cumulative) = w.library
    rng = w.rng[e]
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
    blend, total = first(values), 0.0
    for _ in 1:count
        i = _choose(w.scores, sum_scores, rng)
        m, shape, D = cycles[i]
        c = max(0.0, shaped_gaussian(m, shape, D; rng))
        c > 0 || continue
        blend =
            iszero(total) ? values[i] : combine_activities((blend, values[i]), (total, c))
        total += c
    end
    return blend, total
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

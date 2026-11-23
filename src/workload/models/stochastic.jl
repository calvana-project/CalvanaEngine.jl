# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    SampleLibrary(samples; mix=[1 => 1.0], length=nothing, idle=nothing, seed=nothing,
                  generator=Xoshiro)
    SampleLibrary(samples, table; <keyword arguments>)

A library of samples, for any chip, from which a [`StochasticWorkload`](@ref) draws its
sequences at random, one for each *Stream* by default. It is not itself a workload model:
[`instantiate`](@ref CalvanaEngine.Power.instantiate) builds the workload from it for one chip's
*Entries*, which [`build_workload`](@ref) does for each library it is given.

- **`samples`** holds each sample as `(value = a, cycles = d, weight = g)` or `(value = a,
  seconds = d, weight = g)`: its *Activity* value; how much it asks for, cycles, which run
  faster at a higher clock, or seconds, which last the same at any, drawn from `d`; and its
  weight, a score drawn from `g` at each *Quantum*, which decides how likely it is to be
  chosen, a draw below 0 read as 0. Where every draw is 0, or any is `NaN`, the *Quantum*
  chooses among the samples uniformly. `d` and `g` are distributions, below, or numbers,
  each drawn as itself every time.
- **`table`**, given, lets each sample's `value` be a label, a `Symbol`, which the table, an
  `AbstractDict` from each label to its value, values once, when the library is built; a
  label no sample uses may be in the table. The keywords are the same.
- **`mix`** gives how many samples one *Quantum* blends, and the probability of each count:
  `[1 => 0.8, 2 => 0.2]`. A *Quantum* is of its first sample's kind, cycles or seconds, and
  blends samples of that kind only: its value is theirs weighted by what each asks for, and
  its requirement their sum.
- **`length`**, the number of *Quanta* in a sequence, after which the *Stream* ends; left out,
  it never ends.
- **`idle`**, a value of the samples' type, is what an *Entry* holds while it waits; left out,
  the library gives none. It is a value with a `table` too: `idle = table[:quiet]`.
- **`seed`**, an integer, the seed its generators are built from; left out, the one
  [`build_workload`](@ref) derives from its own `seed`. **`generator`**, the type of its generators,
  `Xoshiro` unless given: any `AbstractRNG` built from an integer seed and copied by
  `copy!`.

The progress of its samples of cycles is measured at each *Entry*'s nominal frequency, and is
`NaN` where none is given (see [`build_workload`](@ref)).

# Distributions

A sample's `cycles`, `seconds` and `weight` are each a distribution: a value `d` that answers

- **`rand(rng, d)`**, one real number drawn with the generator `rng`, at each *Quantum*;
- **`minimum(d)`**, for `cycles` and `seconds`, the least value `d` draws, which the
  constructor reads once and requires to be finite and above 0, so that every *Quantum* lasts
  some time; Base's `minimum` of a collection does not count;
- **`maximum(d)`**, optional, the most it draws, required to be finite where `d` gives it.

A number is taken as a [`ShapedGaussian`](@ref) of bound `0`, which draws it every time, so
it sits beside `ShapedGaussian`s as one type; beside a distribution of another type it is
two types, refused below.

[`ShapedGaussian`](@ref) answers all three, as does every univariate distribution of
[Distributions.jl](https://github.com/JuliaStats/Distributions.jl). One whose values reach 0
or below, such as a `Normal` or a `LogNormal`, is given a floor, `truncated(d; lower = ε)`,
which also sets how short a *Quantum* can be. A type of one's own adds a method of
`Random.rand` and one of `Base.minimum`, as in the last example below.

# Errors

Throws `ArgumentError`:

- where `samples` is empty, or a sample has no `value` or `weight`, or gives both `cycles`
  and `seconds`, or neither;
- where a sample's `value` is a label and no `table` is given, or is a value and a `table` is
  given, naming the sample;
- where `table` has no value for some of the samples' labels, naming every one;
- where a sample's `cycles` or `seconds` can be 0 or less, its `minimum` not above 0, or its
  distribution has no `minimum`;
- where a sample's `cycles` or `seconds` can be infinite, its `minimum`, or its `maximum`
  where it has one, not finite: a *Quantum* ends, and a *Stream* that repeats or holds its
  samples says so with `at_end` (see [`build_workload`](@ref));
- where a distribution is a `Tuple` or an array, which `rand` would draw an element of;
- where the samples' `cycles` and `seconds` are not all of one type, or their weights not all
  of one;
- where `mix` is empty, gives a count below 1 or a probability not finite and 0 or more, or
  probabilities summing to 0, or where `length` is below 1;
- where `mix` may blend several samples and a field of their values is an integer or no
  number: a *Quantum*'s value is the mean of each field of its samples, weighted by what each
  asks for.

# Examples
Work bound by the clock, and work bound by memory, which a lower clock does not slow:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: SampleLibrary, ShapedGaussian, validate_workload_model

julia> compute, memory = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(2e-10, 0.0, 0.1);

julia> around(mean, bound) = ShapedGaussian(; mean, bound, tightness=0.5);

julia> samples = [
           (value = compute, cycles = around(2e6, 1e6), weight = around(2.0, 1.0)),
           (value = memory, seconds = around(4e-4, 2e-4), weight = around(1.0, 0.5)),
       ];

julia> w = SampleLibrary(samples; mix = [1 => 0.8, 2 => 0.2], length = 100);

julia> validate_workload_model(w) === w
true

julia> SampleLibrary([(value = compute, cycles = around(1e6, 2e6), weight = around(1.0, 0.0))])
ERROR: ArgumentError: sample 1's `cycles` can be -1.0e6, the least its distribution draws; a Quantum lasts some time, so give one whose `minimum` is above 0, such as a ShapedGaussian with mean − |bound| > 0
```
A distribution of one's own, uniform between two bounds:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: SampleLibrary, validate_workload_model

julia> import Random

julia> struct Between
           low::Float64
           high::Float64
       end

julia> Random.rand(rng::Random.AbstractRNG, d::Between) = d.low + (d.high - d.low) * rand(rng);

julia> Base.minimum(d::Between) = d.low;

julia> w = SampleLibrary([
           (value = CMOSActivity(1e-9, 0.0, 0.0), cycles = Between(1e6, 3e6), weight = Between(0.5, 1.5)),
       ]);

julia> validate_workload_model(w) === w
true
```
"""
struct SampleLibrary{S<:AbstractActivity,L,W,R<:AbstractRNG,K}
    "Each sample's *Activity* value."
    values::Vector{S}
    "The distribution of what each sample asks for, cycles or seconds."
    amounts::Vector{L}
    "Whether each sample asks for cycles, `true`, or seconds, `false`."
    in_cycles::Vector{Bool}
    "The distribution of each sample's weight."
    weights::Vector{W}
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
        isfinite(p) && p >= 0 ||
            throw(ArgumentError("`mix` gives $(count) samples a probability of $(p)"))
    end
    total = sum(last, mix)
    total > 0 || throw(ArgumentError("`mix`'s probabilities sum to 0"))
    isnothing(length) ||
        length >= 1 ||
        throw(ArgumentError("`length` is $(length); a sequence has 1 event or more"))
    samples = [_as_draws(i, sample) for (i, sample) in enumerate(samples)]
    foreach(_check_sample, eachindex(samples), samples)
    _check_unlabelled(
        samples, (:value,), "sample", "the library", "SampleLibrary(samples, table; …)"
    )
    amounts = [
        haskey(sample, :cycles) ? sample.cycles : sample.seconds for sample in samples
    ]
    weights = [sample.weight for sample in samples]
    # One concrete type per role, so that every draw in the simulation's loop is compiled
    # ahead rather than dispatched on the value.
    _check_one_type("`cycles` and `seconds`", amounts)
    _check_one_type("weights", weights)
    S = typeof(first(samples).value)
    any(count >= 2 && p > 0 for (count, p) in mix) && _check_blendable(S)
    in_cycles = Bool[haskey(sample, :cycles) for sample in samples]
    # What its Quanta ask for, as a type: a library of one kind asks for that kind alone, so
    # that the manager serving it carries no second kind.
    K = if all(in_cycles)
        Cycles
    elseif any(in_cycles)
        Union{Cycles,Seconds}
    else
        Seconds
    end
    return SampleLibrary{S,eltype(amounts),eltype(weights),generator,K}(
        S[sample.value for sample in samples],
        amounts,
        in_cycles,
        weights,
        Int[count for (count, _) in mix],
        cumsum(Float64[p / total for (_, p) in mix]),
        isnothing(length) ? typemax(Int) : Int(length),
        idle,
        isnothing(seed) ? nothing : UInt64(seed),
    )
end

function SampleLibrary(
    samples::AbstractVector{<:NamedTuple}, table::AbstractDict{Symbol}; kw...
)
    valued = _valued(samples, (:value,), table, "sample", "SampleLibrary(samples; …)")
    return SampleLibrary(valued; kw...)
end

"""
    _as_draws(i::Int, sample::NamedTuple) -> NamedTuple

Return `sample`, the `i`-th, with each number given for `cycles`, `seconds` or `weight`
replaced by a [`ShapedGaussian`](@ref) of bound `0`, which draws that number every time.
Throws `ArgumentError` for a number that is `NaN`, naming the sample and the field.
"""
function _as_draws(i::Int, sample::NamedTuple)
    for key in (:cycles, :seconds, :weight)
        haskey(sample, key) &&
            sample[key] isa Real &&
            isnan(sample[key]) &&
            throw(
                ArgumentError(
                    "sample $(i)'s `$(key)` is NaN; give a number or a distribution"
                ),
            )
    end
    # A number is not a distribution: `rand` cannot draw from it and it has no `minimum`. A
    # ShapedGaussian of bound 0 gives its mean at once, and is of the type the other samples
    # most often use, so that a role keeps one type.
    fixed = (;
        (
            key => ShapedGaussian(; mean=sample[key], bound=0, tightness=0) for
            key in (:cycles, :seconds, :weight) if
            haskey(sample, key) && sample[key] isa Real
        )...,
    )
    return merge(sample, fixed)
end

"""
    _check_blendable(S::Type) -> Nothing

Throw `ArgumentError` where a field of `S`, the samples' *Activity* type, is not a real number
a *Quantum* blending several samples can average, an integer or no number at all, naming it.
"""
function _check_blendable(S::Type)
    field = _unaverageable_field(S)
    isnothing(field) && return nothing
    name, F = field
    return throw(
        ArgumentError(
            "the samples' values, of the type `$(nameof(S))`, have the field `$(name)`, a " *
            "`$(F)`, which a Quantum blending several samples cannot average; give `mix` " *
            "counts of 1 only, or values whose fields are real numbers, not integers",
        ),
    )
end

"""
    _check_sample(i::Int, sample::NamedTuple) -> Nothing

Throw `ArgumentError` where `sample`, the `i`-th, has no `value` or `weight`, gives both
`cycles` and `seconds` or neither, asks for what can be 0 or less or infinite, or gives a
collection where a distribution is due.
"""
function _check_sample(i::Int, sample::NamedTuple)
    for key in (:value, :weight)
        haskey(sample, key) || throw(ArgumentError("sample $(i) has no `$(key)`"))
    end
    cycles, seconds = haskey(sample, :cycles), haskey(sample, :seconds)
    cycles == seconds && throw(
        ArgumentError(
            "sample $(i) gives $(cycles ? "both `cycles` and `seconds`" : "neither `cycles` " *
            "nor `seconds`"); give one: `cycles = d` for work that runs faster at a higher " *
            "clock, `seconds = d` for work that lasts the same at any",
        ),
    )
    key = cycles ? :cycles : :seconds
    _check_distribution(i, key, sample[key])
    _check_distribution(i, :weight, sample.weight)
    d = sample[key]
    # Base's `minimum(itr)` takes anything, and fails inside on a value it cannot iterate.
    which(minimum, Tuple{typeof(d)}) !== which(minimum, Tuple{Any}) || throw(
        ArgumentError(
            "sample $(i)'s `$(key)` is a $(nameof(typeof(d))), which has no method of " *
            "`minimum`; give a distribution that says the least value it draws",
        ),
    )
    least = minimum(d)
    least > 0 || throw(
        ArgumentError(
            "sample $(i)'s `$(key)` can be $(least), the least its distribution draws; a " *
            "Quantum lasts some time, so give one whose `minimum` is above 0, such as a " *
            "ShapedGaussian with mean − |bound| > 0",
        ),
    )
    # A distribution need not say the most it draws; where it does, that is checked too.
    most =
        which(maximum, Tuple{typeof(d)}) !== which(maximum, Tuple{Any}) ? maximum(d) : least
    isfinite(least) && isfinite(most) || throw(
        ArgumentError(
            "sample $(i)'s `$(key)` can be $(isfinite(least) ? most : least), so a Quantum " *
            "of it may never end; give a distribution whose values are finite, and repeat " *
            "or hold the samples with `at_end`",
        ),
    )
    return nothing
end

"""
    _check_distribution(i::Int, key::Symbol, d) -> Nothing

Throw `ArgumentError` where `d`, sample `i`'s `key`, is a `Tuple` or an array, which `rand`
draws an element of rather than a value.
"""
function _check_distribution(i::Int, key::Symbol, d)
    (d isa Tuple || d isa AbstractArray) || return nothing
    return throw(
        ArgumentError(
            "sample $(i)'s `$(key)` is $(_as_written(d)), which `rand` draws an element " *
            "of; give a distribution, such as a `ShapedGaussian`",
        ),
    )
end

"""
    _check_one_type(what::String, xs::Vector) -> Nothing

Throw `ArgumentError` where `xs`, the samples' `what`, are not all of one concrete type.
"""
function _check_one_type(what::String, xs::Vector)
    isconcretetype(eltype(xs)) && return nothing
    return throw(
        ArgumentError(
            "the samples' $(what) are of the types " *
            join(unique(string(nameof(typeof(x))) for x in xs), ", ") *
            "; give them all one type",
        ),
    )
end

"""
    StochasticWorkload{S,L,W,R,K}

The closed-loop workload model drawing its sequences at random from a
[`SampleLibrary`](@ref), built for one chip's *Entries* by
[`instantiate`](@ref CalvanaEngine.Power.instantiate): each *Entry*'s sequence, its
generator, and the *Quanta* it has drawn. Each *Quantum* blends as many samples as `mix` draws,
chosen by their weights, the first of either kind and the others of its kind, its value the
mean of each of their fields, weighted by what each asks for: it asks for their
[`Cycles`](@ref), so that it runs faster at a higher frequency and at 0 Hz makes no progress,
or their [`Seconds`](@ref), which last the same at any. Its [`requirement_type`](@ref) is
`Cycles` or `Seconds` where every sample asks for that kind, `Union{Cycles,Seconds}` where its
samples ask for both.

- **Every *Entry* reading a sequence draws from a generator seeded alike**, so a *Stream* on
  two clocks, or two *Streams* reading one sequence, run the same draws, each at its own pace,
  and an *Entry* rewound draws the same sequence again.
- **Every draw is a *Quantum***: none is of no length, so a sequence of `length` holds that
  many *Quanta*, drawn one each.
"""
struct StochasticWorkload{S<:AbstractActivity,L,W,R<:AbstractRNG,K} <: AbstractWorkloadModel
    "The library its sequences are drawn from."
    library::SampleLibrary{S,L,W,R,K}
    "Each *Entry*'s sequence."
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
requirement_type(::StochasticWorkload{S,L,W,R,K}) where {S,L,W,R,K} = K
idle_activity(w::SampleLibrary) = w.idle
idle_activity(w::StochasticWorkload) = w.library.idle

function instantiate(w::SampleLibrary{S,L,W,R,K}, setup) where {S,L,W,R,K}
    n = Base.length(setup.sequence)
    # Every Entry reading a sequence starts from that sequence's seed, so they draw alike.
    master = R(something(w.seed, setup.seed))
    seeds = [R(rand(master, UInt64)) for _ in 1:(setup.nsequences)]
    start = [copy(seeds[setup.sequence[e]]) for e in 1:n]
    return StochasticWorkload{S,L,W,R,K}(
        w,
        collect(Int, setup.sequence),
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

function next_quantum!(w::StochasticWorkload, e::Int)
    w.drawn[e] >= w.library.length && return nothing
    w.drawn[e] += 1
    return _draw!(w, e)
end

"""
    _draw!(w::StochasticWorkload{S,L,W,R,K}, e::Int) -> Pair{S,<:K}

Draw *Entry* `e`'s next *Quantum* from its generator: how many samples it blends, which, by
their weights, the first of either kind and the others of its kind, and what each asks for;
return its value, the samples' values weighted by what each asks for, and its requirement.
"""
function _draw!(w::StochasticWorkload{S,L,W,R,K}, e::Int) where {S,L,W,R,K}
    (; values, amounts, in_cycles, weights, counts, cumulative) = w.library
    rng = w.rng[e]
    u = rand(rng)
    count = last(counts)
    for k in eachindex(cumulative)
        if u <= cumulative[k]
            count = counts[k]
            break
        end
    end
    sum_cycles = sum_seconds = 0.0
    for i in eachindex(weights)
        score = max(0.0, rand(rng, weights[i]))
        w.scores[i] = score
        in_cycles[i] ? (sum_cycles += score) : (sum_seconds += score)
    end
    first_sample = _choose(w.scores, in_cycles, nothing, sum_cycles + sum_seconds, rng)
    kind = in_cycles[first_sample]
    sum_kind = kind ? sum_cycles : sum_seconds
    blend, total = values[first_sample], rand(rng, amounts[first_sample])
    for _ in 2:count
        i = _choose(w.scores, in_cycles, kind, sum_kind, rng)
        x = rand(rng, amounts[i])
        # The model's own rule for merging samples into one Quantum, apart from the step's mix,
        # `combine_activities`, which is the manager's and may depend on the frequency.
        blend = weighted_field_mean((blend, values[i]), (total, x))
        total += x
    end
    return blend => _requirement(K, kind, total)
end

"""
    _requirement(K::Type, in_cycles::Bool, x::Float64) -> K

Return a requirement of `x` of the kind `K`, a library's: where it holds both, `Cycles` where
`in_cycles`, `Seconds` otherwise.
"""
_requirement(::Type{Cycles}, ::Bool, x::Float64) = Cycles(x)
_requirement(::Type{Seconds}, ::Bool, x::Float64) = Seconds(x)
_requirement(::Type, in_cycles::Bool, x::Float64) = in_cycles ? Cycles(x) : Seconds(x)

"""
    _choose(scores::Vector{Float64}, in_cycles::Vector{Bool}, kind, total::Float64, rng) -> Int

Choose an index of `scores` among the samples of `kind`, `true` for cycles and `false` for
seconds, or among all where `kind` is `nothing`, with a probability in proportion to its score;
uniformly where all their scores are 0. `total` is the sum of their scores.
"""
function _choose(
    scores::Vector{Float64}, in_cycles::Vector{Bool}, kind, total::Float64, rng
)
    if total > 0
        r = rand(rng) * total
        chosen = 0
        for i in eachindex(scores)
            (_of_kind(in_cycles, i, kind) && scores[i] > 0) || continue
            chosen = i
            r -= scores[i]
            r < 0 && return i
        end
        # Only rounding leaves `r` at 0 or above here: the last one of a score is taken.
        return chosen
    end
    # Counted in a loop rather than by `count` over the indices, which on Julia 1.12 can leave
    # the calls between a fold over a generator in the caller's code and this one
    # unspecialised, each allocating every time it is made; the default method of
    # `combine_activities` in `power/activity.jl` says more. The form this replaces:
    #
    #     k = rand(rng, 1:count(i -> _of_kind(in_cycles, i, kind), eachindex(in_cycles)))
    n = 0
    for i in eachindex(in_cycles)
        n += _of_kind(in_cycles, i, kind)
    end
    k = rand(rng, 1:n)
    for i in eachindex(in_cycles)
        _of_kind(in_cycles, i, kind) || continue
        k -= 1
        iszero(k) && return i
    end
    return throw(AssertionError("no sample of the kind chosen, though the first was of it"))
end

"""
    _of_kind(in_cycles::Vector{Bool}, i::Int, kind) -> Bool

Return whether sample `i` is of `kind`, `true` for cycles and `false` for seconds; every sample
is where `kind` is `nothing`.
"""
_of_kind(in_cycles::Vector{Bool}, i::Int, kind::Bool) = in_cycles[i] == kind
_of_kind(::Vector{Bool}, ::Int, ::Nothing) = true

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    workload(chip_power::ChipPower, workloads::AbstractVector{<:Pair}; multiclock=nothing,
             seed=nothing, record=true) -> ChipWorkload

Set up the workloads that write the *Activity* values of `chip_power`'s *Lanes*, once, and
return them as a [`ChipWorkload`](@ref), for [`next_input!`](@ref) to advance and
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) to read.

- **`workloads`** pairs each workload with the *Lanes* it runs, by the names of the
  *Activities* [`power`](@ref CalvanaEngine.Power.power) was given: `[trace => [:COMPUTE],
  stochastic => [:MEMORY, :IO]]`. A workload numbers its *Lanes* in that order.
- **`multiclock`** says how a *Lane* on more than one clock domain runs: `:duplicate`, each
  *Entry* running the *Lane*'s sequence at its own clock. Give it for every such *Lane*, or as
  a `NamedTuple` for each, `(COMPUTE = :duplicate,)`.
- **`seed`**, an integer, makes every workload's random numbers reproducible: each is given
  its own generator, derived from it. Left out, the generators are seeded at random.
- **`record`**, `true` unless given, keeps a [`history`](@ref) of every event; without one,
  [`next_input!`](@ref) allocates nothing.

The *Entries*:

- **An *Entry*** is one *Lane* on one clock domain: a *Lane* whose *Tiles* are in one clock
  domain has one. A workload is given its *Entries* in the order of its *Lanes*, then of the
  clock domains' codes, and writes one value for each.
- **Each *Entry*'s values go to every dynamic *Channel* of its *Lane* and clock**, whatever
  their voltage domain and power model.

Each workload is built for its *Entries* by [`instantiate`](@ref
CalvanaEngine.Power.instantiate), given `(; lanes, lane, clock, rng)`: its number of *Lanes*,
each *Entry*'s *Lane* number and clock domain code, and its generator.

# Errors

Throws `ArgumentError`, naming the *Lanes*:

- where a *Lane* is no *Activity* of `chip_power`, is run by two workloads, or by none;
- where a power model a *Lane* drives reads *Activity* values of a type its workload does
  not write, naming both types;
- where a *Lane* runs on more than one clock domain and `multiclock` says nothing of it, or
  `multiclock` holds a value other than `:duplicate`.
"""
function workload(
    chip_power::ChipPower,
    workloads::AbstractVector{<:Pair};
    multiclock=nothing,
    seed::Union{Nothing,Integer}=nothing,
    record::Bool=true,
)
    names = activity_names(chip_power)
    channels = dynamic_channels(chip_power)
    models = chip_power.models
    feeder = _feeders(workloads, names)
    clocks = [
        sort!(
            unique(
                channels.clock[k] for
                k in eachindex(channels.clock) if channels.activity[k] == a
            ),
        ) for a in eachindex(names)
    ]
    _check_multiclock(multiclock, names, clocks)

    # Each workload's Entries: its Lanes in order, each on its clock domains in code order.
    lane_index = Dict(name => a for (a, name) in enumerate(names))
    entries = [
        [(l, c) for (l, name) in enumerate(lanes) for c in clocks[lane_index[name]]] for
        (_, lanes) in workloads
    ]
    entry_of = Dict(
        (lane_index[workloads[i].second[l]], c) => (i, e) for i in eachindex(entries) for
        (e, (l, c)) in enumerate(entries[i])
    )

    # Each dynamic Channel is fed by its Lane and clock's Entry, through a delivery its model
    # accepts; the Channels are numbered within each model.
    offset = [something(findfirst(==(j), channels.model), 1) - 1 for j in eachindex(models)]
    feeds = [[Tuple{Int,Int}[] for _ in models] for _ in workloads]
    problems = String[]
    for k in eachindex(channels.activity)
        a, j = channels.activity[k], channels.model[k]
        i, e = entry_of[(a, channels.clock[k])]
        reads = activity_type(models[j].dynamic)
        if isnothing(_delivery(workloads[i].first, reads))
            message =
                "the Lane `:$(names[a])` drives $(nameof(typeof(models[j].dynamic))), which " *
                "reads $(nameof(reads)); its workload writes " *
                "$(nameof(_written_type(workloads[i].first)))"
            message in problems || push!(problems, message)
            continue
        end
        push!(feeds[i][j], (e, k - offset[j]))
    end
    isempty(problems) || throw(
        ArgumentError(
            join(problems, "; ") *
            "; give the Lane a workload that writes what its model reads, or Reroute it",
        ),
    )

    master = isnothing(seed) ? Xoshiro() : Xoshiro(seed)
    bound = Tuple(
        _bind(
            w,
            Symbol[name for name in lanes],
            entries[i],
            [
                _Route(first.(feeds[i][j]), last.(feeds[i][j]), _route_delivery(w, model))
                for (j, model) in enumerate(models)
            ],
            Xoshiro(rand(master, UInt64)),
            record,
        ) for (i, (w, lanes)) in enumerate(workloads)
    )
    values = Tuple(
        Vector{activity_type(model.dynamic)}(undef, count(==(j), channels.model)) for
        (j, model) in enumerate(models)
    )
    per_model(codes) = [codes[channels.model .== j] for j in eachindex(models)]
    return ChipWorkload(
        bound, values, per_model(channels.voltage), per_model(channels.clock), record, 0, 0
    )
end

"""
    _feeders(workloads, names::Vector{Symbol}) -> Dict{Symbol,Int}

Return which of `workloads` runs each *Lane*, by name; throw `ArgumentError` where a *Lane* is
none of `names`, is run by two workloads, or where one of `names` is run by none.
"""
function _feeders(workloads, names::Vector{Symbol})
    feeder, unknown, twice = Dict{Symbol,Int}(), Symbol[], Symbol[]
    for (i, (_, lanes)) in enumerate(workloads), name in lanes
        name in names || (push!(unknown, name); continue)
        haskey(feeder, name) ? push!(twice, name) : (feeder[name] = i)
    end
    unfed = [name for name in names if !haskey(feeder, name)]
    problems = String[]
    listing(lanes) = join(("`:$(name)`" for name in unique(lanes)), ", ")
    isempty(unknown) || push!(
        problems,
        "the Lanes $(listing(unknown)) are no Activity of the chip's power, whose Activities " *
        "are $(listing(names))",
    )
    isempty(twice) ||
        push!(problems, "the Lanes $(listing(twice)) are run by two workloads")
    isempty(unfed) || push!(problems, "the Lanes $(listing(unfed)) are run by no workload")
    isempty(problems) || throw(ArgumentError(join(problems, "; ")))
    return feeder
end

"""
    _check_multiclock(multiclock, names::Vector{Symbol}, clocks::Vector{Vector{Int}})
        -> Nothing

Throw `ArgumentError` where `multiclock` holds a value other than `:duplicate`, names a *Lane*
that is none of `names`, or says nothing of a *Lane* whose `clocks` are more than one.
"""
function _check_multiclock(multiclock, names::Vector{Symbol}, clocks::Vector{Vector{Int}})
    accepted = (:duplicate,)
    given = multiclock isa NamedTuple ? collect(pairs(multiclock)) : Pair{Symbol,Any}[]
    if !(isnothing(multiclock) || multiclock isa Symbol || multiclock isa NamedTuple) ||
        (multiclock isa Symbol && !(multiclock in accepted)) ||
        any(((_, v),) -> !(v in accepted), given)
        throw(
            ArgumentError(
                "`multiclock` is $(repr(multiclock)); give `:duplicate`, for every Lane, or " *
                "a NamedTuple of it for each, such as `(COMPUTE = :duplicate,)`",
            ),
        )
    end
    unknown = [name for (name, _) in given if !(name in names)]
    isempty(unknown) || throw(
        ArgumentError(
            "`multiclock` names " *
            join(("`:$(name)`" for name in unknown), ", ") *
            ", which are no Lane of the chip's power",
        ),
    )
    silent = [
        "`:$(names[a])` (clock domains $(join(clocks[a], ", ")))" for
        a in eachindex(names) if
        length(clocks[a]) > 1 && isnothing(_multiclock(multiclock, names[a]))
    ]
    isempty(silent) || throw(
        ArgumentError(
            "the Lanes " *
            join(silent, ", ") *
            " run on more than one clock domain; say how each runs with `multiclock`, such " *
            "as `multiclock = :duplicate`",
        ),
    )
    return nothing
end

"""
    _multiclock(multiclock, name::Symbol) -> Symbol, or nothing

Return what `multiclock` says of the *Lane* `name`, or `nothing` where it says nothing.
"""
_multiclock(::Nothing, ::Symbol) = nothing
_multiclock(multiclock::Symbol, ::Symbol) = multiclock
_multiclock(multiclock::NamedTuple, name::Symbol) = get(multiclock, name, nothing)

"""
    _delivery(w::AbstractWorkload, reads::Type) -> callable, or nothing

Return how the values `w` writes become values of the type `reads` a power model reads,
`(x, V, F) -> y`, or `nothing` where they cannot.
"""
function _delivery(w::AbstractWorkload, reads::Type)
    # A model reading NoActivity needs nothing of any workload's values.
    reads === NoActivity && return _Nothing()
    return _own_delivery(w, reads)
end

"""
    _own_delivery(w::AbstractWorkload, reads::Type) -> callable, or nothing

Return how `w`'s own values become values of the type `reads`, or `nothing` where they cannot:
as they are, where `w` writes that type.
"""
function _own_delivery(w::AbstractWorkload, reads::Type)
    return reads === activity_type(w) ? _Same() : nothing
end

"""
    _route_delivery(w::AbstractWorkload, model::PowerModel) -> callable

Return the delivery of `w`'s values to `model`'s dynamic *Channels*: the one `_delivery`
gives, or one never called where `w` feeds none of them.
"""
function _route_delivery(w::AbstractWorkload, model::PowerModel)
    return something(_delivery(w, activity_type(model.dynamic)), _Same())
end

"""
    _written_type(w::AbstractWorkload) -> Type

Return the type of the values `w` writes into its *Entries*.
"""
_written_type(w::AbstractWorkload) = activity_type(w)

"""
    _bind(w::AbstractWorkload, lanes, entries, routes, rng, record::Bool) -> _Bound

Build `w` for its `entries`, `(lane, clock)` pairs, and return it with the buffers, report,
routes and history the manager keeps for it.
"""
function _bind(w::AbstractWorkload, lanes, entries, routes, rng, record::Bool)
    lane, clock = first.(entries), last.(entries)
    built = instantiate(w, (; lanes=length(lanes), lane, clock, rng))
    T = _written_type(built)
    n = length(entries)
    history = (;
        event=Int[],
        entry=Int[],
        lane=Symbol[],
        clock=Int[],
        start=Int[],
        steps_held=Int[],
        progress=Float64[],
        nominal_progress=Float64[],
        (name => fieldtype(T, name)[] for name in fieldnames(T))...,
    )
    return _Bound(
        built,
        lanes,
        lane,
        clock,
        Vector{T}(undef, n),
        zeros(Int, n),
        zeros(Bool, n),
        zeros(n),
        default_report(built),
        Tuple(routes),
        history,
    )
end

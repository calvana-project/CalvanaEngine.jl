# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    workload(chip_power::ChipPower, workloads::AbstractVector{<:Pair}; multiclock=nothing,
             idle=(;), at_end=:hold, until=:first, seed=nothing, record=true) -> ChipWorkload

Set up the workloads that write the *Activity* values of `chip_power`'s *Streams*, once, and
return them as a [`ChipWorkload`](@ref), for [`next_input!`](@ref) to advance and
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) to read.

- **`workloads`** pairs each workload with the *Streams* it runs, by the names of the
  *Activities* [`power`](@ref CalvanaEngine.Power.power) was given: `[trace => [:COMPUTE],
  stochastic => [:MEMORY, :IO]]`. A workload numbers its *Streams* in that order.
- **`multiclock`** says how a *Stream* on more than one clock domain runs: `:duplicate`, each
  *Entry* running the *Stream*'s sequence at its own clock, or `:link`, its *Entries* waiting
  for each other at each end of a phase, the faster holding an idle value meanwhile. Give it
  for every such *Stream*, or as a `NamedTuple`, `(COMPUTE = :link,)`.
- **`idle`** gives a *Stream*'s idle value, of the type its workload writes, as a `NamedTuple`,
  `(COMPUTE = CMOSActivity(1e-10, 0.0, 0.0),)`; a *Stream* given none takes its workload's
  [`idle_activity`](@ref).
- **`at_end`** says what a *Stream* does when its sequence ends: `:restart`, it starts again on
  its own; `:restart_together`, it holds its idle value until every `:restart_together` *Stream*
  of its workload has ended, and they start again at once; `:hold`, it holds its last values,
  the default; `:idle`, it holds its idle value. Give it for every *Stream*, or as a
  `NamedTuple`, `(COMPUTE = :restart,)`, the others holding.
- **`until`** says when the run ends, [`next_input!`](@ref) then returning `0`: `:first`, at
  the first *Stream*'s end, the default; `:last`, once every *Stream* has reached its end; a
  number `n`, once every *Stream* has reached it `n` times; `:limit`, never, the simulation's
  own limit ending the run.
- **`seed`**, an integer, makes every workload's random numbers reproducible: each is given
  its own generator, derived from it. Left out, the generators are seeded at random.
- **`record`**, `true` unless given, keeps a [`history`](@ref) of every event; without one,
  [`next_input!`](@ref) allocates nothing.

The *Entries*:

- **An *Entry*** is one *Stream* on one clock domain: a *Stream* whose *Tiles* are in one
  clock domain has one. A workload is given its *Entries* in the order of its *Streams*, then of
  the clock domains' codes, and writes one value for each.
- **Each *Entry*'s values go to every dynamic *Channel* of its *Stream* and clock**, whatever
  their voltage domain and power model.

Each workload is built by [`instantiate`](@ref CalvanaEngine.Power.instantiate)`(w, setup)`,
with the `setup` described there; how its *Entries* wait for each other is the workload's.

# Errors

Throws `ArgumentError`, naming the *Streams*:

- where a *Stream* is no *Activity* of `chip_power`, is run by two workloads, or by none;
- where a power model a *Stream* drives reads *Activity* values of a type its workload does
  not write, naming both types;
- where a *Stream* runs on more than one clock domain and `multiclock` says nothing of it, or
  `multiclock` holds a value other than `:duplicate` and `:link`;
- where a linked *Stream*, or one whose `at_end` is `:idle` or `:restart_together`, has no idle
  value, or `idle` gives one of a type its workload does not write;
- where `at_end` holds a value other than the four, or `until` other than `:first`, `:last`,
  `:limit` or a positive integer;
- where `multiclock`, `idle` or `at_end` names a *Stream* that is no *Activity* of
  `chip_power`.

# Examples
A core whose one *Activity* replays a trace, set up and stepped:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, dynamic_power!, power, power_models

julia> using CalvanaEngine.Workload: TraceReplay, activity_values, next_input!, workload

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree:
         - {block: CORE, voltage_domain: VDD, clock_domain: CLK, power_model: default}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip, catalog) = compile(description, floorplan);

julia> chip_power = power(chip, align(catalog, PowerModelType, power_models());
                          activities=[:COMPUTE => tiles(catalog, "/CORE")]);

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> wl = workload(chip_power, [TraceReplay([[0.002 => busy, 0.0015 => quiet]]) => [:COMPUTE]])
ChipWorkload: 1 workload, 1 Stream, 1 Entry

julia> next_input!(wl, [2e9], [0.8], 100, 1e-3)    # F and V by code; steps of 1 ms
2

julia> dynamic_power!(chip_power, [0.8], [2e9], activity_values(wl))    # the core, in W
1-element Vector{Float64}:
 1.2800000000000002
```
"""
function workload(
    chip_power::ChipPower,
    workloads::AbstractVector{<:Pair};
    multiclock=nothing,
    idle::NamedTuple=(;),
    at_end=:hold,
    until=:first,
    seed::Union{Nothing,Integer}=nothing,
    record::Bool=true,
)
    names = activity_names(chip_power)
    channels = dynamic_channels(chip_power)
    power_models = chip_power.models
    _feeders(workloads, names)
    clocks = _clocks(chip_power)
    streams = [Symbol[name for name in s] for (_, s) in workloads]
    _check_flags(multiclock, idle, at_end, names, clocks, workloads, streams)
    _check_until(until)
    generators = _generators(seed, length(workloads))
    setups = [
        _setup(w, streams[i], names, clocks, multiclock, idle, generators[i]) for
        (i, (w, _)) in enumerate(workloads)
    ]

    # Each dynamic Channel is fed by the Entry of its Stream and clock, through a delivery its
    # model accepts; the Channels are numbered within each model.
    entry_of = Dict(
        (streams[i][setup.stream[e]], setup.clock[e]) => (i, e) for
        (i, setup) in enumerate(setups) for e in eachindex(setup.stream)
    )
    offset = [
        something(findfirst(==(j), channels.model), 1) - 1 for j in eachindex(power_models)
    ]
    feeds = [[Tuple{Int,Int}[] for _ in power_models] for _ in workloads]
    problems = String[]
    for k in eachindex(channels.activity)
        name, j = names[channels.activity[k]], channels.model[k]
        i, e = entry_of[(name, channels.clock[k])]
        reads = activity_type(power_models[j].dynamic)
        if isnothing(_delivery(workloads[i].first, reads))
            message =
                "the Stream `:$(name)` drives $(nameof(typeof(power_models[j].dynamic))), " *
                "which reads $(nameof(reads)); its workload writes " *
                "$(nameof(_written_type(workloads[i].first)))"
            message in problems || push!(problems, message)
            continue
        end
        push!(feeds[i][j], (e, k - offset[j]))
    end
    isempty(problems) || throw(
        ArgumentError(
            join(problems, "; ") *
            "; give the Stream a workload that writes what its model reads, or Reroute it",
        ),
    )

    bound = Tuple(
        _bind(
            w,
            streams[i],
            setups[i],
            [
                _Route(first.(feeds[i][j]), last.(feeds[i][j]), _route_delivery(w, model))
                for (j, model) in enumerate(power_models)
            ],
            record,
            Symbol[_at_end(at_end, name) for name in streams[i]],
        ) for (i, (w, _)) in enumerate(workloads)
    )
    values = Tuple(
        Vector{activity_type(model.dynamic)}(undef, count(==(j), channels.model)) for
        (j, model) in enumerate(power_models)
    )
    per_model(codes) = [codes[channels.model .== j] for j in eachindex(power_models)]
    return ChipWorkload(
        bound,
        values,
        per_model(channels.voltage),
        per_model(channels.clock),
        record,
        until isa Symbol ? until : Int(until),
        0,
        0,
    )
end

"""
    instantiate(w::AbstractWorkload, chip_power::ChipPower, streams::AbstractVector{Symbol};
                multiclock=nothing, idle=(;), seed=nothing)

Return `w` built for the *Entries* of `chip_power`'s *Streams* `streams`, as
[`workload`](@ref) builds it for them: the `setup` is derived from the chip's power, with
`multiclock`, `idle` and `seed` as `workload` takes them, then given to `instantiate(w, setup)`.
For building a workload by hand, such as in a test or an example; given the same `seed`, it is
the workload `workload(chip_power, [w => streams]; seed)` builds.

Throws `ArgumentError` as `workload` does, except that the *Activities* `streams` leaves out
are not refused: a workload built by hand need not run them all.
"""
function instantiate(
    w::AbstractWorkload,
    chip_power::ChipPower,
    streams::AbstractVector{Symbol};
    multiclock=nothing,
    idle::NamedTuple=(;),
    seed::Union{Nothing,Integer}=nothing,
)
    names, given = _streams_setup(w, chip_power, streams, multiclock, idle)
    setup = _setup(
        w, given, names, _clocks(chip_power), multiclock, idle, only(_generators(seed, 1))
    )
    return instantiate(w, setup)
end

"""
    _setup(w::AbstractWorkload, streams::Vector{Symbol}, names::Vector{Symbol},
           clocks::Vector{Vector{Int}}, multiclock, idle::NamedTuple, rng) -> NamedTuple

Return what `w` is built with for the *Streams* `streams`: `(; nstreams, stream, clock, rng,
multiclock, idle)`, its *Entries* each *Stream* on its `clocks` in code order, and for each
*Stream* its flag, `:duplicate` where it has one clock and `multiclock` says nothing, and its
idle value, the one `idle` gives, else `w`'s, else `nothing`.
"""
function _setup(w, streams, names, clocks, multiclock, idle, rng)
    index = Dict(name => a for (a, name) in enumerate(names))
    entries = [(s, c) for (s, name) in enumerate(streams) for c in clocks[index[name]]]
    T = _written_type(w)
    return (;
        nstreams=length(streams),
        stream=first.(entries),
        clock=last.(entries),
        rng,
        multiclock=Symbol[
            something(_multiclock(multiclock, name), :duplicate) for name in streams
        ],
        idle=Union{Nothing,T}[_idle(idle, name, w) for name in streams],
    )
end

"""
    _idle(idle::NamedTuple, name::Symbol, w::AbstractWorkload) -> idle value, or nothing

Return the idle value of the *Stream* `name`: the one `idle` gives, else `w`'s
[`idle_activity`](@ref), else `nothing`.
"""
_idle(idle::NamedTuple, name::Symbol, w) = get(() -> idle_activity(w), idle, name)

"""
    _clocks(chip_power::ChipPower) -> Vector{Vector{Int}}

Return the clock domain codes of each *Activity*'s dynamic *Channels*, in code order, the
*Activities* in the order of `activity_names(chip_power)`.
"""
function _clocks(chip_power::ChipPower)
    channels = dynamic_channels(chip_power)
    return [
        sort!(
            unique(
                channels.clock[k] for
                k in eachindex(channels.clock) if channels.activity[k] == a
            ),
        ) for a in eachindex(activity_names(chip_power))
    ]
end

"""
    _generators(seed, n::Int) -> Vector{Xoshiro}

Return `n` generators derived from `seed`, the `i`-th for the `i`-th workload; seeded at random
where `seed` is `nothing`.
"""
function _generators(seed, n::Int)
    master = isnothing(seed) ? Xoshiro() : Xoshiro(seed)
    return [Xoshiro(rand(master, UInt64)) for _ in 1:n]
end

"""
    _feeders(workloads, names::Vector{Symbol}; every=true) -> Nothing

Throw `ArgumentError` where a *Stream* of `workloads` is none of `names`, or is run by two of
them; and, where `every`, where one of `names` is run by none.
"""
function _feeders(workloads, names::Vector{Symbol}; every::Bool=true)
    fed, unknown, twice = Set{Symbol}(), Symbol[], Symbol[]
    for (_, streams) in workloads, name in streams
        name in names || (push!(unknown, name); continue)
        name in fed ? push!(twice, name) : push!(fed, name)
    end
    unfed = every ? [name for name in names if !(name in fed)] : Symbol[]
    problems = String[]
    listing(streams) = join(("`:$(name)`" for name in unique(streams)), ", ")
    isempty(unknown) || push!(
        problems,
        "the Streams $(listing(unknown)) are no Activity of the chip's power, whose " *
        "Activities are $(listing(names))",
    )
    isempty(twice) || push!(problems, "the Streams $(listing(twice)) are run twice")
    isempty(unfed) ||
        push!(problems, "the Streams $(listing(unfed)) are run by no workload")
    isempty(problems) || throw(ArgumentError(join(problems, "; ")))
    return nothing
end

"""
    _check_flags(multiclock, idle::NamedTuple, at_end, names::Vector{Symbol},
                 clocks::Vector{Vector{Int}}, workloads, streams::Vector{Vector{Symbol}})
        -> Nothing

Throw `ArgumentError` where `multiclock` holds a value other than `:duplicate` and `:link`;
where `multiclock` or `idle` names a *Stream* that is none of `names`; where a *Stream* of
`workloads` on more than one clock is one `multiclock` says nothing of, or is linked with no
idle value; or where `idle` gives a value of a type its *Stream*'s workload does not write.
`streams` holds each workload's *Streams*, as names.
"""
function _check_flags(
    multiclock,
    idle::NamedTuple,
    at_end,
    names::Vector{Symbol},
    clocks::Vector{Vector{Int}},
    workloads,
    streams::Vector{Vector{Symbol}},
)
    accepted = (:duplicate, :link)
    given = multiclock isa NamedTuple ? collect(pairs(multiclock)) : Pair{Symbol,Any}[]
    if !(isnothing(multiclock) || multiclock isa Symbol || multiclock isa NamedTuple) ||
        (multiclock isa Symbol && !(multiclock in accepted)) ||
        any(((_, v),) -> !(v in accepted), given)
        throw(
            ArgumentError(
                "`multiclock` is $(repr(multiclock)); give `:duplicate` or `:link`, for " *
                "every Stream, or a NamedTuple of them for each, such as `(COMPUTE = :link,)`",
            ),
        )
    end
    ends = (:restart, :restart_together, :hold, :idle)
    ending = at_end isa NamedTuple ? collect(pairs(at_end)) : Pair{Symbol,Any}[]
    if !(at_end isa Symbol || at_end isa NamedTuple) ||
        (at_end isa Symbol && !(at_end in ends)) ||
        any(((_, v),) -> !(v in ends), ending)
        throw(
            ArgumentError(
                "`at_end` is $(repr(at_end)); give `:restart`, `:restart_together`, `:hold` " *
                "or `:idle`, for every Stream, or a NamedTuple of them for each, such as " *
                "`(COMPUTE = :restart,)`",
            ),
        )
    end
    for (keyword, named) in (
        ("multiclock", first.(given)),
        ("idle", collect(keys(idle))),
        ("at_end", first.(ending)),
    )
        unknown = [name for name in named if !(name in names)]
        isempty(unknown) || throw(
            ArgumentError(
                "`$(keyword)` names " *
                join(("`:$(name)`" for name in unknown), ", ") *
                ", which are no Stream of the chip's power",
            ),
        )
    end
    index = Dict(name => a for (a, name) in enumerate(names))
    silent, unidle, idle_at_end, mistyped = String[], String[], String[], String[]
    for (i, (w, _)) in enumerate(workloads), name in streams[i]
        T = _written_type(w)
        if haskey(idle, name) && !(idle[name] isa T)
            push!(
                mistyped,
                "`:$(name)` is given a $(nameof(typeof(idle[name]))), its workload writes $(nameof(T))",
            )
        end
        if _at_end(at_end, name) in (:idle, :restart_together) &&
            isnothing(_idle(idle, name, w))
            push!(idle_at_end, "`:$(name)`")
        end
        cs = clocks[index[name]]
        length(cs) > 1 || continue
        flag = _multiclock(multiclock, name)
        isnothing(flag) && push!(silent, "`:$(name)` (clock domains $(join(cs, ", ")))")
        flag === :link && isnothing(_idle(idle, name, w)) && push!(unidle, "`:$(name)`")
    end
    isempty(silent) || throw(
        ArgumentError(
            "the Streams " *
            join(silent, ", ") *
            " run on more than one clock domain; say how each runs with `multiclock`, such " *
            "as `multiclock = :duplicate`",
        ),
    )
    isempty(unidle) || throw(
        ArgumentError(
            "the Streams " *
            join(unidle, ", ") *
            " are linked and have no idle value; give one with `idle`, such as " *
            "`idle = (COMPUTE = …,)`",
        ),
    )
    isempty(idle_at_end) || throw(
        ArgumentError(
            "the Streams " *
            join(idle_at_end, ", ") *
            " hold their idle value at their end, as `at_end` says, and have none; give one " *
            "with `idle`, such as `idle = (COMPUTE = …,)`",
        ),
    )
    isempty(mistyped) || throw(
        ArgumentError("the idle value of " * join(mistyped, "; ") * "; give it that type"),
    )
    return nothing
end

"""
    _check_until(until) -> Nothing

Throw `ArgumentError` where `until` is none of `:first`, `:last`, `:limit` and a positive
integer.
"""
function _check_until(until)
    (
        (until isa Symbol && until in (:first, :last, :limit)) ||
        (until isa Integer && until > 0)
    ) || throw(
        ArgumentError(
            "`until` is $(repr(until)); give `:first`, `:last`, `:limit`, or a number of " *
            "repetitions",
        ),
    )
    return nothing
end

"""
    _at_end(at_end, name::Symbol) -> Symbol

Return what `at_end` says the *Stream* `name` does at its end: `:hold` where it says nothing.
"""
_at_end(at_end::Symbol, ::Symbol) = at_end
_at_end(at_end::NamedTuple, name::Symbol) = get(at_end, name, :hold)

"""
    _multiclock(multiclock, name::Symbol) -> Symbol, or nothing

Return what `multiclock` says of the *Stream* `name`, or `nothing` where it says nothing.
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
    _bind(w::AbstractWorkload, streams::Vector{Symbol}, setup::NamedTuple, routes,
          record::Bool, at_end::Vector{Symbol}) -> _Bound

Build `w` with `setup`, and return it with what each of its *Streams* does at its end, and the
buffers, report, routes and history the manager keeps for it.
"""
function _bind(w::AbstractWorkload, streams, setup, routes, record::Bool, at_end)
    built = instantiate(w, setup)
    T = _written_type(built)
    n = length(setup.stream)
    history = (;
        event=Int[],
        entry=Int[],
        repetition=Int[],
        stream=Symbol[],
        clock=Int[],
        start=Int[],
        steps_held=Int[],
        progress=Float64[],
        nominal_progress=Float64[],
        (name => fieldtype(T, name)[] for name in fieldnames(T))...,
    )
    return _Bound(
        built,
        streams,
        setup.stream,
        setup.clock,
        at_end,
        Union{Nothing,T}[x for x in setup.idle],
        Vector{T}(undef, n),
        zeros(Int, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Int, n),
        ones(Int, n),
        zeros(n),
        default_report(built),
        Tuple(routes),
        history,
    )
end

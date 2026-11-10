# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The stage does every check once, so that the loop checks nothing: what each workload writes
# against what each power model reads, every Stream run once, an idle value and a nominal
# frequency where they are needed. It also routes each Entry to its Channels and builds each
# model for its Entries from what the caller wrote without a chip. See
# `docs/src/workload/structure.md`.

"""
    workload(chip_power::ChipPower, workloads::AbstractVector{<:Pair}; multiclock=nothing,
             at_end=:idle, until=:last, nominal_frequency=nothing, seed=nothing,
             record=true, quantum_boundary_snap=1e-3) -> ChipWorkload

Set up the workloads that write the *Activity* values of `chip_power`'s *Streams*, once, and
return them as a [`ChipWorkload`](@ref), for [`next_input!`](@ref) to advance and
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) to read.

- **`workloads`** pairs each workload with the *Streams* it runs, by the names of the
  *Activities* [`power`](@ref CalvanaEngine.Power.power) was given, each with its settings
  where it has any: `[trace => [:COMPUTE => (at_end = :restart,), :MEMORY], stochastic =>
  [:IO]]`. A workload numbers its *Streams* in that order. A *Stream*'s settings are:
  - **`multiclock`**, how a *Stream* on more than one clock domain runs: `:duplicate`, each
    *Entry* running its sequence at its own pace, or `:link`, its *Entries* waiting for each
    other at each *Quantum*'s end, the faster holding the idle value meanwhile;
  - **`at_end`**, what it does when its sequence ends: `:restart`, it starts again on its
    own; `:restart_together`, it holds its idle value until every `:restart_together` *Stream*
    of its workload has ended, and they start again at once; `:hold`, it holds its last
    values; `:idle`, it holds its idle value;
  - **`idle`**, its idle value, of the type its workload writes, which it holds while it waits
    and, as `at_end` says, after its end; without one, its workload's
    [`idle_activity`](@ref). Every *Stream* has one.
- **`multiclock`** and **`at_end`** give the default of each setting for every *Stream*:
  `multiclock` none, which a *Stream* on more than one clock domain must then give, and
  `at_end = :idle`.
- **`until`** says when the run ends, [`next_input!`](@ref) then returning `0`: `:first`, at
  the first *Stream*'s end; `:last`, once every *Stream* has reached its end, the default; a
  number `n`, once every *Stream* has reached it `n` times; `:limit`, never, the simulation's
  own limit ending the run. A *Stream* that is not started again, under `:idle` or `:hold`,
  has reached every number of ends once it ends, so that `n` waits for the *Streams* that
  repeat; so has one whose repetition takes no time, ending where it started, which is not
  started again.
- **`nominal_frequency`** holds each clock domain's nominal frequency, in Hz, by code, as `F`
  is passed to [`next_input!`](@ref): what progress is measured at (see [`report`](@ref)).
  Left out, every *Entry*'s is unknown, which only a workload asking for [`Seconds`](@ref)
  alone accepts.
- **`seed`**, an integer, makes every workload's random numbers reproducible: each is given a
  seed of its own, derived from it, from which a workload that draws builds its generators.
  Left out, the seeds are drawn at random.
- **`record`**, `true` unless given, keeps a [`history`](@ref) of every event; without one,
  [`next_input!`](@ref) allocates nothing.
- **`quantum_boundary_snap`**, a fraction of a step from `0` to `0.5`, `1e-3` unless given:
  a *Quantum*'s end within it before the end of the step it falls in, or within it past a
  step boundary the *Quantum* has crossed, is read as on that boundary, so that a *Quantum*
  meant to last whole steps holds them whole, with no sliver of the next mixed into a
  further step. The time this moves the end by is carried to the *Entry*'s next *Quantum*,
  so its timeline is never off by more than the snap, however many ends are snapped. Nothing
  else is rounded: each *Quantum* is weighted in its step by its exact time, and every wait
  at a barrier holds the idle value. At `0`, a length written as a decimal is still read
  right, `0.043` s as 43 steps of `0.001` s. A larger snap moves more of a step's value from
  one *Quantum* to the next: a value above the default is not recommended, except for a
  specific case that needs it.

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
- where a *Stream* has no idle value, its own or its workload's, or is given one of a type its
  workload does not write;
- where a *Stream* has an *Entry* with no nominal frequency, on no clock domain or on one
  `nominal_frequency` does not give, and its workload asks for requirements other than
  [`Seconds`](@ref), whose progress depends on it;
- where a setting holds a value other than those above, a *Stream* is given a setting other
  than the three, or `until` is other than `:first`, `:last`, `:limit` or a positive integer;
- where `quantum_boundary_snap` is not from `0` to `0.5`, `NaN` included, naming it.

# Examples
A core whose one *Activity* replays a trace, set up and stepped:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, dynamic_power!, power, power_models

julia> using CalvanaEngine.Workload: TraceData, activity_values, next_input!, workload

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

julia> trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet);

julia> wl = workload(chip_power, [trace => [:COMPUTE]])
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
    at_end=:idle,
    until=:last,
    nominal_frequency::Union{Nothing,AbstractVector{<:Real}}=nothing,
    seed::Union{Nothing,Integer}=nothing,
    record::Bool=true,
    quantum_boundary_snap::Real=1e-3,
)
    names = activity_names(chip_power)
    channels = dynamic_channels(chip_power)
    power_models = models(chip_power)
    clocks = _clocks(chip_power)
    streams, settings = _resolve(workloads, names, clocks, multiclock, at_end)
    _feeders(streams, names)
    _check_until(until)
    snap = _check_snap(quantum_boundary_snap)
    seeds = _seeds(seed, length(workloads))
    setups = [
        _setup(w, streams[i], names, clocks, settings[i], nominal_frequency, seeds[i]) for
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
            Symbol[set.at_end for set in settings[i]],
            snap,
            until isa Integer ? Int(until) : 0,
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
        snap,
        0,
        0,
        false,
    )
end

"""
    instantiate(w, chip_power::ChipPower, streams::AbstractVector; seed=nothing)

Return `w` built for the *Entries* of `chip_power`'s *Streams* `streams`, as
[`workload`](@ref) builds it for them: the `setup` is derived from the chip's power, with
`streams` and `seed` as `workload` takes them, then given to `instantiate(w, setup)`.
For building a workload by hand, such as in a test or an example; given the same `seed`, it is
the workload `workload(chip_power, [w => streams]; seed)` builds.

Throws `ArgumentError` as `workload` does, except that the *Activities* `streams` leaves out
are not refused: a workload built by hand need not run them all.
"""
function instantiate(
    w, chip_power::ChipPower, streams::AbstractVector; seed::Union{Nothing,Integer}=nothing
)
    # How the Entries run, end and are counted is the manager's, and the model is told none of
    # it: any `multiclock` lets a Stream on several clocks through to be built.
    setup = _alone(w, chip_power, streams, :duplicate, :idle, nothing, seed).setup
    return instantiate(w, _model_setup(setup))
end

"""
    _model_setup(setup::NamedTuple) -> NamedTuple

Return what a workload model is told of its *Entries*, out of the manager's `setup`: the number
of its *Streams*, each *Entry*'s *Stream*, and its seed. An *Entry* is a cursor to the model, a
reader of one *Stream*'s sequence; its clock, nominal frequency, `multiclock` and idle value are
the manager's.
"""
_model_setup(setup::NamedTuple) = (; setup.nstreams, setup.stream, setup.seed)

"""
    _setup(w, streams::Vector{Symbol}, names::Vector{Symbol},
           clocks::Vector{Vector{Int}}, settings::Vector{<:NamedTuple}, nominal, seed)
        -> NamedTuple

Return what `w` is built with for the *Streams* `streams`, whose resolved `settings` are given:
`(; nstreams, stream, clock, nominal_frequency, seed, multiclock, idle)`, its *Entries* each
*Stream* on its `clocks` in code order, each *Entry*'s nominal frequency from `nominal`, by
clock code, `NaN` where there is none, and for each *Stream* its flag, `:duplicate` where it
gives none, and its idle value.
"""
function _setup(w, streams, names, clocks, settings, nominal, seed)
    index = Dict(name => a for (a, name) in enumerate(names))
    entries = [(s, c) for (s, name) in enumerate(streams) for c in clocks[index[name]]]
    T = _written_type(w)
    return (;
        nstreams=length(streams),
        stream=first.(entries),
        clock=last.(entries),
        nominal_frequency=Float64[
            isnothing(nominal) || iszero(c) ? NaN : Float64(nominal[c]) for
            (_, c) in entries
        ],
        seed,
        multiclock=Symbol[something(set.multiclock, :duplicate) for set in settings],
        idle=T[set.idle for set in settings],
    )
end

"""
    _alone(w, chip_power::ChipPower, streams, multiclock, at_end, nominal, seed) -> NamedTuple
    _alone(w, names::Vector{Symbol}, clocks, streams, multiclock, at_end, nominal, seed)

Resolve and check `streams` for `w` alone, as [`workload`](@ref) does, except that not every
*Activity* need be run, and return `(; streams, settings, setup)`: the *Streams*' names, their
resolved settings, and what `w` is built with. The *Activities* are `chip_power`'s, or `names`,
each on the clock domains of `clocks` at its place.
"""
function _alone(w, chip_power::ChipPower, streams, multiclock, at_end, nominal, seed)
    return _alone(
        w,
        activity_names(chip_power),
        _clocks(chip_power),
        streams,
        multiclock,
        at_end,
        nominal,
        seed,
    )
end
function _alone(
    w, names::Vector{Symbol}, clocks, streams, multiclock, at_end, nominal, seed
)
    resolved, settings = _resolve([w => streams], names, clocks, multiclock, at_end)
    _feeders(resolved, names; every=false)
    setup = _setup(
        w, only(resolved), names, clocks, only(settings), nominal, only(_seeds(seed, 1))
    )
    return (; streams=only(resolved), settings=only(settings), setup)
end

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
    _seeds(seed, n::Int) -> Vector{UInt64}

Return `n` seeds derived from `seed`, the `i`-th for the `i`-th workload; drawn at random where
`seed` is `nothing`.
"""
function _seeds(seed, n::Int)
    master = isnothing(seed) ? Xoshiro() : Xoshiro(seed)
    return [rand(master, UInt64) for _ in 1:n]
end

"""
    _feeders(streams::Vector{Vector{Symbol}}, names::Vector{Symbol}; every=true) -> Nothing

Throw `ArgumentError` where a *Stream* of `streams`, each workload's, is none of `names`, or is
run twice; and, where `every`, where one of `names` is run by none.
"""
function _feeders(streams::Vector{Vector{Symbol}}, names::Vector{Symbol}; every::Bool=true)
    fed, unknown, twice = Set{Symbol}(), Symbol[], Symbol[]
    for given in streams, name in given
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
    _resolve(workloads, names::Vector{Symbol}, clocks::Vector{Vector{Int}}, multiclock, at_end)
        -> Tuple{Vector{Vector{Symbol}},Vector{Vector{NamedTuple}}}

Return each workload's *Streams*, by name, and each *Stream*'s settings, `(; multiclock, at_end,
idle)`: what it is given, else the default `multiclock` and `at_end` give, else, for the idle
value, its workload's. Throw `ArgumentError` where a *Stream* is given as neither a name nor a
name and its settings, or where the settings are refused (see [`workload`](@ref)).
"""
function _resolve(workloads, names, clocks, multiclock, at_end)
    _check_value(:multiclock, multiclock, (nothing, :duplicate, :link), "the default")
    _check_value(:at_end, at_end, _ENDS, "the default")
    streams = Vector{Symbol}[]
    settings = Vector{NamedTuple}[]
    for (w, given) in workloads
        pairs = [_named(stream) for stream in given]
        push!(streams, first.(pairs))
        push!(settings, [_settings(w, stream, multiclock, at_end) for stream in pairs])
    end
    _check_settings(names, clocks, workloads, streams, settings)
    return streams, settings
end

# What a Stream may do at its end.
const _ENDS = (:restart, :restart_together, :hold, :idle)

"""
    _named(stream) -> Pair{Symbol,<:NamedTuple}

Return `stream` as its name and its settings, a bare name taking none; throw `ArgumentError`
where it is neither.
"""
_named(name::Symbol) = name => (;)
_named(stream::Pair{Symbol,<:NamedTuple}) = stream
function _named(stream)
    return throw(
        ArgumentError(
            "a Stream is given as $(repr(stream)); give its name, such as `:COMPUTE`, or its " *
            "name and settings, such as `:COMPUTE => (at_end = :restart,)`",
        ),
    )
end

"""
    _settings(w, stream::Pair, multiclock, at_end) -> NamedTuple

Return the settings of `stream`, its name and what it is given: `(; multiclock, at_end, idle)`,
each as given, else the default, else, for the idle value, `w`'s. Throw `ArgumentError` where
it is given a setting other than the three, or a value other than each accepts.
"""
function _settings(w, stream::Pair, multiclock, at_end)
    name, given = stream
    unknown = [key for key in keys(given) if !(key in (:multiclock, :at_end, :idle))]
    isempty(unknown) || throw(
        ArgumentError(
            "the Stream `:$(name)` is given " *
            join(("`$(key)`" for key in unknown), ", ") *
            "; a Stream's settings are `multiclock`, `at_end` and `idle`",
        ),
    )
    set = (;
        multiclock=get(given, :multiclock, multiclock),
        at_end=get(given, :at_end, at_end),
        idle=get(() -> idle_activity(w), given, :idle),
    )
    _check_value(:multiclock, set.multiclock, (nothing, :duplicate, :link), "`:$(name)`'s")
    _check_value(:at_end, set.at_end, _ENDS, "`:$(name)`'s")
    return set
end

"""
    _check_value(setting::Symbol, value, accepted::Tuple, whose::String) -> Nothing

Throw `ArgumentError` where `value` is none of `accepted`, naming the setting and whose it is.
"""
function _check_value(setting::Symbol, value, accepted::Tuple, whose::String)
    any(a -> a === value, accepted) && return nothing
    listing = join((repr(a) for a in accepted if !isnothing(a)), ", ")
    return throw(
        ArgumentError("$(whose) `$(setting)` is $(repr(value)); give one of $(listing)")
    )
end

"""
    _check_settings(names::Vector{Symbol}, clocks::Vector{Vector{Int}}, workloads,
                    streams::Vector{Vector{Symbol}}, settings) -> Nothing

Throw `ArgumentError` where a *Stream* on more than one clock domain gives no `multiclock`;
where a *Stream* has no idle value, its own or its workload's; or where a *Stream*'s idle value
is of a type its workload does not write. Each *Stream* of `streams`, by workload, has its
resolved `settings` at the same place.
"""
function _check_settings(names, clocks, workloads, streams, settings)
    index = Dict(name => a for (a, name) in enumerate(names))
    silent, unidle, mistyped = String[], String[], String[]
    for (i, (w, _)) in enumerate(workloads), (name, set) in zip(streams[i], settings[i])
        T = _written_type(w)
        if isnothing(set.idle)
            push!(unidle, "`:$(name)`")
        elseif !(set.idle isa T)
            push!(
                mistyped,
                "`:$(name)` is a $(nameof(typeof(set.idle))), its workload writes $(nameof(T))",
            )
        end
        haskey(index, name) || continue
        cs = clocks[index[name]]
        length(cs) > 1 || continue
        isnothing(set.multiclock) &&
            push!(silent, "`:$(name)` (clock domains $(join(cs, ", ")))")
    end
    isempty(silent) || throw(
        ArgumentError(
            "the Streams " *
            join(silent, ", ") *
            " run on more than one clock domain; say how each runs, for every Stream with " *
            "`multiclock = :duplicate`, or for one with `:COMPUTE => (multiclock = :link,)`",
        ),
    )
    isempty(unidle) || throw(
        ArgumentError(
            "the Streams " *
            join(unidle, ", ") *
            " have no idle value, which a Stream holds while it waits and after its end; " *
            "give one, such as `:COMPUTE => (idle = …,)`, or a workload that gives one",
        ),
    )
    isempty(mistyped) || throw(
        ArgumentError("the idle value of " * join(mistyped, "; ") * "; give it that type"),
    )
    return nothing
end

"""
    _check_snap(snap::Real) -> Float64

Return `snap`, the *Quantum boundary snap*, as a `Float64`; throw `ArgumentError` where it is
not from `0` to `0.5`, `NaN` included, naming it.
"""
function _check_snap(snap::Real)
    # Above 0.5 no end moves further, every instant being within half a step of a boundary;
    # NaN would turn the snap off, its floor for decimals included, without a word.
    0 <= snap <= 0.5 || throw(
        ArgumentError(
            "`quantum_boundary_snap` is a fraction of a step from 0 to 0.5; $(snap) was given",
        ),
    )
    return Float64(snap)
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
    _delivery(w, reads::Type) -> callable, or nothing

Return how the values `w` writes become values of the type `reads` a power model reads,
`(x, V, F) -> y`, or `nothing` where they cannot: as they are, where `w` writes that type.
"""
_delivery(w, reads::Type) = reads === activity_type(w) ? _Same() : nothing

"""
    _route_delivery(w, model::PowerModel) -> callable

Return the delivery of `w`'s values to `model`'s dynamic *Channels*: the one `_delivery`
gives, or one never called where `w` feeds none of them.
"""
function _route_delivery(w, model::PowerModel)
    return something(_delivery(w, activity_type(model.dynamic)), _Same())
end

"""
    _written_type(w) -> Type

Return the type of the values `w` writes into its *Entries*.
"""
_written_type(w) = activity_type(w)

"""
    _check_nominal(R::Type, streams::Vector{Symbol}, setup::NamedTuple) -> Nothing

Throw `ArgumentError` where a workload whose requirements are of the type `R`, other than
[`Seconds`](@ref), has an *Entry* of `setup` with no nominal frequency, naming its *Streams*.
"""
function _check_nominal(R::Type, streams, setup)
    # Progress counts a Quantum's time at the nominal frequency; only Seconds take the same time
    # at every frequency, and so need none.
    R <: Seconds && return nothing
    unknown = unique(
        streams[setup.stream[e]] for
        e in eachindex(setup.stream) if isnan(setup.nominal_frequency[e])
    )
    isempty(unknown) && return nothing
    return throw(
        ArgumentError(
            "the Streams " *
            join(("`:$(name)`" for name in unknown), ", ") *
            " have no nominal frequency, which their workload needs to count progress: it " *
            "asks for $(_kinds(R)), and only Seconds take the same time at every " *
            "frequency; give `nominal_frequency` for their clock domains",
        ),
    )
end

"""
    _kinds(R::Type) -> String

Return the names of the requirement types `R` holds, a type or a `Union`, as a caller writes
them.
"""
_kinds(R::Type) = join((string(nameof(K)) for K in Base.uniontypes(R)), " and ")

"""
    _bind(w, streams::Vector{Symbol}, setup::NamedTuple, routes,
          record::Bool, at_end::Vector{Symbol}, snap::Float64, goal::Int) -> _Bound

Build the workload model `w` stands for with `setup`, and return it with what each of its
*Streams* does at its end, and the buffers, state, report, routes and history the manager
keeps for it, for a run at the *Quantum boundary snap* `snap` that ends once each *Stream* has
ended `goal` times, `0` where it does not count ends.
"""
function _bind(w, streams, setup, routes, record::Bool, at_end, snap::Float64, goal::Int)
    built = instantiate(w, _model_setup(setup))
    T, R, B = _written_type(built), requirement_type(built), barrier_type(built)
    _check_nominal(R, streams, setup)
    n = length(setup.stream)
    members = [findall(==(s), setup.stream) for s in 1:(setup.nstreams)]
    linked = [
        setup.multiclock[s] === :link && length(entries) > 1 ? entries : Int[] for
        (s, entries) in enumerate(members)
    ]
    history = (;
        event=Int[],
        entry=Int[],
        state=Symbol[],
        repetition=Int[],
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
        collect(Float64, setup.nominal_frequency),
        at_end,
        T[x for x in setup.idle],
        _Waits{B}(members, linked, zeros(Bool, n), Vector{B}(undef, n), zeros(Int, n)),
        any(!isempty, linked) || :restart_together in at_end || B !== Tuple{},
        Vector{T}(undef, n),
        zeros(Int, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Int, n),
        ones(Int, n),
        zeros(n),
        Vector{T}(undef, n),
        Vector{R}(undef, n),
        zeros(n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Int, n),
        ones(n),
        zeros(n),
        zeros(n),
        fill(-1.0, n),
        zeros(n),
        zeros(n),
        fill(:run, n),
        zeros(Int, n),
        default_report(built),
        Tuple(routes),
        history,
        _Given{T,R,B}(record, [T[] for _ in 1:n], [R[] for _ in 1:n], [B[] for _ in 1:n]),
        _averaging(T, n, false, snap, goal),
    )
end

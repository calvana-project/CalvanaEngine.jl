# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The stage does every check once, so that the loop checks nothing: what each workload writes
# against what each power model reads, every Stream run once, an idle value and a nominal
# frequency where they are needed. It also routes each Entry to its Channels and builds each
# model for its Entries from what the caller wrote without a chip. See
# `docs/src/workload/structure.md`.

"""
    build_workload(chip::CompiledChip, power_models_by_code::AbstractVector,
             workloads::AbstractVector{<:Pair};
             catalog=nothing, multiclock=nothing, at_end=:idle, until=:last, seed=nothing,
             record=true) -> ChipWorkload

Set up the workloads that write the *Activity* values of `chip`'s *Streams*, once, and
return them as a [`ChipWorkload`](@ref), for [`next_input!`](@ref) to advance and
[`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!) to read from the
[`build_power`](@ref CalvanaEngine.Power.build_power)`(chip, power_models_by_code)` sets up.

- **`power_models_by_code`** is what `build_power` takes: the power models by code, as
  [`align_power_models`](@ref CalvanaEngine.Compile.Catalog.align_power_models)`(catalog, library)`
  returns them.
- **`workloads`** pairs each workload with the *Streams* it runs, each with its settings
  where it has any, as `resolve_workload_streams(catalog, workloads)` returns them from the
  *Activities*' names: `resolve_workload_streams(catalog, [trace => [:COMPUTE => (at_end =
  :restart,)], library => [:IO]])`. A *Stream* is then its *Activity*'s code, the column of
  the chip's [`activity_map`](@ref CalvanaEngine.Compile.activity_map). A *Stream*'s
  settings are:
  - **`sequence`**, which of its workload's sequences it reads, by number: for a trace, its
    sequences in the order written; for a roofline's kernels apart, `1` the compute and `2`
    the memory. Left out, the *Stream*'s position among those its workload is given. Several
    *Streams* may read one sequence, each on its own, and a barrier on a sequence waits for
    every *Entry* reading it; a sequence no *Stream* reads is warned about;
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
- **`catalog`**, the [`CompiledCatalog`](@ref CalvanaEngine.Compile.Catalog.CompiledCatalog)
  `chip` was compiled with, names each *Activity* and clock domain in a message, `IO
  (Activity 2)`, where it is left out writing `Activity 2`. It is read for the names alone,
  and refused where it was compiled with another chip. [`load_setup`](@ref
  CalvanaEngine.load_setup) gives it.
- **`multiclock`** and **`at_end`** give the default of each setting for every *Stream*:
  `multiclock` none, which a *Stream* on more than one clock domain must then give, and
  `at_end = :idle`.
- **`until`** says when the workloads end, [`next_input!`](@ref) then returning `0`:
  `:first`, at the first *Stream*'s end; `:last`, once every *Stream* has reached its end, the
  default; a number `n`, once every *Stream* has reached it `n` times; `:limit`, never, the
  simulation's own limit ending them. A *Stream* that is not started again, under `:idle` or `:hold`,
  has reached every number of ends once it ends, so that `n` waits for the *Streams* that
  repeat; so has one whose repetition takes no time, ending where it started, which is not
  started again.
- **`seed`**, an integer, makes every workload's random numbers reproducible: each is given a
  seed of its own, derived from it, from which a workload that draws builds its generators.
  Left out, the seeds are drawn at random.
- **`record`**, `true` unless given, keeps a [`history`](@ref) of every event; without one,
  [`next_input!`](@ref) allocates nothing.

The *Entries*:

- **An *Entry*** is one *Stream* on one clock domain: a *Stream* whose *Tiles* are in one
  clock domain has one. A workload is given its *Entries* in the order of its *Streams*, then of
  the clock domains' codes, and writes one value for each.
- **Each *Entry*'s values go to every dynamic *Channel* of its *Stream* and clock**, whatever
  their voltage domain and power model.
- **Each *Entry*'s nominal frequency is its clock domain's**, as the chip document gives it
  ([`nominal`](@ref CalvanaEngine.Compile.nominal)): what progress is measured at (see
  [`report`](@ref)). It changes no timing; where the document gives none, the progress its
  *Quanta* of [`Cycles`](@ref) make is `NaN`.
- **A *Stream* on no clock domain gets no *Entry***, and is warned about: its *Activity*
  drives no *Tile* with a dynamic power model, so nothing it gives reaches power, and a
  barrier on it passes at once.
- **An *Activity* no workload runs** is accepted where it drives no dynamic *Channel*, such
  as one no *Leaf* runs; one that drives some is refused.

Each workload is built as [`build_workload_models`](@ref)`(chip, power_models_by_code,
workloads; seed)` builds it, by [`instantiate`](@ref CalvanaEngine.Power.instantiate)`(w, setup)`
with the `setup` described there; how its *Entries* wait for each other is the manager's.

# Errors

Throws `ArgumentError`, naming the *Streams* by their *Activities*, as `catalog` gives them:

- where `power_models_by_code`, `workloads` or `catalog` were made for another compiled chip;
- where an *Activity* drives dynamic *Channels* and no workload runs it;
- where a power model a *Stream* drives reads *Activity* values of a type its workload does
  not write, naming both types;
- where a *Stream* runs on more than one clock domain and `multiclock` says nothing of it, or
  `multiclock` holds a value other than `:duplicate` and `:link`;
- where a *Stream* has no idle value, its own or its workload's, or is given one of a type its
  workload does not write;
- where a setting holds a value other than those above, a *Stream* is given a setting other
  than the three, or `until` is other than `:first`, `:last`, `:limit` or a positive integer;
- where a workload writes an *Activity* type with a field that is an integer, or no number,
  and adds no method of [`combine_activities`](@ref CalvanaEngine.Power.combine_activities),
  whose default averages each field, naming the type and the field.

Its runs throw too: [`next_input!`](@ref) throws `ArgumentError` where a *Stream* repeats in
less than Float64 can resolve in a step, naming it.

# Examples
A core whose one *Activity* replays a trace, set up and stepped:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, build_power, dynamic_power!, power_model_library

julia> using CalvanaEngine.Workload: TraceData, activity_values, next_input!, build_workload

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: default, activity: COMPUTE}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> models = align_power_models(catalog, power_model_library());

julia> chip_power = build_power(chip, models);

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet);

julia> workloads = resolve_workload_streams(catalog, [trace => [:COMPUTE]]);

julia> wl_manager = build_workload(chip, models, workloads)
ChipWorkload: 1 workload, 1 Stream, 1 Entry

julia> next_input!(wl_manager, [2e9], [0.8], 100, 1e-3)    # F and V by code; steps of 1 ms
2

julia> dynamic_power!(chip_power, [0.8], [2e9], activity_values(wl_manager))    # in W
1-element Vector{Float64}:
 1.2800000000000002
```
"""
function build_workload(
    chip::CompiledChip,
    power_models_by_code::AbstractVector,
    workloads::AbstractVector{<:Pair};
    # `build_workload` is built from the power models already built (which Channels are dynamic,
    # the type each reads), so most of what it refuses it can say only here, in codes: the
    # names of a message come from the catalog, given for that alone, and compile cannot
    # make these checks.
    catalog::Union{Nothing,CompiledCatalog}=nothing,
    # The run-wide settings are keywords, and a scenario's arrive as a NamedTuple splatted
    # into them. A settings type of its own would be the better form if several stages came
    # to share one set, such as the simulation and the workload.
    multiclock=nothing,
    at_end=:idle,
    until=:last,
    seed::Union{Nothing,Integer}=nothing,
    record::Bool=true,
)
    _check_until(until)
    _refuse_other_catalog(chip, catalog)
    (; streams, settings, setups, channels) = _prepare(
        chip, power_models_by_code, workloads, multiclock, at_end, seed, catalog
    )
    _refuse_unfed(streams, channels, catalog)
    built = _built(workloads, setups)
    # The power models in the order `build_power` holds them, which the values are laid out in.
    by_position = _by_position(chip, power_models_by_code)

    # Each dynamic Channel is fed by the Entry of its Stream and clock, whose workload writes
    # the type its model reads; the Channels are numbered within each model.
    entry_of = Dict(
        (streams[i][setup.stream[e]], setup.clock[e]) => (i, e) for
        (i, setup) in enumerate(setups) for e in eachindex(setup.stream)
    )
    offset = [
        something(findfirst(==(j), channels.model), 1) - 1 for j in eachindex(by_position)
    ]
    feeds = [[Tuple{Int,Int}[] for _ in by_position] for _ in workloads]
    problems = String[]
    for k in eachindex(channels.activity)
        code, j = channels.activity[k], channels.model[k]
        i, e = entry_of[(code, channels.clock[k])]
        reads = activity_type(by_position[j].dynamic)
        writes = activity_type(workloads[i].first)
        if reads !== writes
            message =
                "the Stream of $(describe(catalog, ActivityName, code)) drives " *
                "$(nameof(typeof(by_position[j].dynamic))), which reads $(nameof(reads)); " *
                "its workload writes $(nameof(writes))"
            message in problems || push!(problems, message)
            continue
        end
        push!(feeds[i][j], (e, k - offset[j]))
    end
    isempty(problems) || throw(
        ArgumentError(
            join(problems, "; ") *
            "; give the Stream a workload that writes what its model reads: its values of " *
            "that type, or its labels with a table of that type",
        ),
    )

    bound = Tuple(
        _bind(
            built[i],
            streams[i],
            setups[i],
            [
                _Route(first.(feeds[i][j]), last.(feeds[i][j])) for
                j in eachindex(by_position)
            ],
            record,
            Symbol[set.at_end for set in settings[i]],
            until isa Integer ? Int(until) : 0,
        ) for (i, (w, _)) in enumerate(workloads)
    )
    values = Tuple(
        Vector{activity_type(model.dynamic)}(undef, count(==(j), channels.model)) for
        (j, model) in enumerate(by_position)
    )
    wl_manager = ChipWorkload(
        bound, values, record, until isa Symbol ? until : Int(until), chip, 0, 0, false
    )
    _each_bound(b -> _deliver_idle!(wl_manager.values, b.routes, b), wl_manager.bound)
    return wl_manager
end

"""
    _by_position(chip::CompiledChip, power_models_by_code::AbstractVector) -> Vector

Return the power models of `chip` in the order `build_power` holds them, which its dynamic
*Channels*' `model` numbers and the values are laid out by: the models of the codes its
*Tiles* use.
"""
function _by_position(chip::CompiledChip, power_models_by_code::AbstractVector)
    return [power_models_by_code[code] for code in used_codes(chip, PowerModelType)]
end

"""
    _prepare(chip::CompiledChip, power_models_by_code::AbstractVector,
             workloads::AbstractVector{<:Pair},
             multiclock, at_end, seed, catalog) -> NamedTuple

Resolve and check the *Streams* of `workloads` on `chip`, as [`build_workload`](@ref) does before
it routes them to `build_power`'s *Channels*, and return `(; streams, settings, setups,
channels)`: each workload's *Streams*, by code, their resolved settings, what each workload
is built with, and the dynamic *Channels* of `chip` under `power_models_by_code`. `catalog`
names the *Activities* in a message, or is `nothing`.
"""
function _prepare(chip, power_models_by_code, workloads, multiclock, at_end, seed, catalog)
    _refuse_other_chip(chip, workloads)
    channels = dynamic_channels(chip, power_models_by_code)
    clocks = _clocks(channels, size(activity_map(chip), 2))
    streams, settings = _resolve(workloads, clocks, multiclock, at_end, catalog)
    seeds = _seeds(seed, length(workloads))
    nominal_frequency = nominal(chip, ClockDomain)
    setups = [
        _setup(w, streams[i], clocks, settings[i], nominal_frequency, seeds[i], catalog) for
        (i, (w, _)) in enumerate(workloads)
    ]
    return (; streams, settings, setups, channels)
end

"""
    _refuse_other_chip(chip::CompiledChip, workloads::AbstractVector) -> Nothing

Throw `ArgumentError` where `workloads` was aligned for a compiled chip other than `chip`,
or holds no chip to tell.
"""
function _refuse_other_chip(chip::CompiledChip, workloads::AbstractVector)
    # Identity, not equality: only the very chip the Streams were aligned with is known to
    # code its Activities as they assume.
    hasproperty(workloads, :chip) && workloads.chip === chip && return nothing
    return throw(
        ArgumentError(
            "the workloads were not aligned for this chip; align them with the catalog " *
            "compiled with it: `resolve_workload_streams(catalog, workloads)`",
        ),
    )
end

"""
    _refuse_other_catalog(chip::CompiledChip, catalog) -> Nothing

Throw `ArgumentError` where `catalog` is a catalog compiled with a chip other than `chip`;
nothing for `catalog` of `nothing`.
"""
_refuse_other_catalog(::CompiledChip, ::Nothing) = nothing
function _refuse_other_catalog(chip::CompiledChip, catalog::CompiledCatalog)
    # Identity, as for the workloads: the names are those of the very chip compiled with it.
    catalog.chip === chip && return nothing
    return throw(
        ArgumentError(
            "the catalog was compiled with another chip than the one given; give the " *
            "catalog `compile_chip` returned with this chip",
        ),
    )
end

"""
    build_workload_models(chip::CompiledChip, power_models_by_code::AbstractVector,
                          workloads::AbstractVector{<:Pair}; seed=nothing) -> Tuple

Return every workload of `workloads` built for the *Entries* of its *Streams* on `chip`, a
workload model each, in the order of `workloads`: the models [`build_workload`](@ref) steps.
`power_models_by_code` and `workloads` are as `build_workload` takes them; each workload is given
the `setup` derived from the chip, with `seed` as `build_workload` takes it, through
`instantiate(w, setup)`. Given the same `seed`, the models are those `build_workload(chip,
power_models_by_code, workloads; seed)` builds. For building workloads by hand, such as in a
test or while writing a model: `only(build_workload_models(…))` for one.

Throws `ArgumentError` as `build_workload` does, except that no *Activity* needs a workload.
"""
function build_workload_models(
    chip::CompiledChip,
    power_models_by_code::AbstractVector,
    workloads::AbstractVector{<:Pair};
    seed::Union{Nothing,Integer}=nothing,
)
    # How the Entries run, end and are counted is the manager's, and a model is told none of
    # it: any `multiclock` lets a Stream on several clocks through to be built.
    (; setups) = _prepare(
        chip, power_models_by_code, workloads, :duplicate, :idle, seed, nothing
    )
    return _built(workloads, setups)
end

"""
    _built(workloads, setups) -> Tuple

Return each workload of `workloads` built by `instantiate(w, setup)` for the `setup` at its
place in `setups`, as a model told only its *Entries*' *Streams* and its seed.
"""
function _built(workloads, setups)
    return Tuple(
        instantiate(w, _model_setup(setup)) for ((w, _), setup) in zip(workloads, setups)
    )
end

"""
    _model_setup(setup::NamedTuple) -> NamedTuple

Return what a workload model is told of its *Entries*, out of the manager's `setup`: the
number of its sequences, each *Entry*'s sequence, and its seed. An *Entry* is a cursor to
the model, a reader of one sequence; which *Stream* it feeds, its clock, nominal frequency,
`multiclock` and idle value are the manager's.
"""
function _model_setup(setup::NamedTuple)
    return (; setup.nsequences, setup.sequence, setup.seed)
end

"""
    _setup(w, streams::Vector{Int}, clocks::Vector{Vector{Int}},
           settings::Vector{<:NamedTuple}, nominal, seed, catalog) -> NamedTuple

Return what `w` is built with for the *Streams* `streams`, by code, whose resolved
`settings` are given: `(; nstreams, nsequences, sequence, stream, clock, nominal_frequency,
seed, multiclock, idle)`, the number of its *Streams* and of its sequences, its *Entries*
each *Stream* on the clock domains `clocks` gives its code, in code order, with the sequence
each reads, each *Entry*'s nominal frequency from `nominal`, by clock code, `NaN` where
there is none, and for each *Stream* its flag, `:duplicate` where it gives none, and its idle
value. Throws and warns as [`_check_sequences`](@ref) does of the sequences
its *Streams* read; `catalog` names their *Activities* in a message, or is `nothing`.
"""
function _setup(w, streams, clocks, settings, nominal, seed, catalog)
    entries = [(s, c) for (s, code) in enumerate(streams) for c in clocks[code]]
    _warn_no_entry(streams, entries, catalog)
    nsequences = _check_sequences(w, streams, settings, catalog)
    T = activity_type(w)
    return (;
        nstreams=length(streams),
        nsequences,
        sequence=Int[settings[s].sequence for (s, _) in entries],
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
    _check_sequences(w, streams::Vector{Int}, settings, catalog) -> Int

Return the number of `w`'s sequences: as many as it has, where it says
([`_sequence_count`](@ref)), else the highest its *Streams* read. Throw `ArgumentError`
where a *Stream* of `streams`, by code, reads a sequence `w` does not have, naming both;
warn of the sequences no *Stream* reads, which give no *Entry*. `catalog` names the
*Activities* in a message, or is `nothing`.
"""
function _check_sequences(w, streams, settings, catalog)
    read = Int[set.sequence for set in settings]
    count = _sequence_count(w)
    isnothing(count) && return maximum(read; init=0)
    for (code, q) in zip(streams, read)
        q <= count || throw(
            ArgumentError(
                "the Stream of $(describe(catalog, ActivityName, code)) reads sequence " *
                "$(q), and its workload has $(count); " *
                "give a `sequence` from 1 to $(count)",
            ),
        )
    end
    unread = setdiff(1:count, read)
    isempty(unread) || @warn "the workload's sequence$(length(unread) == 1 ? "" : "s") " *
        "$(join(unread, ", ")) of $(count) $(length(unread) == 1 ? "is" : "are") read by " *
        "no Stream, and give$(length(unread) == 1 ? "s" : "") no Entry"
    return count
end

"""
    _sequence_count(w) -> Int, or nothing

Return the number of sequences the workload `w` holds, where it holds a set number, as a
trace does; `nothing` where its *Streams* each draw their own, as a library's do.
"""
_sequence_count(w) = nothing

"""
    _check_combinable(T::Type) -> Nothing

Throw `ArgumentError` where the values of the *Activity* type `T` are mixed by the default
[`combine_activities`](@ref CalvanaEngine.Power.combine_activities), which averages each field,
and a field of `T` is not a real number it can average, an integer or no number at all, naming
the field.
"""
function _check_combinable(T::Type)
    # A step mixing values averages each field in Float64 and builds a value of T from the
    # means: an integer field fails only where a mean is not whole, which depends on the data,
    # so the run would stop at some step, possibly far in.
    _mixed_by_default(T) || return nothing
    field = _unaverageable_field(T)
    isnothing(field) && return nothing
    name, F = field
    return throw(
        ArgumentError(
            "the Activity type `$(nameof(T))` has the field `$(name)`, a `$(F)`, which " *
            "the default `combine_activities` cannot average; add a method of " *
            "`combine_activities` for `$(nameof(T))` saying how its values mix",
        ),
    )
end

"""
    _unaverageable_field(T::Type) -> Union{Nothing,Tuple{Symbol,Type}}

Return the name and type of the first field of `T` that a mean taken field by field cannot
hold, an integer or no real number; `nothing` where every field is a real number that is
not an integer.
"""
function _unaverageable_field(T::Type)
    for (name, F) in zip(fieldnames(T), fieldtypes(T))
        F <: Real && !(F <: Integer) && continue
        return (name, F)
    end
    return nothing
end

"""
    _mixed_by_default(T::Type) -> Bool

Return whether a step mixes values of the *Activity* type `T` with the default
[`combine_activities`](@ref CalvanaEngine.Power.combine_activities), `T` having no method of its
own.
"""
function _mixed_by_default(T::Type)
    called = Tuple{Tuple{T,T},Tuple{Float64,Float64},Float64}
    return which(combine_activities, called) ===
           which(combine_activities, Tuple{Tuple,Tuple,Real})
end

"""
    _activities(catalog, codes) -> String

Return the *Activities* of `codes`, as [`describe`](@ref CalvanaEngine.Compile.Catalog.describe)
writes each, joined by commas.
"""
function _activities(catalog, codes)
    return join((describe(catalog, ActivityName, c) for c in codes), ", ")
end

"""
    _warn_no_entry(streams::Vector{Int}, entries, catalog) -> Nothing

Warn, naming them, of the *Streams* among `streams` that `entries`, each a *Stream*'s number and
a clock domain's code, give no *Entry*. `catalog` names the *Activities*, or is `nothing`.
"""
function _warn_no_entry(streams, entries, catalog)
    alone = [code for (s, code) in enumerate(streams) if !any(e -> first(e) == s, entries)]
    isempty(alone) && return nothing
    @warn "the Streams of $(_activities(catalog, alone)) are on no clock " *
        "domain and get no Entry: nothing they give reaches power, and a barrier on them " *
        "passes at once. On a chip, an Activity is on the clock domains of the Tiles it " *
        "drives with a dynamic power model."
    return nothing
end

"""
    _alone(w, streams, clocks::Vector{Vector{Int}}, multiclock, at_end, nominal, seed)
        -> NamedTuple

Resolve and check `streams` for `w` alone, as [`build_workload`](@ref) does, and return `(;
streams, settings, setup)`: the *Streams*' codes, their resolved settings, and what `w` is
built with. `clocks` holds the clock domains each *Stream* runs on, by its code.
"""
function _alone(w, streams, clocks, multiclock, at_end, nominal, seed)
    # Alone there is no chip, so no catalog: its Streams are named by code.
    resolved, settings = _resolve([w => streams], clocks, multiclock, at_end, nothing)
    setup = _setup(
        w, only(resolved), clocks, only(settings), nominal, only(_seeds(seed, 1)), nothing
    )
    return (; streams=only(resolved), settings=only(settings), setup)
end

"""
    _clocks(channels::NamedTuple, n::Int) -> Vector{Vector{Int}}

Return the clock domain codes of each of `n` *Activities*' dynamic *Channels*, sorted, by
*Activity* code; none for an *Activity* with no dynamic *Channel*.
"""
function _clocks(channels::NamedTuple, n::Int)
    return [
        sort!(
            unique(
                channels.clock[k] for
                k in eachindex(channels.clock) if channels.activity[k] == a
            ),
        ) for a in 1:n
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
    _refuse_unfed(streams::Vector{Vector{Int}}, channels::NamedTuple, catalog) -> Nothing

Throw `ArgumentError` naming every *Activity* that drives a dynamic *Channel* of `channels`
and that no workload runs: no *Stream* of `streams`, each workload's, has its code. `catalog`
names the *Activities*, or is `nothing`.
"""
function _refuse_unfed(streams, channels, catalog)
    fed = Set(Iterators.flatten(streams))
    unfed = sort!(unique(a for a in channels.activity if !(a in fed)))
    isempty(unfed) || throw(
        ArgumentError(
            "the Streams of $(_activities(catalog, unfed)) are run by no workload, and drive tiles " *
            "with a dynamic power model; give each a workload",
        ),
    )
    return nothing
end

"""
    _refuse_twice(codes::Vector{Int}) -> Nothing

Throw `ArgumentError` naming every *Stream* code listed more than once in `codes`.
"""
function _refuse_twice(codes::Vector{Int})
    twice = sort!(unique(c for (i, c) in enumerate(codes) if c in view(codes, 1:(i - 1))))
    isempty(twice) || throw(
        ArgumentError(
            "the Streams $(join(twice, ", ")) are listed more than once; each is run once",
        ),
    )
    return nothing
end

"""
    _resolve(workloads, clocks::Vector{Vector{Int}}, multiclock, at_end, catalog)
        -> Tuple{Vector{Vector{Int}},Vector{Vector{NamedTuple}}}

Return each workload's *Streams*, by code, and each *Stream*'s settings, `(; multiclock,
at_end, idle)`: what it is given, else the default `multiclock` and `at_end` give, else, for
the idle value, its workload's. `clocks` holds each *Stream*'s clock domains, by its code.
Throw `ArgumentError` where a *Stream* is given as neither a code nor a code and its
settings, or where the settings are refused (see [`build_workload`](@ref)); `catalog` names the
*Activities* in a message, or is `nothing`.
"""
function _resolve(workloads, clocks, multiclock, at_end, catalog)
    _check_value(:multiclock, multiclock, (nothing, :duplicate, :link), "the default")
    _check_value(:at_end, at_end, _ENDS, "the default")
    streams = Vector{Int}[]
    settings = Vector{NamedTuple}[]
    for (w, given) in workloads
        pairs = [_named(stream) for stream in given]
        push!(streams, first.(pairs))
        push!(
            settings,
            [
                _settings(w, stream, i, multiclock, at_end, catalog) for
                (i, stream) in enumerate(pairs)
            ],
        )
    end
    _check_settings(clocks, workloads, streams, settings, catalog)
    return streams, settings
end

# What a Stream may do at its end.
const _ENDS = (:restart, :restart_together, :hold, :idle)

"""
    _named(stream) -> Pair{Int,<:NamedTuple}

Return `stream` as its code and its settings, a bare code taking none; throw `ArgumentError`
where it is neither, or its code is not a positive integer.
"""
_named(code::Integer) = _named(code => (;))
function _named(stream::Pair{<:Integer,<:NamedTuple})
    code, settings = stream
    code > 0 ||
        throw(ArgumentError("a Stream's code is a positive integer; $(code) was given"))
    return Int(code) => settings
end
function _named(stream)
    return throw(
        ArgumentError(
            "a Stream is given as $(_as_written(stream)); give its code, such as `1`, or " *
            "its code and settings, such as `1 => (at_end = :restart,)`",
        ),
    )
end

"""
    _settings(w, stream::Pair, position::Int, multiclock, at_end, catalog) -> NamedTuple

Return the settings of `stream`, its name and what it is given, at `position` among its
workload's *Streams*: `(; sequence, multiclock, at_end, idle)`, each as given, else
`position` for the sequence, the default for the flags, `w`'s for the idle value. Throw
`ArgumentError` where it is given a setting other than the four, or a value other than each
accepts; `catalog` names its *Activity* in a message, or is `nothing`.
"""
function _settings(w, stream::Pair, position::Int, multiclock, at_end, catalog)
    code, given = stream
    name = describe(catalog, ActivityName, code)
    unknown = [
        key for key in keys(given) if !(key in (:sequence, :multiclock, :at_end, :idle))
    ]
    isempty(unknown) || throw(
        ArgumentError(
            "the Stream of $(name) is given " *
            join(("`$(key)`" for key in unknown), ", ") *
            "; a Stream's settings are `sequence`, `multiclock`, `at_end` and `idle`",
        ),
    )
    sequence = get(given, :sequence, position)
    sequence isa Integer && sequence >= 1 || throw(
        ArgumentError(
            "the `sequence` of the Stream of $(name) is $(_as_written(sequence)); give the number " *
            "of one of its workload's sequences, from 1",
        ),
    )
    set = (;
        sequence=Int(sequence),
        multiclock=get(given, :multiclock, multiclock),
        at_end=get(given, :at_end, at_end),
        idle=get(() -> idle_activity(w), given, :idle),
    )
    _check_value(:multiclock, set.multiclock, (nothing, :duplicate, :link), "$(name)'s")
    _check_value(:at_end, set.at_end, _ENDS, "$(name)'s")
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
        ArgumentError(
            "$(whose) `$(setting)` is $(_as_written(value)); give one of $(listing)"
        ),
    )
end

"""
    _check_settings(clocks::Vector{Vector{Int}}, workloads, streams::Vector{Vector{Int}},
                    settings, catalog) -> Nothing

Throw `ArgumentError` where a *Stream* on more than one clock domain gives no `multiclock`;
where a *Stream* has no idle value, its own or its workload's; or where a *Stream*'s idle value
is of a type its workload does not write. Each *Stream* of `streams`, by workload, has its
resolved `settings` at the same place, and its clock domains in `clocks`, by its code.
`catalog` names the *Activities* and clock domains in a message, or is `nothing`.
"""
function _check_settings(clocks, workloads, streams, settings, catalog)
    silent, unidle, mistyped = String[], String[], String[]
    for (i, (w, _)) in enumerate(workloads), (code, set) in zip(streams[i], settings[i])
        T = activity_type(w)
        name = describe(catalog, ActivityName, code)
        if isnothing(set.idle)
            push!(unidle, name)
        elseif !(set.idle isa T)
            push!(
                mistyped,
                "the Stream of $(name) is a $(nameof(typeof(set.idle))), its workload " *
                "writes $(nameof(T))",
            )
        end
        code in eachindex(clocks) || continue
        cs = clocks[code]
        length(cs) > 1 || continue
        isnothing(set.multiclock) && push!(
            silent,
            "$(name) (on $(join((describe(catalog, ClockDomain, c) for c in cs), ", ")))",
        )
    end
    isempty(silent) || throw(
        ArgumentError(
            "the Streams of " *
            join(silent, ", ") *
            " run on more than one clock domain; say how each runs, for every Stream with " *
            "`multiclock = :duplicate`, or for one with `:COMPUTE => (multiclock = :link,)`",
        ),
    )
    isempty(unidle) || throw(
        ArgumentError(
            "the Streams of " *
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
            "`until` is $(_as_written(until)); give `:first`, `:last`, `:limit`, or a " *
            "number of repetitions",
        ),
    )
    return nothing
end

"""
    _bind(built, streams::Vector{Int}, setup::NamedTuple, routes,
          record::Bool, at_end::Vector{Symbol}, goal::Int) -> _Bound

Return the workload model `built`, built for `setup`, with what each of its *Streams* does
at its end, and the buffers, state, report, routes and history the manager keeps for it, for
a run that ends once each *Stream* has ended `goal` times, `0` where it does not count ends.
"""
function _bind(built, streams, setup, routes, record::Bool, at_end, goal::Int)
    T, R, B = activity_type(built), requirement_type(built), barrier_type(built)
    _check_combinable(T)
    n = length(setup.stream)
    # A barrier names a sequence, and waits for every Entry reading it, whichever Stream it
    # feeds; `multiclock` links the Entries of one Stream, on its clock domains.
    members = [findall(==(q), setup.sequence) for q in 1:(setup.nsequences)]
    linked = [
        setup.multiclock[s] === :link && length(entries) > 1 ? entries : Int[] for
        (s, entries) in enumerate(findall(==(s), setup.stream) for s in 1:(setup.nstreams))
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
    idle = T[x for x in setup.idle]
    # Each Entry's values start as its Stream's idle value, so that a value of any type, stored
    # inline or not, can be read before the Entry is first written.
    idles() = T[idle[setup.stream[e]] for e in 1:n]
    # Read only while an Entry's next Quantum is pending, which writes it first.
    afters = Vector{B}(undef, n)
    return _Bound(
        built,
        streams,
        setup.stream,
        setup.clock,
        collect(Float64, setup.nominal_frequency),
        at_end,
        goal,
        idle,
        _Waits{B}(members, linked, zeros(Bool, n), afters, zeros(Int, n)),
        any(!isempty, linked) || :restart_together in at_end || B !== Tuple{},
        idles(),
        zeros(Int, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Int, n),
        ones(Int, n),
        ones(Int, n),
        zeros(n),
        idles(),
        Vector{R}(undef, n),
        zeros(n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Bool, n),
        zeros(Int, n),
        ones(n),
        zeros(n),
        fill(-1.0, n),
        fill(-1.0, n),
        zeros(n),
        zeros(n),
        fill(:run, n),
        zeros(Int, n),
        default_report(built),
        Tuple(routes),
        history,
        _Given{T,R,B}(record, [T[] for _ in 1:n], [R[] for _ in 1:n], [B[] for _ in 1:n]),
    )
end

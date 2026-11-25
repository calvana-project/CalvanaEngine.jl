# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    validate_workload_model(w, nsequences::Integer=1) -> w

Check that `w`, a workload model or what one is built from, joins the workload model
interface [`build_workload`](@ref) relies on, and return `w`: build it for `nsequences` sequences,
each read by two *Entries*, and call each of its methods once, on a setup made up for the purpose. It checks the interface, not the model: that each method exists,
takes what the manager passes, and returns what the manager reads. Whether the values are
right is for the model's tests.

Checked:

- [`activity_type`](@ref CalvanaEngine.Power.activity_type) names an
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) of one concrete type, the same for `w` and for the model built from it, and [`idle_activity`](@ref) gives one of
  that type or `nothing`;
- [`instantiate`](@ref CalvanaEngine.Power.instantiate) returns an
  [`AbstractWorkloadModel`](@ref), whose [`requirement_type`](@ref) is an
  [`AbstractRequirement`](@ref) stored inline, or a small `Union` of them;
- its [`barrier_type`](@ref) is a `Tuple` of conditions, `Pair{Int,Int}`, [`AllOf`](@ref) or
  [`AnyOf`](@ref), or a small `Union` of them;
- [`next_quantum!`](@ref) returns, for each *Entry*, `nothing`, a value of that type paired
  with a requirement of that type where the barrier type admits `()`, or a
  [`Quantum`](@ref) of the three types;
- [`rewind!`](@ref) returns the model, and [`default_report`](@ref) gives an
  [`AbstractWorkloadReport`](@ref) or `nothing`.

# Errors

Throws `ArgumentError` naming what failed. A method that throws on the inputs made up throws
through this function unchanged.
"""
function validate_workload_model(w, nsequences::Integer=1)
    fail(message) = throw(ArgumentError("`$(_as_written(typeof(w)))`: $(message)"))
    hasmethod(activity_type, Tuple{typeof(w)}) ||
        fail("add a method of `CalvanaEngine.Power.activity_type`")
    T = activity_type(w)
    (T <: AbstractActivity && isconcretetype(T)) ||
        fail("its values, $(_as_written(T)), are not of one concrete AbstractActivity type")
    idle = idle_activity(w)
    (isnothing(idle) || idle isa T) || fail(
        "`idle_activity` gave a $(_as_written(typeof(idle))), not a $(_as_written(T)) or " *
        "`nothing`",
    )
    setup = (;
        nsequences=Int(nsequences), sequence=repeat(1:nsequences; inner=2), seed=UInt64(1)
    )
    built = instantiate(w, setup)
    built isa AbstractWorkloadModel || fail(
        "`instantiate` returned a $(_as_written(typeof(built))), not an " *
        "AbstractWorkloadModel",
    )
    activity_type(built) === T || fail(
        "the model built writes $(_as_written(activity_type(built))), where it was given " *
        "$(_as_written(T))",
    )
    hasmethod(requirement_type, Tuple{typeof(built)}) ||
        fail("add a method of `requirement_type`")
    R = requirement_type(built)
    (R isa Type && R <: AbstractRequirement && (isbitstype(R) || Base.isbitsunion(R))) ||
        fail(
            "its requirements, $(_as_written(R)), are not an AbstractRequirement stored " *
            "inline",
        )
    B = barrier_type(built)
    (B isa Type && _is_barrier(B)) || fail(
        "its barriers, $(_as_written(B)), are not tuples of conditions, `Pair{Int,Int}`, " *
        "`AllOf` or `AnyOf`",
    )
    for e in 1:(2 * nsequences)
        quantum = next_quantum!(built, e)
        given =
            isnothing(quantum) ||
            (quantum isa Pair && quantum.first isa T && quantum.second isa R && () isa B) ||
            (
                quantum isa Quantum &&
                quantum.value isa T &&
                quantum.requirement isa R &&
                quantum.after isa B
            )
        given || fail(
            "`next_quantum!` gave $(_as_written(quantum)), not a Quantum of " *
            "$(_as_written(T)), $(_as_written(R)) and $(_as_written(B)), a " *
            "$(_as_written(T)) => $(_as_written(R)) where $(_as_written(B)) admits `()`, " *
            "or `nothing`",
        )
    end
    rewind!(built, 1) === built || fail("`rewind!` did not return the model")
    report = default_report(built)
    (isnothing(report) || report isa AbstractWorkloadReport) || fail(
        "`default_report` gave a $(_as_written(typeof(report))), not an " *
        "AbstractWorkloadReport or `nothing`",
    )
    return w
end

"""
    dry_run(chip::CompiledChip, power_models_by_code::AbstractVector,
            workloads::AbstractVector{<:Pair};
            F, dt, steps, multiclock=nothing, at_end=:idle, until=:last, seed=nothing)
        -> ChipWorkload
    dry_run(w, streams::AbstractVector, clocks::AbstractVector; F, dt, steps,
            multiclock=nothing, at_end=:idle, until=:last, nominal_frequency=nothing,
            seed=nothing) -> ChipWorkload

Run workloads with no power computed, for `steps` steps of `dt` s or until they end as
`until` says, and return the [`ChipWorkload`](@ref) they ran in, holding its
[`history`](@ref).

- **On a chip**, every workload of `workloads` runs as [`build_workload`](@ref) sets it up with
  `chip` and `power_models_by_code`, and `until` counts across all of them:
  [`build_workload`](@ref) without the power. Each *Stream* runs on the clock domains of its
  *Activity*'s dynamic *Channels*, and each *Entry*'s nominal frequency is its clock
  domain's.
- **With no chip**, the one workload `w` runs its *Streams* `streams`, each a code or a code
  and its settings, `1 => (at_end = :restart,)`, as `build_workload` is given them once aligned;
  `clocks` gives each the clock domain codes it runs on, at its place, so `[[1, 2], [1]]`
  puts the first on two clocks and the second on one. `nominal_frequency` holds each clock
  domain's nominal frequency, in Hz, by code, `NaN` or left out where it is not known.

`F` gives each clock domain's frequency, in Hz, held for the whole run; no voltage is asked
for, since no power is computed and a model is told none. On a chip, it is one number for
every clock domain, or the frequencies by name as
[`align`](@ref CalvanaEngine.Compile.Catalog.align)`(catalog, ClockDomain, (CLK = 2e9,))`
puts them in the chip's order; with no chip, a vector by code. `multiclock`, `at_end`,
`until` and `seed` are as `build_workload` takes them, the run also ending after `steps`.

For writing and checking a workload, for running a scenario's workloads without power, and
for making a trace with [`as_trace`](@ref) or [`frozen_trace`](@ref).

# Errors

- `ArgumentError` where `dt` is not finite and above 0.
- `ArgumentError` where a frequency in `F` is not finite and `0` or more, naming its clock
  domain code where `F` is a vector. At `0` Hz a *Quantum* of cycles is not served.
- On a chip, `ArgumentError` as `build_workload` throws, except that no *Activity* needs a
  workload; where `F` is a vector `align` did not return for this chip's clock domains, such
  as a plain vector; and where `F` gives no frequency for a clock domain a *Stream* runs on,
  naming the *Stream* and the code.
- With no chip, `ArgumentError` where a *Stream* is listed twice, or its code is not a
  positive integer, or it is given a clock domain code outside `1:length(F)`, naming it;
  `DimensionMismatch` where `clocks` and `streams` differ in length.
- `ArgumentError` where a *Stream* repeats in less than Float64 can resolve in a step, or
  *Entries* wait for each other with none able to go on, as [`next_input!`](@ref) throws.

# Examples
A trace run on a chip for 10 steps of 1 ms, then turned into traces: of its *Quanta*, and
frozen:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, power_model_library

julia> using CalvanaEngine.Workload: TraceData, amount, as_trace, dry_run, frozen_trace, history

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
       tree:
         - block: CORE
           voltage_domain: VDD
           clock_domain: CLK
           power_model: default
           activity: COMPUTE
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

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet);

julia> workloads = resolve_workload_streams(catalog, [trace => [:COMPUTE]]);

julia> run = dry_run(chip, models, workloads; F=2e9, dt=1e-3, steps=10);

julia> only(history(run)).steps_held    # 2 ms; 1 ms; the last 0.5 ms, then idle
3-element Vector{Int64}:
 2
 1
 1

julia> amount.(only(only(as_trace(run)).requirements))    # its Quanta, s
2-element Vector{Float64}:
 0.002
 0.0015

julia> amount.(only(only(frozen_trace(run, 1e-3)).requirements))    # its steps
3-element Vector{Float64}:
 0.002
 0.001
 0.001
```
"""
function dry_run(
    chip::CompiledChip,
    power_models_by_code::AbstractVector,
    workloads::AbstractVector{<:Pair};
    F,
    dt::Real,
    steps::Integer,
    multiclock=nothing,
    at_end=:idle,
    until=:last,
    seed::Union{Nothing,Integer}=nothing,
)
    _check_step(dt)
    frequencies = _chip_frequencies(chip, F)
    _check_until(until)
    (; streams, settings, setups) = _prepare(
        chip, power_models_by_code, workloads, multiclock, at_end, seed, nothing
    )
    codes = [code for stream in streams for code in stream]
    clocks = [
        setup.clock[setup.stream .== s] for (i, setup) in enumerate(setups) for
        s in eachindex(streams[i])
    ]
    _check_clocks(
        codes,
        clocks,
        length(frequencies),
        "give a frequency for each of the chip's clock domains, by code",
    )
    built = _built(workloads, setups)
    goal = until isa Integer ? Int(until) : 0
    bound = Tuple(
        _bind(
            model,
            streams[i],
            setups[i],
            (),
            true,
            Symbol[s.at_end for s in settings[i]],
            goal,
        ) for (i, model) in enumerate(built)
    )
    return _dry_run(bound, frequencies, Float64(dt), Int(steps), until)
end

function dry_run(
    w,
    streams::AbstractVector,
    clocks::AbstractVector{<:AbstractVector{<:Integer}};
    F,
    dt::Real,
    steps::Integer,
    multiclock=nothing,
    at_end=:idle,
    until=:last,
    nominal_frequency::Union{Nothing,AbstractVector{<:Real}}=nothing,
    seed::Union{Nothing,Integer}=nothing,
)
    length(clocks) == length(streams) || throw(
        DimensionMismatch(
            "`clocks` gives $(length(clocks)) Streams their clock domains, and " *
            "$(length(streams)) Streams are run; give each its own",
        ),
    )
    _check_step(dt)
    _check_frequencies(F)
    _check_until(until)
    codes = Int[first(_named(stream)) for stream in streams]
    _refuse_twice(codes)
    _check_clocks(
        codes,
        clocks,
        length(F),
        "give each Stream clock domain codes from 1 to $(length(F)), as on a chip, where " *
        "a block with no clock is on a clock of 0 Hz",
    )
    # The clock domains each Stream runs on, by its code, as a chip's Activities have them.
    by_code = [Int[] for _ in 1:maximum(codes; init=0)]
    for (code, c) in zip(codes, clocks)
        by_code[code] = sort!(unique(Int.(c)))
    end
    alone = _alone(w, streams, by_code, multiclock, at_end, nominal_frequency, seed)
    goal = until isa Integer ? Int(until) : 0
    ends = Symbol[set.at_end for set in alone.settings]
    model = only(_built([w => streams], [alone.setup]))
    bound = _bind(model, alone.streams, alone.setup, (), true, ends, goal)
    return _dry_run((bound,), F, Float64(dt), Int(steps), until)
end

"""
    _check_clocks(codes::Vector{Int}, clocks, n::Int, advice::String) -> Nothing

Throw `ArgumentError` where a *Stream*, whose code is at its place in `codes`, runs on a clock
domain whose code, in `clocks` at the same place, is outside `1:n`, `n` the frequencies `F`
gives: naming the *Stream* and the code, and ending with `advice`.
"""
function _check_clocks(codes::Vector{Int}, clocks, n::Int, advice::String)
    # The manager reads each Entry's frequency as `F[code]`, with no check of the code: on a
    # chip every Leaf has a clock domain, a block with no clock being on one of 0 Hz.
    for (code, cs) in zip(codes, clocks), c in cs
        1 <= c <= n || throw(
            ArgumentError(
                "Stream $(code) runs on the clock domain $(c), and `F` gives $(n); $(advice)",
            ),
        )
    end
    return nothing
end

"""
    _chip_frequencies(chip::CompiledChip, F) -> Vector{Float64}

Return each clock domain's frequency in `chip`, by code, from the `F` given to
[`dry_run`](@ref) on a chip: one number for every domain, or the vector `align` returned for
this chip's clock domains, `NaN` where it holds `nothing`. Throw `ArgumentError` for any
other `F`, and for a frequency not finite and `0` or more.
"""
function _chip_frequencies(chip::CompiledChip, F::Real)
    isfinite(F) && F >= 0 || throw(
        ArgumentError(
            "every clock domain's frequency, `F`, is finite and 0 or more; $(F) Hz was " *
            "given",
        ),
    )
    return fill(Float64(F), length(nominal(chip, ClockDomain)))
end
function _chip_frequencies(chip::CompiledChip, F::Aligned{ClockDomain})
    F.chip === chip || throw(
        ArgumentError(
            "`F` was aligned for another chip; align it with the catalog compiled with " *
            "this one: `align(catalog, ClockDomain, frequencies)`",
        ),
    )
    _check_frequencies(F)
    return Float64[something(f, NaN) for f in F]
end
function _chip_frequencies(::CompiledChip, ::Aligned{T}) where {T}
    return throw(
        ArgumentError(
            "`F` was aligned for the $(nameof(T)) names; it takes the clock domains, " *
            "`align(catalog, ClockDomain, frequencies)`",
        ),
    )
end
function _chip_frequencies(::CompiledChip, F)
    # A vector by code passes in the wrong order where its caller wrote the clock domains as
    # the chip declares them, not sorted, as codes number them.
    return throw(
        ArgumentError(
            "`F` on a chip takes one number, or the frequencies by name as " *
            "`align(catalog, ClockDomain, frequencies)` puts them in the chip's order; a " *
            "vector by code is taken only by the form with no chip",
        ),
    )
end

"""
    _check_frequencies(F) -> Nothing

Throw `ArgumentError` where a frequency in `F` is not finite and `0` or more, naming its
clock domain code; an entry `nothing`, a domain no *Tile* has, is not checked.
"""
function _check_frequencies(F)
    for (c, f) in enumerate(F)
        isnothing(f) && continue
        isfinite(f) && f >= 0 || throw(
            ArgumentError(
                "clock domain $(c)'s frequency is finite and 0 or more; $(f) Hz was given",
            ),
        )
    end
    return nothing
end

"""
    _dry_run(bound::Tuple, F, dt::Float64, steps::Int, until) -> ChipWorkload

Run the workloads `bound`, each built for its *Streams*, in a manager of their own feeding
no power model, for `steps` steps or until they end.
"""
function _dry_run(bound::Tuple, F, dt::Float64, steps::Int, until)
    until = until isa Symbol ? until : Int(until)
    wl_manager = ChipWorkload(bound, (), true, until, nothing, 0, 0, false)
    run = 0
    while run < steps
        # No Channel is fed, so the voltages, read only to deliver to Channels, are none.
        n = next_input!(wl_manager, F, (), steps - run, dt)
        iszero(n) && break
        run += n
    end
    return wl_manager
end

"""
    as_trace(wl_manager::ChipWorkload) -> Tuple

Return the *Quanta* the workloads `wl_manager` recorded were given, as traces, one
[`TraceData`](@ref) per workload, in the order [`build_workload`](@ref) was given them, each with
one sequence per *Stream*: each value with its requirement, as its model gave them in each
sequence's first repetition, barriers included (see [`Quantum`](@ref)). A trace's idle value
is its *Streams*', where they share one, and none otherwise.

Replayed with the settings, frequencies and `dt` they ran at, the trace writes the values
they wrote, at the same steps. Replayed at other frequencies, its
[`Cycles`](@ref) take the time they take there, so the trace stretches and shrinks with the
clock. A *Stream* on several clock domains has one sequence, which each of its *Entries* was
given at its own pace. For the steps the run wrote, fixed in time, see [`frozen_trace`](@ref).

# Errors

Throws `ArgumentError`:

- where `wl_manager` was built with `record=false`, and so holds no history;
- where the *Entries* of a *Stream* were given different *Quanta*, as a model that reads the
  frequency gives, naming the *Stream*.

See [`dry_run`](@ref) for an example.
"""
function as_trace(wl_manager::ChipWorkload)
    _check_recorded(wl_manager)
    return map(_as_trace, wl_manager.bound)
end

"""
    frozen_trace(wl_manager::ChipWorkload, dt::Real) -> Tuple

Return the steps the workloads `wl_manager` recorded wrote, as traces, one [`TraceData`](@ref) per
workload, in the order [`build_workload`](@ref) was given them, each with one sequence per
*Stream*: one phase of [`Seconds`](@ref) per event, the values held for its `steps_held`
steps of `dt`, in s. A trace's idle value is its *Streams*', where they share one, and none
otherwise.

Replayed with the same `dt`, a frozen trace writes the values the workloads wrote, at the
same steps, at any frequency: it is open-loop, with the frequencies they ran at built into
its timing and its
waits and ends into its values, as into the values of steps that mixed an *Activity* type
combined for its frequency (see [`combine_activities`](@ref CalvanaEngine.Power.combine_activities)).
For the *Quanta* the run was given, which a replay times at its own frequencies, see
[`as_trace`](@ref).

Note that `dt` is taken as the step of every call the run was made of: where the step changed
between calls, the phases' durations are wrong.

# Errors

Throws `ArgumentError`:

- where `wl_manager` was built with `record=false`, and so holds no history;
- where `dt` is not finite and above 0;
- where a *Stream* runs on more than one clock domain, naming it: its *Entries* ran each at its
  own pace, and one sequence in seconds cannot replay them all.

See [`dry_run`](@ref) for an example.
"""
function frozen_trace(wl_manager::ChipWorkload, dt::Real)
    _check_recorded(wl_manager)
    _check_step(dt)
    return map(b -> _as_frozen_trace(b, Float64(dt)), wl_manager.bound)
end

"""
    _check_step(dt::Real) -> Nothing

Throw `ArgumentError` where `dt`, a run's step, is not finite and above 0, naming it.
"""
function _check_step(dt::Real)
    isfinite(dt) && dt > 0 || throw(
        ArgumentError(
            "`dt`, the run's step, is $(dt) s; give the step the run was made with, finite " *
            "and above 0",
        ),
    )
    return nothing
end

"""
    _check_recorded(wl_manager::ChipWorkload) -> Nothing

Throw `ArgumentError` where `wl_manager` was built with `record=false`, and so holds no
history to turn into traces.
"""
function _check_recorded(wl_manager::ChipWorkload)
    wl_manager.record || throw(
        ArgumentError("the workloads were built with `record=false`, and hold no history"),
    )
    return nothing
end

"""
    _as_trace(b::_Bound) -> TraceData

Return the *Quanta* `b`'s *Entries* were given as a trace, one sequence per *Stream*, with what
each *Quantum* waited for where `b`'s model has barriers of its own, each barrier naming the
trace's sequences: the *Streams* that read the sequence it named as the workload ran.
"""
function _as_trace(b::_Bound{W,T,R,B}) where {W,T,R,B}
    g = b.given
    # A barrier names the model's sequences, and the trace has one sequence per Stream: each
    # sequence named becomes the Streams that read it, so that a replay waits as the run did.
    readers = [sort!(unique(b.stream[e] for e in entries)) for entries in b.waits.members]
    sequences = map(eachindex(b.streams)) do s
        entries = findall(==(s), b.stream)
        # A slower Entry may have been given fewer Quanta when the run stopped: the Entry given
        # the most stands for the Stream, and every other's Quanta must be its beginning.
        longest = argmax(e -> length(g.values[e]), entries)
        values, requirements, afters = g.values[longest],
        g.requirements[longest],
        g.afters[longest]
        for e in entries
            n = length(g.values[e])
            same =
                view(values, 1:n) == g.values[e] &&
                view(requirements, 1:n) == g.requirements[e] &&
                view(afters, 1:n) == g.afters[e]
            same || throw(
                ArgumentError(
                    "the Entries of the Stream $(b.streams[s]) were given different " *
                    "Quanta, as a model that reads the frequency gives, and a trace holds " *
                    "one sequence per Stream; run the Stream on one clock domain to trace it",
                ),
            )
        end
        return [
            Quantum(values[q], requirements[q], _retarget(afters[q], readers)) for
            q in eachindex(values)
        ]
    end
    # Typed by the Quanta given, not by what the model could give, so that a replay carries no
    # kind or barrier the run never used.
    kinds, barriers = _types_present(sequences)
    return TraceData{T,kinds,barriers}(sequences; idle=_shared_idle(b))
end

"""
    _retarget(after, readers::Vector{Vector{Int}})

Return the barrier `after`, or one of its conditions, with each condition `s => c`, on the
model's sequence `s`, naming instead the *Streams* `readers[s]` that read it: the one
*Stream* `t`, as `t => c`; several, as an [`AllOf`](@ref) of them; none, as an `AllOf` of
none, which holds at once, as a sequence no *Entry* reads does.
"""
_retarget(after::Tuple, readers) = map(x -> _retarget(x, readers), after)
_retarget(c::AllOf, readers) = AllOf(map(x -> _retarget(x, readers), c.conditions))
_retarget(c::AnyOf, readers) = AnyOf(map(x -> _retarget(x, readers), c.conditions))
function _retarget((s, c)::Pair{Int,Int}, readers)
    streams = s <= length(readers) ? readers[s] : Int[]
    length(streams) == 1 && return only(streams) => c
    return AllOf(Tuple(t => c for t in streams))
end

"""
    _as_frozen_trace(b::_Bound, dt::Float64) -> TraceData

Return `b`'s history as a trace in seconds, one sequence per *Stream*, each phase an event held
its steps of `dt`; throw `ArgumentError` where a *Stream* has more than one *Entry*.
"""
function _as_frozen_trace(b::_Bound{W,T}, dt::Float64) where {W,T}
    for s in eachindex(b.streams)
        n = count(==(s), b.stream)
        n == 1 || throw(
            ArgumentError(
                "the Stream $(b.streams[s]) runs on $(n) clock domains, each Entry at " *
                "its own pace, and one sequence in seconds cannot replay them all; use " *
                "`as_trace` for a trace of its Quanta",
            ),
        )
    end
    h = b.history
    phases = [Pair{Float64,T}[] for _ in eachindex(b.streams)]
    for r in eachindex(h.entry)
        value = T((getproperty(h, name)[r] for name in fieldnames(T))...)
        push!(phases[b.stream[h.entry[r]]], h.steps_held[r] * dt => value)
    end
    return TraceData(phases; idle=_shared_idle(b))
end

"""
    _shared_idle(b::_Bound) -> value, or nothing

Return the idle value every *Stream* of `b` shares, or `nothing` where they differ: one idle
value serves a whole trace.
"""
_shared_idle(b::_Bound) = allequal(b.idle) ? first(b.idle) : nothing

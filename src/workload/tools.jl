# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    validate_workload_model(w, nstreams::Integer=1) -> w

Check that `w`, a workload model or what one is built from, joins the workload model
interface [`workload`](@ref) relies on, and return `w`: build it for `nstreams` *Streams*, each
on two clock domains, and call each of its methods once, on inputs made up for the purpose
(2 GHz and 1 GHz, 0.8 V). It checks the interface, not the model: that each method exists,
takes what the manager passes, and returns what the manager reads. Whether the values are
right is for the model's tests.

Checked:

- [`activity_type`](@ref CalvanaEngine.Power.activity_type) names an
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) of concrete, inline fields,
  the same for `w` and for the model built from it, and [`idle_activity`](@ref) gives one of
  that type or `nothing`;
- [`instantiate`](@ref CalvanaEngine.Power.instantiate) returns an
  [`AbstractWorkloadModel`](@ref), whose [`requirement_type`](@ref) is an
  [`AbstractRequirement`](@ref) stored inline, or a small `Union` of them;
- [`next_quantum!`](@ref) returns, for each *Entry*, `nothing` or a value of that type paired
  with a requirement of that type;
- [`rewind!`](@ref) returns the model, [`wait_for`](@ref) gives `Int` pairs, and
  [`default_report`](@ref) gives an [`AbstractWorkloadReport`](@ref) or `nothing`.

# Errors

Throws `ArgumentError` naming what failed. A method that throws on the inputs made up throws
through this function unchanged.
"""
function validate_workload_model(w, nstreams::Integer=1)
    fail(message) = throw(ArgumentError("`$(typeof(w))`: $(message)"))
    hasmethod(activity_type, Tuple{typeof(w)}) ||
        fail("add a method of `CalvanaEngine.Power.activity_type`")
    T = _written_type(w)
    (T <: AbstractActivity && isbitstype(T)) ||
        fail("its values, $(T), are not an AbstractActivity of concrete, inline fields")
    idle = idle_activity(w)
    (isnothing(idle) || idle isa T) ||
        fail("`idle_activity` gave a $(typeof(idle)), not a $(T) or `nothing`")
    n = 2 * nstreams
    setup = (;
        nstreams=Int(nstreams),
        stream=repeat(1:nstreams; inner=2),
        clock=repeat([1, 2], nstreams),
        nominal_frequency=fill(2e9, n),
        seed=UInt64(1),
        multiclock=fill(:duplicate, nstreams),
        idle=Union{Nothing,T}[idle for _ in 1:nstreams],
    )
    built = instantiate(w, setup)
    built isa AbstractWorkloadModel ||
        fail("`instantiate` returned a $(typeof(built)), not an AbstractWorkloadModel")
    _written_type(built) === T ||
        fail("the model built writes $(_written_type(built)), where it was given $(T)")
    hasmethod(requirement_type, Tuple{typeof(built)}) ||
        fail("add a method of `requirement_type`")
    R = requirement_type(built)
    (R isa Type && R <: AbstractRequirement && (isbitstype(R) || Base.isbitsunion(R))) ||
        fail("its requirements, $(R), are not an AbstractRequirement stored inline")
    for (e, F) in enumerate(repeat([2e9, 1e9], nstreams))
        quantum = next_quantum!(built, e, F, [0.8])
        (
            isnothing(quantum) ||
            (quantum isa Pair && quantum.first isa T && quantum.second isa R)
        ) || fail("`next_quantum!` gave $(repr(quantum)), not a $(T) => $(R) or `nothing`")
    end
    rewind!(built, 1) === built || fail("`rewind!` did not return the model")
    all(p -> p isa Pair{<:Integer,<:Integer}, wait_for(built, 1, 1)) || fail(
        "`wait_for` gave $(repr(wait_for(built, 1, 1))), not pairs of Entries and counts",
    )
    report = default_report(built)
    (isnothing(report) || report isa AbstractWorkloadReport) || fail(
        "`default_report` gave a $(typeof(report)), not an AbstractWorkloadReport or `nothing`",
    )
    return w
end

"""
    dry_run(w, streams::AbstractVector, clocks::AbstractVector;
            F, V, dt, steps, multiclock=nothing, at_end=:idle, until=:last,
            nominal_frequency=nothing, seed=nothing, ticks=2^20) -> ChipWorkload
    dry_run(w, chip_power::ChipPower, streams::AbstractVector; F, V, dt, steps, …)

Run `w` alone on the *Streams* `streams`, with no power computed, for `steps` steps of `dt` s
or until the run ends as `until` says, and return it as a [`ChipWorkload`](@ref) holding its
[`history`](@ref). No chip is needed: `clocks` gives each *Stream* the clock domain codes it
runs on, in the order of `streams`, so `[[1, 2], [1]]` puts the first on two clocks and the
second on one. Given a chip's power instead, each *Stream* runs on the clock domains of its
*Activity*'s *Tiles*.

`F` and `V` hold each clock and voltage domain's value by code, held for the whole run;
`streams`, each a name or a name and its settings, `multiclock`, `at_end`, `until`,
`nominal_frequency`, `seed` and `ticks` are as [`workload`](@ref) takes them, the run also
ending after `steps`.

For writing and checking a workload, and for making a trace with [`as_trace`](@ref).

# Examples
A trace run alone for 10 steps of 1 ms, then turned into a trace of its own:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, power, power_models

julia> using CalvanaEngine.Workload: TraceData, as_trace, dry_run, history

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

julia> run = dry_run(trace, chip_power, [:COMPUTE]; F=[2e9], V=[0.8], dt=1e-3, steps=10);

julia> only(history(run)).steps_held    # 2 ms; 1 ms; the last 0.5 ms, then idle
3-element Vector{Int64}:
 2
 1
 1

julia> only(only(as_trace(run, 1e-3)).durations)
3-element Vector{Float64}:
 0.002
 0.001
 0.001
```
"""
function dry_run(
    w,
    streams::AbstractVector,
    clocks::AbstractVector{<:AbstractVector{<:Integer}};
    F,
    V,
    dt::Real,
    steps::Integer,
    multiclock=nothing,
    at_end=:idle,
    until=:last,
    nominal_frequency::Union{Nothing,AbstractVector{<:Real}}=nothing,
    seed::Union{Nothing,Integer}=nothing,
    ticks::Integer=2^20,
)
    length(clocks) == length(streams) || throw(
        DimensionMismatch(
            "`clocks` gives $(length(clocks)) Streams their clock domains, and " *
            "$(length(streams)) Streams are run; give each its own",
        ),
    )
    names = Symbol[first(_named(stream)) for stream in streams]
    codes = [sort!(unique(Int.(c))) for c in clocks]
    alone = _alone(w, names, codes, streams, multiclock, at_end, nominal_frequency, seed)
    return _dry_run(w, alone, F, V, Float64(dt), Int(steps), until, Int(ticks))
end

function dry_run(w, chip_power::ChipPower, streams::AbstractVector; kw...)
    names, clocks = activity_names(chip_power), _clocks(chip_power)
    _feeders([Symbol[first(_named(stream)) for stream in streams]], names; every=false)
    index = Dict(name => a for (a, name) in enumerate(names))
    return dry_run(w, streams, [clocks[index[first(_named(s))]] for s in streams]; kw...)
end

"""
    _dry_run(w, alone::NamedTuple, F, V, dt::Float64, steps::Int, until, ticks::Int)
        -> ChipWorkload

Run `w`, resolved for its *Streams* as `alone` says, in a manager of its own feeding no power
model, for `steps` steps or until the run ends.
"""
function _dry_run(w, alone, F, V, dt::Float64, steps::Int, until, ticks::Int)
    _check_until(until)
    ends = Symbol[set.at_end for set in alone.settings]
    bound = _bind(w, alone.streams, alone.setup, (), true, ends)
    until = until isa Symbol ? until : Int(until)
    wl = ChipWorkload(
        (bound,), (), Vector{Int}[], Vector{Int}[], true, until, ticks, 0, 0, false
    )
    run = 0
    while run < steps
        n = next_input!(wl, F, V, steps - run, dt)
        iszero(n) && break
        run += n
    end
    return wl
end

"""
    as_trace(wl::ChipWorkload, dt::Real) -> Tuple

Return the run `wl` recorded as traces, one [`TraceData`](@ref) per workload, in the order
[`workload`](@ref) was given them: one sequence per *Entry*, in *Entry* order, each phase the
values of one event held its `steps_held` steps of `dt` s. A *Stream* on one clock domain has
one *Entry*, so its sequence is the *Stream*'s.

Replayed with the same `dt`, a trace writes the values the run wrote, at the same steps, at any
frequency: it is open-loop. Its idle value is the *Streams*', where they share one, and none
otherwise.

Throws `ArgumentError` where `wl` was built with `record=false`, and so holds no history.

See [`dry_run`](@ref) for an example.
"""
function as_trace(wl::ChipWorkload, dt::Real)
    wl.record || throw(
        ArgumentError("the workloads were built with `record=false`, and hold no history"),
    )
    return map(b -> _as_trace(b, Float64(dt)), wl.bound)
end

"""
    _as_trace(b::_Bound, dt::Float64) -> TraceData

Return `b`'s history as a trace, one sequence per *Entry*.
"""
function _as_trace(b::_Bound{W,T}, dt::Float64) where {W,T}
    h = b.history
    phases = [Pair{Float64,T}[] for _ in eachindex(b.stream)]
    for r in eachindex(h.entry)
        value = T((getproperty(h, name)[r] for name in fieldnames(T))...)
        push!(phases[h.entry[r]], h.steps_held[r] * dt => value)
    end
    # One idle value serves the trace's every sequence: the Streams', where they agree.
    idle = allequal(b.idle) ? first(b.idle) : nothing
    return TraceData(phases; idle)
end

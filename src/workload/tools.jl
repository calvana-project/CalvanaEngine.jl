# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    validate_workload(w::AbstractWorkload, nstreams::Integer=1) -> w

Check that `w` is a workload [`workload`](@ref) can run: build it for `nstreams` *Streams*,
each on two clock domains, and call its methods at 2 GHz and 1 GHz, 0.8 V and steps of 1 ms.
Return `w`.

Checked:

- **its methods exist**, and [`activity_type`](@ref CalvanaEngine.Power.activity_type) names an
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) of concrete, inline fields;
- **[`next_input!`](@ref) writes the *Entries* at `0` only**, holding each between `0` and the
  steps left, and leaves an *Entry* still holding as it was;
- **its report's [`progress`](@ref) and [`nominal_progress`](@ref)** hold one finite value per
  *Entry*, and [`progress_unit`](@ref) is a `Symbol`;
- **[`rewind!`](@ref) returns the workload**, and an *Entry* rewound writes its first values
  again.

Julia enforces no interface, so this is the check a new workload can be run through before
`workload` meets it on a whole chip.

# Errors

Throws `ArgumentError` naming what failed. A method that throws on the small case throws
through this function unchanged.
"""
function validate_workload(w::AbstractWorkload, nstreams::Integer=1)
    fail(message) = throw(ArgumentError("`$(typeof(w))`: $(message)"))
    hasmethod(activity_type, Tuple{typeof(w)}) ||
        fail("add a method of `CalvanaEngine.Power.activity_type`")
    T = _written_type(w)
    (T <: AbstractActivity && isbitstype(T)) ||
        fail("its values, $(T), are not an AbstractActivity of concrete, inline fields")
    n = 2 * nstreams
    setup = (;
        nstreams=Int(nstreams),
        stream=repeat(1:nstreams; inner=2),
        clock=repeat([1, 2], nstreams),
        rng=Xoshiro(1),
        multiclock=fill(:duplicate, nstreams),
        idle=Union{Nothing,T}[idle_activity(w) for _ in 1:nstreams],
    )
    built = instantiate(w, setup)
    report = default_report(built)
    report isa AbstractWorkloadReport ||
        fail("`default_report` returned a $(typeof(report)), not an AbstractWorkloadReport")
    out, held = Vector{T}(undef, n), zeros(Int, n)
    F, V, dt = [2e9, 1e9], [0.8], 1e-3
    next_input!(built, out, held, report, F, V, 100, dt)
    first_values = out[1]
    all(h -> 0 <= h <= 100, held) ||
        fail("`next_input!` held its Entries $(held) steps, out of 0 to the 100 left")
    for (name, values) in
        (("progress", progress(report)), ("nominal_progress", nominal_progress(report)))
        (length(values) == n && all(isfinite, values)) || fail(
            "`$(name)` gave $(values), not one finite value for each of its $(n) Entries",
        )
    end
    progress_unit(built) isa Symbol || fail("`progress_unit` is not a Symbol")
    # An Entry still holding is left as it was; the others are written, at most one step on.
    still, kept = maximum(held), out[1]
    if still > 0
        held .= 0
        held[1] = still
        next_input!(built, out, held, report, F, V, 1, dt)
        (held[1] == still && out[1] === kept) ||
            fail("`next_input!` wrote an Entry that was still holding")
        all(h -> 0 <= h <= 1, held[2:end]) ||
            fail("`next_input!` held its Entries $(held[2:end]) steps, with 1 step left")
    end
    rewind!(built, 1) === built || fail("`rewind!` did not return the workload")
    held .= max.(held, 1)
    held[1] = 0
    next_input!(built, out, held, report, F, V, 100, dt)
    out[1] == first_values ||
        fail("an Entry rewound wrote $(out[1]), not its first values, $(first_values)")
    return w
end

"""
    dry_run(w::AbstractWorkload, chip_power::ChipPower, streams::AbstractVector{Symbol};
            F, V, dt, steps, multiclock=nothing, idle=(;), at_end=:hold, until=:first,
            seed=nothing) -> ChipWorkload

Run `w` alone on `chip_power`'s *Streams* `streams`, with no power computed, for `steps` steps
of `dt` s or until a *Stream* ends, and return it as a [`ChipWorkload`](@ref) holding its
[`history`](@ref). `F` and `V` hold each clock and voltage domain's value by code, held for the
whole run; `multiclock`, `idle`, `at_end`, `until` and `seed` are as [`workload`](@ref)
takes them, the run also ending after `steps`.

For writing and checking a workload, and for making a trace with [`as_trace`](@ref).

# Examples
A trace run alone for 10 steps of 1 ms, then turned into a trace of its own:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, power, power_models

julia> using CalvanaEngine.Workload: TraceReplay, as_trace, dry_run, history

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

julia> trace = TraceReplay([[0.002 => busy, 0.0015 => quiet]]);

julia> run = dry_run(trace, chip_power, [:COMPUTE]; F=[2e9], V=[0.8], dt=1e-3, steps=10);

julia> only(history(run)).steps_held    # 2 ms; 1 ms; the last 0.5 ms, alone in its step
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
    w::AbstractWorkload,
    chip_power::ChipPower,
    streams::AbstractVector{Symbol};
    F,
    V,
    dt::Real,
    steps::Integer,
    multiclock=nothing,
    idle::NamedTuple=(;),
    at_end=:hold,
    until=:first,
    seed::Union{Nothing,Integer}=nothing,
)
    names, given = _streams_setup(w, chip_power, streams, multiclock, idle, at_end)
    _check_until(until)
    setup = _setup(
        w, given, names, _clocks(chip_power), multiclock, idle, only(_generators(seed, 1))
    )
    # A manager of this one workload, feeding no power model.
    bound = _bind(
        w, given, setup, (), true, Symbol[_at_end(at_end, name) for name in given]
    )
    until = until isa Symbol ? until : Int(until)
    wl = ChipWorkload((bound,), (), Vector{Int}[], Vector{Int}[], true, until, 0, 0)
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

Return the run `wl` recorded as traces, one [`TraceReplay`](@ref) per workload, in the order
[`workload`](@ref) was given them: one sequence per *Entry*, in *Entry* order, each phase the
values of one event held its `steps_held` steps of `dt` s. A *Stream* on one clock domain has
one *Entry*, so its sequence is the *Stream*'s.

Replayed with the same `dt`, a trace writes the values the run wrote, at the same steps, at any
frequency: it is open-loop.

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
    _as_trace(b::_Bound, dt::Float64) -> TraceReplay

Return `b`'s history as a trace, one sequence per *Entry*.
"""
function _as_trace(b::_Bound{W,T}, dt::Float64) where {W,T}
    h = b.history
    phases = [Pair{Float64,T}[] for _ in eachindex(b.stream)]
    for r in eachindex(h.entry)
        value = T((getproperty(h, name)[r] for name in fieldnames(T))...)
        push!(phases[h.entry[r]], h.steps_held[r] * dt => value)
    end
    return TraceReplay(phases)
end

"""
    _streams_setup(w::AbstractWorkload, chip_power::ChipPower, streams, multiclock, idle,
                   at_end=:hold) -> Tuple{Vector{Symbol},Vector{Symbol}}

Check `streams` and the flags for `w` alone, as [`workload`](@ref) checks them, except that
not every *Activity* need be run; return the *Activities*' names and `streams` as names.
"""
function _streams_setup(w, chip_power, streams, multiclock, idle, at_end=:hold)
    names = activity_names(chip_power)
    _feeders([w => streams], names; every=false)
    given = collect(Symbol, streams)
    _check_flags(
        multiclock, idle, at_end, names, _clocks(chip_power), [w => streams], [given]
    )
    return names, given
end

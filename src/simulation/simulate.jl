# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    simulate!(T, sim::ChipSimulator, F, V, steps) -> SimulationRecord
    simulate!(record::AbstractSimulationRecord, T, sim::ChipSimulator, F, V, steps)
        -> record

Run one *Simulation*: advance the temperatures `T` and `sim`'s workload by `steps` *Steps*
of `sim`'s `dt`, at the frequencies `F` and the voltages `V`, held through the call, and
record what was computed: in a new [`SimulationRecord`](@ref), or in `record`, filled in
place.

- **`T`** holds every *Tile*'s temperature, in K, by number, the states then the *Boundary
  Tiles*; the states are advanced in place, the *Boundary Tiles* held.
- **`F`** holds each clock domain's frequency, in Hz, and **`V`** each voltage domain's
  voltage, in V, by code, as [`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!)
  takes them: the names sorted, whatever order the chip document declares them in. A
  [`ChipRun`](@ref CalvanaEngine.ChipRun) takes them by name and checks them.
- **`steps`** is the most *Steps* the call runs. It runs fewer where the workload ends
  first, as the workload's `until` says, and records the *Steps* it ran.

**Each call goes on from where the last left the workload**, its first *Step* the workload's
next; the record says where, to be read beside the workload's history.

The first form allocates a record with room for all `steps`, even where the call ends sooner;
the second allocates nothing, but for the rows of the workload's history where it records
one.

!!! warning "Nothing is checked"
    `T` must hold one temperature per *Tile*; `F` and `V`, vectors, one value per domain,
    by code, each finite and not negative; `steps` must not be negative; and `record` must
    have been built for `sim` with room for `steps`, by
    [`SimulationRecord`](@ref)`(sim, capacity)`.
    Otherwise a call may throw part way, a `BoundsError` for one, leaving `T` and the
    workload advanced to where it stopped, or run on with wrong values.

# Examples
```jldoctest simulate
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: TraceData

julia> using CalvanaEngine.Compile: ntiles

julia> using CalvanaEngine.Simulation:
           ThetaCoupling, build_simulator, discretize, simulate!, temperatures, times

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
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> models = align_power_models(catalog, power_model_library());

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet);

julia> streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]]);

julia> chip_power = build_power(chip, models);

julia> discrete = discretize(build_thermal(chip), chip_power, 1e-4);

julia> sim = build_simulator(discrete, chip_power, build_workload(chip, models, streams))
ChipSimulator: 4 states, dt = 0.0001 s, ZeroOrderHold(mask=true, rtol=1.0e-7, atol=1.0e-9), ExplicitCoupling()

julia> T = fill(318.15, ntiles(chip));

julia> record = simulate!(T, sim, [2e9], [0.8], 50)   # the trace lasts 3.5 ms: 35 Steps
SimulationRecord: 35 Steps, 2 Events, dt = 0.0001 s

julia> size(temperatures(record)), times(record)[end]
((4, 35), 0.0035)

julia> round.(T; digits=3)   # the four states advanced, the air held
5-element Vector{Float64}:
 318.185
 318.185
 318.185
 318.185
 318.15

julia> midpoint = build_simulator(
           discrete,
           build_power(chip, models),
           build_workload(chip, models, streams);
           coupling=ThetaCoupling(0.5),
       );

julia> T_midpoint = fill(318.15, ntiles(chip));

julia> simulate!(T_midpoint, midpoint, [2e9], [0.8], 50);

julia> maximum(abs, T_midpoint - T) < 1e-6   # so little power: the coupling barely matters
true
```
"""
function simulate! end

function simulate!(
    record::AbstractSimulationRecord,
    T,
    sim::ChipSimulator,
    F::AbstractVector{<:Real},
    V::AbstractVector{<:Real},
    steps::Integer,
)
    (; discrete, chip_power, workload, coupling, u, u_boundary, w, y) = sim
    n = length(u)
    x = view(T, 1:n)
    _begin_record!(record, T, sim, F, V, steps)
    static_voltage!(chip_power, V)
    _boundary_input!(u_boundary, discrete, view(T, (n + 1):length(T)))
    k = 0
    while k < steps
        m = next_input!(workload, F, V, steps - k, discrete.dt)
        # The workload has ended, as its `until` says: the call stops here.
        m == 0 && break
        p = dynamic_power!(chip_power, V, F, activity_values(workload))
        _record_event!(record, k, m, p)
        _event_input!(u, discrete, p, u_boundary)
        for _ in 1:m
            k += 1
            # The step writes its states where the record keeps them, then into `T`.
            x_next = _step_slot(record, k)
            s = _couple!(x_next, coupling, discrete, chip_power, T, u, w, y)
            copyto!(x, x_next)
            _record_step!(record, k, s)
        end
    end
    _end_record!(record, k)
    return record
end

function simulate!(
    T,
    sim::ChipSimulator,
    F::AbstractVector{<:Real},
    V::AbstractVector{<:Real},
    steps::Integer,
)
    return simulate!(SimulationRecord(sim, steps), T, sim, F, V, steps)
end

# The error of `t / dt` for a duration written as a decimal: measured at most 1 ulp over
# 36,000 durations of 1 to 10⁹ Steps at six lengths of a Step; 4 ulps take every whole one,
# and leave a duration half a Step past a whole number rounded up at every size. A tie
# relative to the count would be a whole Step wide at 10⁹ Steps.
"""
    _STEP_TIE_ULPS

How many ulps of `t / dt` from a whole number [`time_to_steps`](@ref) takes as that number.
"""
const _STEP_TIE_ULPS = 4

"""
    time_to_steps(t::Real, dt::Real) -> Int

Return the *Steps* of `dt` that a duration `t` takes, both in s, rounded up: a duration
that is not a whole number of *Steps* runs to the end of the *Step* it ends in. A duration a
whole number of *Steps* long, as written in decimals, gives that number, though `t / dt` may
land an ulp above it (`4.001 / 0.001` is `4001.0000000000005`). The engine converts every
duration it is given to *Steps* this way, in floating point.

# Errors

Throws `DomainError` where `t` is not finite or below 0, where `dt` is not finite or not
above 0, or where the *Steps* are more than an `Int` counts.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: time_to_steps

julia> time_to_steps(4.001, 0.001)
4001

julia> time_to_steps(0.00025, 1e-4)   # 2.5 Steps: the third runs to its end
3
```
"""
function time_to_steps(t::Real, dt::Real)
    isfinite(t) && t >= 0 ||
        throw(DomainError(t, "a duration must be finite and not negative, in s"))
    isfinite(dt) && dt > 0 ||
        throw(DomainError(dt, "`dt` must be finite and above 0, in s"))
    q = float(t) / float(dt)
    r = round(q)
    steps = abs(q - r) <= _STEP_TIE_ULPS * eps(q) ? r : ceil(q)
    steps < typemax(Int) ||
        throw(DomainError(t, "a duration of more Steps of $(dt) s than an `Int` counts"))
    return Int(steps)
end

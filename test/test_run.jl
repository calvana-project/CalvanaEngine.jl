# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Catalog: align, align_power_models
using CalvanaEngine.Compile: compile_chip, ntiles
using CalvanaEngine.Power: CMOSActivity, NoDynamic, NoStatic, PowerModel
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Workload: TraceData, history, reset!
using CalvanaEngine: ChipRun, build_run, load_run, records
using CalvanaEngine: _check_used
using CalvanaEngine.Simulation:
    BackwardEuler,
    CrankNicolson,
    ExplicitCoupling,
    ForwardEuler,
    SimulationRecord,
    ThetaCoupling,
    ZeroOrderHold,
    build_simulator,
    discretize,
    dynamic_power_per_event,
    dynamic_power_per_step,
    dynamic_power_rows,
    event_numbers,
    event_per_step,
    simulate!,
    static_power_per_step,
    static_power_rows,
    steps_per_event,
    temperature_rows,
    temperatures,
    tile_temperatures,
    time_to_steps,
    times
using Tables: Tables
using Test

# Two cores, each on a clock and a voltage domain of its own, declared out of sorted order
# so that a code is not a domain's place in the declaration: BIG is clock code 1, LITTLE 2,
# SPARE 3 and on no Tile. LITTLE has no nominal frequency; both voltages have one.
const _RUN_CHIP = """
    vocabulary:
      voltage_domains: [VLITTLE, VBIG]
      clock_domains: [LITTLE, BIG, SPARE]
      power_models: [default]
      activities: [COMPUTE]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
    voltage_domains:
      VBIG: {nominal: 0.9, matching: /BIG}
      VLITTLE: {nominal: 0.7, matching: /LITTLE}
    clock_domains: {BIG: {nominal: 2.0e9, matching: /BIG}, LITTLE: /LITTLE}
    power_models: {default: "**"}
    tree:
      - {block: BIG, activity: COMPUTE}
      - {block: LITTLE, activity: COMPUTE}
    """

const _RUN_FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 20, 10]}
      - layer: DIE
        extent: [0, 0, 20, 10]
        contains:
          - {path: /BIG, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
          - {path: /LITTLE, footprint: [10, 0, 20, 10], subdivision: grid_2x2}
    """

"""
A setup of the two-core chip, as `load_setup` returns it, its cores replaying a trace of a
busy 0.3 ms and a quiet 0.2 ms over and over.
"""
function _run_setup(; until=:limit, at_end=:restart)
    (; chip, catalog) = compile_chip(
        parse_config(_RUN_CHIP), parse_floorplan(_RUN_FLOORPLAN)
    )
    models = align_power_models(catalog, power_model_library())
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    trace = TraceData([[3e-4 => busy, 2e-4 => quiet]]; idle=quiet)
    streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]])
    wl_manager = build_workload(chip, models, streams; until, at_end, multiclock=:duplicate)
    return (; chip, catalog, models, chip_power=build_power(chip, models), wl_manager)
end

"""A run of the two-core chip at 1e-4 s, LITTLE at 1 GHz, every Tile at 318.15 K."""
function _run(; F=(LITTLE=1e9,), kwargs...)
    setup = _run_setup(; kwargs...)
    run = build_run(setup, 1e-4; initial_temperature=318.15, F, method=CrankNicolson())
    return (; setup, run)
end

@testset "a run" begin
    @testset "time_to_steps rounds up, a whole duration to its own Steps" begin
        @test time_to_steps(0.05, 1e-4) == 500
        @test time_to_steps(0.0, 1e-4) == 0
        @test time_to_steps(0.00025, 1e-4) == 3
        # the division lands an ulp above 4001, which a bare `ceil` would make 4002
        @test 4.001 / 0.001 > 4001
        @test time_to_steps(4.001, 0.001) == 4001
        # every duration a whole number of Steps, written in decimals, at every size
        for dt in (1e-3, 1e-4, 1e-6), k in (1, 10^3, 10^6, 10^9), j in 0:99
            n = k + j
            t = parse(Float64, string(round(n * dt; sigdigits=12)))
            @test time_to_steps(t, dt) == n
        end
        # within 4 ulps of a whole number is that number; 5 ulps above it is one Step more
        @test time_to_steps(5000.0 + 4 * eps(5000.0), 1.0) == 5000
        @test time_to_steps(5000.0 + 5 * eps(5000.0), 1.0) == 5001
        # a Rational is taken in floating point
        @test time_to_steps(1 // 2, 1 // 10000) == 5000
        # what no count of Steps answers is refused
        @test_throws DomainError time_to_steps(-1.0, 1.0)
        @test_throws DomainError time_to_steps(Inf, 1.0)
        @test_throws DomainError time_to_steps(NaN, 1.0)
        @test_throws DomainError time_to_steps(1.0, 0.0)
        @test_throws DomainError time_to_steps(1.0, -1e-4)
        @test_throws DomainError time_to_steps(1.0, NaN)
        @test_throws DomainError time_to_steps(1e30, 1e-4)
        # half a Step past a whole number rounds up, however many Steps
        @test time_to_steps((10^9 + 0.5) * 1e-6, 1e-6) == 10^9 + 1
    end

    @testset "build_run starts every Tile, F and V as given, the rest nominal" begin
        (; setup, run) = _run()
        @test run isa ChipRun
        @test run.T == fill(318.15, ntiles(setup.chip))
        @test run.T !== run.initial_temperature
        # by code, the names sorted: BIG 1, LITTLE 2; SPARE, on no Tile, has no value
        @test run.F[1:2] == [2e9, 1e9]
        @test isnan(run.F[3])
        @test run.V == [0.9, 0.7]
        @test isempty(records(run))
        @test run.simulator.workload === setup.wl_manager
        @test run.simulator.chip_power === setup.chip_power
        # one number sets every domain of its kind; a vector sets each Tile
        T0 = collect(range(300.0, 330.0; length=ntiles(setup.chip)))
        all_at = build_run(_run_setup(), 1e-4; initial_temperature=T0, F=1.5e9, V=0.8)
        @test all_at.F == fill(1.5e9, 3)
        @test all_at.V == [0.8, 0.8]
        @test all_at.T == T0
        # the start is the run's own: the caller's vector changed later changes nothing
        T0 .= 0
        reset!(all_at)
        @test all_at.T == range(300.0, 330.0; length=ntiles(setup.chip))
        # a Dict as a NamedTuple; V 0 is a domain switched off
        by_dict = build_run(
            _run_setup(),
            1e-4;
            initial_temperature=318.15,
            F=Dict(:LITTLE => 1e9),
            V=Dict(:VBIG => 0.0),
        )
        @test by_dict.F[1:2] == [2e9, 1e9]
        @test by_dict.V == [0.0, 0.7]
    end

    @testset "F and V as align returns them for the chip and the kind, not by code" begin
        setup = _run_setup()
        start(; kwargs...) = build_run(setup, 1e-4; initial_temperature=318.15, kwargs...)
        F = align(setup.catalog, ClockDomain, (LITTLE=1e9, BIG=1.5e9))
        run = start(; F)
        @test run.F[1:2] == [1.5e9, 1e9]
        @test isnan(run.F[3])
        @test simulate!(
            run, 0.0002; F=align(setup.catalog, ClockDomain, (LITTLE=5e8, BIG=1e9))
        ).F[1:2] == [1e9, 5e8]
        # a plain vector by code is the base layer's form
        @test_throws "a plain vector by code" start(; F=[1.5e9, 1e9, 1e9])
        @test_throws "a plain vector by code" simulate!(run, 0.0002; V=[0.9, 0.7])
        # of the wrong kind, or of another chip
        V = align(setup.catalog, VoltageDomain, (VBIG=0.9, VLITTLE=0.7))
        @test_throws "aligned for the VoltageDomain names" start(; F=V)
        other = _run_setup()
        @test_throws "aligned for another chip" start(;
            F=align(other.catalog, ClockDomain, (LITTLE=1e9, BIG=1e9))
        )
        @test_throws DomainError start(;
            F=align(setup.catalog, ClockDomain, (LITTLE=-1.0, BIG=1e9))
        )
    end

    @testset "build_run's exact form, from a simulator and its catalog" begin
        setup = _run_setup()
        discrete = discretize(build_thermal(setup.chip), setup.chip_power, 1e-4)
        sim = build_simulator(discrete, setup.chip_power, setup.wl_manager)
        run = build_run(sim, setup.catalog; initial_temperature=320.0, F=(LITTLE=1e9,))
        @test run.simulator === sim
        @test run.T == fill(320.0, ntiles(setup.chip))
        theta = build_run(
            _run_setup(),
            1e-4;
            initial_temperature=318.15,
            F=1e9,
            coupling=ThetaCoupling(0.5),
        )
        @test theta.simulator.coupling == ThetaCoupling(0.5)
        other = _run_setup()
        @test_throws "another chip" build_run(
            sim, other.catalog; initial_temperature=320.0, F=(LITTLE=1e9,)
        )
    end

    @testset "build_run refuses what it cannot run" begin
        setup = _run_setup()
        start(; kwargs...) = build_run(setup, 1e-4; initial_temperature=318.15, kwargs...)
        # LITTLE has a Tile and no nominal frequency
        @test_throws "no `F` for the clock domain `:LITTLE`" start()
        @test_throws "the clock domains `:BIG`, `:LITTLE`" _check_used(
            Dict{Symbol,Float64}(), setup.catalog, ClockDomain, "F"
        )
        @test_throws ArgumentError start(; F=(BIG=1e9,))
        @test_throws "`:BIGG`, which is not a clock domain" start(F=(LITTLE=1e9, BIGG=1e9))
        @test_throws ArgumentError start(; F=(LITTLE=1e9,), V=(VDD=0.8,))
        @test_throws DomainError start(; F=(LITTLE=-1.0,))
        @test_throws DomainError start(; F=(LITTLE=Inf,))
        @test_throws DomainError start(; F=NaN)
        @test_throws DomainError start(; F=(LITTLE=1e9,), V=-0.1)
        @test_throws DomainError start(; F=(LITTLE="fast",))
        # SPARE has no Tile: its value may be left out, and given
        @test start(; F=(LITTLE=1e9, SPARE=3e9)).F == [2e9, 1e9, 3e9]
        n = ntiles(setup.chip)
        temperature(t) = build_run(setup, 1e-4; initial_temperature=t, F=1e9)
        @test_throws DimensionMismatch temperature(fill(318.15, n + 1))
        @test_throws DimensionMismatch temperature(fill(318.15, n - 1))
        @test_throws DimensionMismatch temperature(Float64[])
        @test_throws DomainError temperature(Inf)
        @test_throws DomainError temperature([fill(318.15, n - 1); Inf])
        @test_throws DomainError temperature(0.0)
        @test_throws DomainError temperature(-5.0)
        @test_throws DomainError temperature([fill(318.15, n - 1); NaN])
        @test_throws DomainError build_run(setup, -1e-4; initial_temperature=318.15, F=1e9)
    end

    @testset "a call runs the duration's Steps, rounded up, or the Steps asked" begin
        (; run) = _run()
        @test simulate!(run, 0.001).steps == 10
        @test simulate!(run, 0.00025).steps == 3
        @test simulate!(run; steps=4).steps == 4
        @test simulate!(run, 0).steps == 0
        # a duration goes through time_to_steps: `4.001 / 0.001` lands an ulp above 4001
        at_ms = build_run(_run_setup(), 1e-3; initial_temperature=318.15, F=1e9)
        @test simulate!(at_ms, 4.001).steps == 4001
        @test length(records(run)) == 4
        @test_throws DomainError simulate!(run, -0.001)
        @test_throws DomainError simulate!(run, Inf)
        @test_throws DomainError simulate!(run, 1e30)
        @test_throws DomainError simulate!(run; steps=-1)
        @test_throws MethodError simulate!(run, 0.001; steps=10)
        @test_throws "the call is given no length and the run has no `duration`" simulate!(
            run
        )
        @test length(records(run)) == 4
    end

    @testset "a call runs as the base layer, by code, at the values in force" begin
        (; setup, run) = _run()
        record = simulate!(run, 0.001; F=(BIG=1.5e9,), V=(VLITTLE=0.6,))
        by_hand = _run_setup()
        discrete = discretize(
            build_thermal(by_hand.chip), by_hand.chip_power, 1e-4; method=CrankNicolson()
        )
        sim = build_simulator(discrete, by_hand.chip_power, by_hand.wl_manager)
        T = fill(318.15, ntiles(by_hand.chip))
        F, V = [1.5e9, 1e9, NaN], [0.9, 0.6]
        expected = simulate!(T, sim, F, V, 10)
        @test temperatures(record) == temperatures(expected)
        @test run.T == T
        @test record.F[1:2] == F[1:2]
        @test record.V == V
    end

    @testset "F and V stay in force, a call changing only the domains it names" begin
        (; run) = _run()
        simulate!(run, 0.001; F=(BIG=1.5e9,))
        @test run.F[1:2] == [1.5e9, 1e9]
        second = simulate!(run, 0.001; F=(LITTLE=0.5e9,))
        @test run.F[1:2] == [1.5e9, 0.5e9]
        @test second.F[1:2] == [1.5e9, 0.5e9]
        third = simulate!(run, 0.001)
        @test third.F[1:2] == [1.5e9, 0.5e9]
        @test third.V == [0.9, 0.7]
    end

    @testset "a call ends early where the workload ends, the next running none" begin
        (; run) = _run(; until=:first, at_end=:idle)
        # the trace lasts 5 Steps of 1e-4 s
        @test simulate!(run, 0.1).steps == 5
        @test simulate!(run, 0.1).steps == 0
        @test size(temperatures(run)) == (8, 5)
        @test length(temperature_rows(run)) == 40
    end

    @testset "a refused call leaves the run as it was" begin
        (; run) = _run()
        simulate!(run, 0.001)
        T, F, V = copy(run.T), copy(run.F), copy(run.V)
        now = run.simulator.workload.now
        @test_throws ArgumentError simulate!(run, 0.001; F=(BIG=1e9,), V=(VDD=0.8,))
        @test_throws DomainError simulate!(run, 0.001; F=(BIG=1e9,), V=(VBIG=-1.0,))
        @test isequal(run.F, F)
        @test (run.V, run.T, run.simulator.workload.now) == (V, T, now)
        @test length(records(run)) == 1
    end

    @testset "the base call takes F and V as vectors, never a number" begin
        (; run) = _run()
        T = copy(run.T)
        @test_throws MethodError simulate!(T, run.simulator, 2e9, run.V, 1)
        @test_throws MethodError simulate!(T, run.simulator, run.F, 0.8, 1)
        record = SimulationRecord(run.simulator, 1)
        @test_throws MethodError simulate!(record, T, run.simulator, 2e9, run.V, 1)
        @test_throws MethodError simulate!(record, T, run.simulator, run.F, 0.8, 1)
    end

    @testset "the readers read every call joined, as one call of all its Steps" begin
        (; run) = _run()
        calls = [simulate!(run, 0.0007), simulate!(run; steps=0), simulate!(run, 0.0006)]
        whole = _run().run
        once = simulate!(whole, 0.0013)
        @test temperatures(run) == [temperatures(calls[1]) temperatures(calls[3])]
        @test temperatures(run) ≈ temperatures(once) rtol = 1e-14
        @test static_power_per_step(run) ==
            [static_power_per_step(calls[1]) static_power_per_step(calls[3])]
        @test dynamic_power_per_event(run) ==
            [dynamic_power_per_event(calls[1]) dynamic_power_per_event(calls[3])]
        @test tile_temperatures(run) ==
            [tile_temperatures(calls[1]) tile_temperatures(calls[3])]
        @test steps_per_event(run) == [steps_per_event(calls[1]); steps_per_event(calls[3])]
        @test sum(steps_per_event(run)) == 13
        @test event_numbers(run) == 1:(calls[1].events + calls[3].events)
        @test times(run) ≈ [times(calls[1]); times(calls[3])]
        @test times(run) ≈ times(once)
        # each call starts an Event of its own: the Event the first call's end cuts counts
        # twice
        @test steps_per_event(run) != steps_per_event(once)
        @test sum(steps_per_event(run)) == sum(steps_per_event(once))
        per_step = event_per_step(run)
        @test per_step[1:7] == event_per_step(calls[1])
        @test per_step[8:end] == calls[1].events .+ event_per_step(calls[3])
        @test dynamic_power_per_step(run) == dynamic_power_per_event(run)[:, per_step]
        @test temperatures(run)[:, end] == run.T[1:size(temperatures(run), 1)]
        # each Event's number is the workload's history's
        @test issubset(event_numbers(run), only(history(run.simulator.workload)).event)
        @test_throws BoundsError temperatures(run)[1, 14]
        @test_throws BoundsError tile_temperatures(run)[
            ntiles(run.simulator.discrete.chip) + 1, 1
        ]
    end

    @testset "a run's rows follow on from call to call, a table with Tables.jl" begin
        (; run) = _run()
        simulate!(run, 0.0003)
        simulate!(run, 0.0002)
        rows = collect(temperature_rows(run))
        @test length(rows) == length(temperature_rows(run)) == 8 * 5
        @test eltype(temperature_rows(run)) == eltype(rows)
        @test [r.step for r in rows[1:8:end]] == 1:5
        @test [r.temperature for r in rows] == vec(temperatures(run))
        @test [r.power for r in static_power_rows(run)] == vec(static_power_per_step(run))
        D = size(dynamic_power_per_event(run), 1)
        dynamic = collect(dynamic_power_rows(run))
        @test [r.event for r in dynamic[1:D:end]] == collect(event_numbers(run))
        starts = cumsum([0; steps_per_event(run)])[1:(end - 1)]
        @test [r.start for r in dynamic[1:D:end]] == starts
        @test Tables.istable(temperature_rows(run))
        @test Tables.schema(temperature_rows(run)) ==
            Tables.Schema(eltype(temperature_rows(run)))
        @test length(Tables.rowtable(static_power_rows(run))) ==
            length(static_power_rows(run))
    end

    @testset "a run with no call reads as empty, of its heights" begin
        (; run) = _run()
        @test size(temperatures(run)) == (8, 0)
        @test size(tile_temperatures(run)) == (9, 0)
        @test size(static_power_per_step(run), 2) == 0
        @test size(dynamic_power_per_step(run), 2) == 0
        @test isempty(times(run)) &&
            isempty(event_numbers(run)) &&
            isempty(steps_per_event(run))
        @test isempty(collect(temperature_rows(run)))
    end

    @testset "reset! puts the run back at its start" begin
        (; run) = _run()
        first_run = simulate!(run, 0.0008; F=(BIG=1e9,))
        kept = records(run)
        reset!(run)
        @test run.T == run.initial_temperature
        @test run.F[1:2] == [2e9, 1e9]
        @test isempty(records(run))
        @test length(kept) == 1 && kept[1] === first_run
        @test run.simulator.workload.now == 0
        # the same call from the start computes the same
        again = simulate!(run, 0.0008; F=(BIG=1e9,))
        @test temperatures(again) == temperatures(first_run)
        @test again.first_step == 0
        # V changed by a call goes back too, and the record of that call keeps it
        changed = simulate!(run, 0.0005; V=(VBIG=0.5,))
        @test run.V == [0.5, 0.7]
        reset!(run)
        @test run.V == run.initial_V == [0.9, 0.7]
        @test changed.V == [0.5, 0.7]
        # records gives the run's own vector, which a call extends
        kept = records(run)
        simulate!(run, 0.0003)
        @test records(run) === kept && length(kept) == 1
    end

    @testset "reset! replaces the start where given, for later resets too" begin
        (; run) = _run()
        simulate!(run, 0.0005)
        reset!(run; initial_temperature=330.0, F=(BIG=1.5e9,), V=0.8)
        @test run.T == fill(330.0, length(run.T))
        @test run.F[1:2] == [1.5e9, 1e9]
        @test run.V == [0.8, 0.8]
        simulate!(run, 0.0005; F=(BIG=1e9,))
        reset!(run)
        @test run.T == fill(330.0, length(run.T))
        @test run.F[1:2] == [1.5e9, 1e9]
        # a refused reset changes nothing
        simulate!(run, 0.0005)
        T = copy(run.T)
        @test_throws DomainError reset!(run; initial_temperature=300.0, F=(BIG=-1.0,))
        @test run.T == T && run.initial_temperature == fill(330.0, length(T))
        @test length(records(run)) == 1
    end

    @testset "build_run resets the workload; two runs of one setup share it" begin
        setup = _run_setup()
        first = build_run(setup, 1e-4; initial_temperature=318.15, F=1e9)
        simulate!(first, 0.0007)
        second = build_run(setup, 1e-4; initial_temperature=318.15, F=1e9)
        @test setup.wl_manager.now == 0
        simulate!(first, 0.0003)
        # the second run goes on from where the first left the workload, as documented
        @test simulate!(second, 0.0002).first_step == 3
    end

    @testset "align takes a NamedTuple as it takes a Dict" begin
        (; catalog) = _run_setup()
        @test align(catalog, ClockDomain, (BIG=2.0, LITTLE=1.0)) ==
            align(catalog, ClockDomain, Dict(:BIG => 2.0, :LITTLE => 1.0))
        @test align(catalog, VoltageDomain, (VLITTLE=0.7, VBIG=0.9)) == [0.9, 0.7]
        @test_throws ArgumentError align(catalog, ClockDomain, (BIG=2.0,))
        library = power_model_library()
        @test align_power_models(catalog, (default=library[:default],)) ==
            align_power_models(catalog, library)
    end

    @testset "a run's duration: what a call given no length runs, kept by reset!" begin
        timed(duration) = build_run(
            _run_setup(), 1e-4; initial_temperature=318.15, F=(LITTLE=1e9,), duration
        )
        run = timed(0.00024)
        @test run.duration === 0.00024
        @test simulate!(run).steps == 3     # 2.4 Steps of 0.1 ms
        reset!(run)
        @test run.duration === 0.00024 && simulate!(run).steps == 3
        @test simulate!(run; steps=2).steps == 2 && simulate!(run, 0.0001).steps == 1
        none = _run().run
        @test none.duration === nothing
        @test_throws "the call is given no length and the run has no `duration`" simulate!(
            none
        )
        @test isempty(records(none))
        for bad in (-1.0, Inf, NaN)
            @test_throws DomainError timed(bad)
        end
    end

    @testset "load_run: the scenario's run: block, a keyword replacing a setting whole" begin
        study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study")
        files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"])
        run = load_run(files...)
        @test run.duration === 0.12 && run.simulator.discrete.dt === 1e-4
        @test all(==(318.15), run.T)
        @test run.F == [1.5e9, 1.0e9] && run.V == [0.8, 0.75]   # nominal: the file gives none
        @test run.simulator.discrete.method isa ZeroOrderHold   # auto, at five states
        @test run.simulator.coupling === ExplicitCoupling()
        @test simulate!(run).steps == 1200
        other = load_run(
            files...;
            dt=1e-3,
            duration=nothing,
            initial_temperature=[fill(320.0, 5); 300.0],
            F=(CLK_CORE=2e9,),
            discretization=CrankNicolson(),
            coupling=ThetaCoupling(0.5),
        )
        @test other.simulator.discrete.dt === 1e-3 && other.duration === 0.12   # nothing: the file's
        @test other.T == [fill(320.0, 5); 300.0]
        @test other.F == [2e9, 1.0e9]
        @test other.simulator.discrete.method === CrankNicolson()
        @test other.simulator.coupling == ThetaCoupling(0.5)
        # Each call loads its own: the second run did not rewind or advance the first's.
        @test run.simulator.workload !== other.simulator.workload
        @test run.simulator.chip_power !== other.simulator.chip_power
    end

    @testset "load_run reads the discretization and the coupling a file names" begin
        study = mktempdir()
        source = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study")
        cp(source, joinpath(study, "s"))
        scenario = joinpath(study, "s", "scenarios", "burst.yaml")
        text = read(scenario, String)
        with(block) = begin
            write(scenario, replace(text, r"run:.*?\n(  .*\n)+" => "run:\n" * block))
            load_run(
                joinpath.(
                    study, "s", ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]
                )...,
            )
        end
        start = "  dt: 1.0e-4\n  initial_temperature: 318.15\n"
        run = with(
            start *
            "  discretization: {type: zero_order_hold, mask: true, rtol: 1.0e-6}\n" *
            "  coupling: {type: theta, theta: 0.5, passes: 2}\n" *
            "  V: {VDD_CORE: 0.9}\n",
        )
        @test run.simulator.discrete.method === ZeroOrderHold(; mask=true, rtol=1e-6)
        @test run.simulator.coupling == ThetaCoupling(0.5; passes=2)
        @test run.V == [0.9, 0.75] && run.duration === nothing
        for (word, method) in (
            "auto" => ZeroOrderHold,   # what auto chooses at five states
            "forward_euler" => ForwardEuler,
            "backward_euler" => BackwardEuler,
            "crank_nicolson" => CrankNicolson,
        )
            @test with(start * "  discretization: $(word)\n").simulator.discrete.method isa
                method
        end
        @test with(start * "  coupling: explicit\n").simulator.coupling ===
            ExplicitCoupling()
        @test_throws "is `runge_kutta`, which the engine does not ship; it ships `auto`" with(
            start * "  discretization: runge_kutta\n"
        )
        @test_throws "gives `zero_order_hold` `masked`, which it does not take; it takes `mask`" with(
            start * "  discretization: {type: zero_order_hold, masked: true}\n"
        )
        @test_throws "gives `explicit` `theta`, which it does not take; it takes none" with(
            start * "  coupling: {type: explicit, theta: 0.5}\n"
        )
        @test_throws "is `theta` with no `theta:`" with(start * "  coupling: theta\n")
        for (setting, message) in (
            "discretization: {type: zero_order_hold, mask: yes}" => "`zero_order_hold` `mask: yes`; `mask` takes true or false",
            "discretization: {type: zero_order_hold, rtol: true}" => "`rtol: true`; `rtol` takes a number",
            "discretization: {type: auto, dense_states: 2.5}" => "`dense_states: 2.5`; `dense_states` takes a whole number",
            "coupling: {type: theta, theta: half}" => "`theta: half`; `theta` takes a number",
            "coupling: {type: theta, theta: 0.5, passes: 1.5}" => "`passes: 1.5`; `passes` takes a whole number",
        )
            @test_throws message with(start * "  " * setting * "\n")
        end
        # A value of the right kind out of range is the type's own refusal, as in code.
        @test_throws DomainError with(
            start * "  discretization: {type: zero_order_hold, rtol: -1.0}\n"
        )
        @test_throws "no `dt` for the run: give `dt=`, or write `dt:`" begin
            write(scenario, replace(text, r"run:.*?\n(  .*\n)+" => ""))
            load_run(
                joinpath.(
                    study, "s", ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]
                )...,
            )
        end
        @test_throws "no `initial_temperature` for the run" load_run(
            joinpath.(
                study, "s", ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]
            )...;
            dt=1e-4,
        )
    end

    @testset "load_run: a keyword fills a setting the file leaves out, and wins over one it gives" begin
        study = mktempdir()
        source = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study")
        cp(source, joinpath(study, "s"))
        scenario = joinpath(study, "s", "scenarios", "burst.yaml")
        files = joinpath.(
            study, "s", ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]
        )
        text = read(scenario, String)
        written(block) =
            write(scenario, replace(text, r"run:.*?\n(  .*\n)+" => "run:\n" * block))
        written("  duration: 0.01\n")   # no dt, no initial_temperature
        filled = load_run(files...; dt=1e-4, initial_temperature=300.0)
        @test filled.simulator.discrete.dt === 1e-4 && all(==(300.0), filled.T)
        @test filled.duration === 0.01
        @test_throws "no `initial_temperature` for the run: give `initial_temperature=`, or write" load_run(
            files...; dt=1e-4
        )
        written(
            "  dt: 1.0e-4\n  initial_temperature: 318.15\n  duration: 0.01\n" *
            "  F: {CLK_CORE: 2.0e9}\n  V: {VDD_CORE: 0.9}\n" *
            "  discretization: crank_nicolson\n" *
            "  coupling: {type: theta, theta: 0.5, tol: 1.0e-6}\n",
        )
        file = load_run(files...)
        @test file.F == [2e9, 1e9] && file.V == [0.9, 0.75] && file.duration === 0.01
        @test file.simulator.discrete.method === CrankNicolson()
        @test file.simulator.coupling == ThetaCoupling(0.5; tol=1e-6)   # passes: its default
        code = load_run(
            files...;
            F=(CLK_MEM=5e8,),
            V=(VDD_MEM=0.7,),
            duration=0.02,
            discretization=BackwardEuler(),
            coupling=ExplicitCoupling(),
        )
        # Each keyword replaces the file's setting whole: the file's other domain is nominal.
        @test code.F == [1.5e9, 5e8] && code.V == [0.8, 0.7] && code.duration === 0.02
        @test code.simulator.discrete.method === BackwardEuler()
        @test code.simulator.coupling === ExplicitCoupling()
        written(
            "  dt: 1.0e-4\n  initial_temperature: 318.15\n  discretization: {type: auto, dense_states: 0}\n",
        )
        @test !(load_run(files...).simulator.discrete.method isa ZeroOrderHold)   # sparse past 0
        written("  dt: 1.0e-4\n  initial_temperature: 318.15\n  discretization: auto\n")
        @test load_run(files...).simulator.discrete.method === ZeroOrderHold(; mask=true)
        # load_setup's own keywords reach it
        @test simulate!(load_run(files...; duration=1.0, until=:first)).steps <
            simulate!(load_run(files...; duration=1.0)).steps
        quiet = Dict(:gpu_7nm => PowerModel(NoDynamic(), NoStatic()))
        silent = load_run(files...; library=quiet)
        simulate!(silent; steps=10)
        @test all(iszero, dynamic_power_per_event(silent))
        @test_throws TypeError load_run(files...; discretization=:zero_order_hold)
        @test_throws TypeError load_run(files...; coupling="explicit")
    end

    @testset "a refused build_run leaves the setup's workload where it was" begin
        setup = _run_setup()
        run = build_run(setup, 1e-4; initial_temperature=318.15, F=(LITTLE=1e9,))
        simulate!(run; steps=3)
        @test setup.wl_manager.now == 3
        @test_throws DomainError build_run(
            setup, 1e-4; initial_temperature=318.15, F=(LITTLE=1e9,), duration=-1.0
        )
        @test setup.wl_manager.now == 3
    end

    @testset "show" begin
        (; run) = _run()
        @test sprint(show, run) == "ChipRun: 0 Simulations, 0 Steps, dt = 0.0001 s"
        simulate!(run, 0.0003)
        @test sprint(show, run) == "ChipRun: 1 Simulation, 3 Steps, dt = 0.0001 s"
        simulate!(run; steps=1)
        @test sprint(show, run) == "ChipRun: 2 Simulations, 4 Steps, dt = 0.0001 s"
        (; run) = _run()
        simulate!(run; steps=1)
        @test sprint(show, run) == "ChipRun: 1 Simulation, 1 Step, dt = 0.0001 s"
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Compile: nstates, ntiles
using CalvanaEngine.Power: CMOSActivity, dynamic_power!, static_voltage!
using CalvanaEngine.Workload: TraceData, activity_values, history, next_input!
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
    steps_per_event,
    simulate!,
    static_power_per_step,
    static_power_rows,
    event_per_step,
    temperature_rows,
    temperatures,
    tile_temperatures,
    times
using CalvanaEngine.Simulation: _couple!
using Tables: Tables
using Test

include("simulation_setup.jl")

const _BUSY = CMOSActivity(1e-9, 0.0, 0.0)
const _QUIET = CMOSActivity(1e-10, 0.0, 0.1)

"""
A simulator of the stacked chip of `k × k` cores, its cores running a trace of busy and quiet
phases of `busy` and `quiet` seconds, discretized at `dt` by `method`.
"""
function _simulator(
    k=2;
    busy=3e-4,
    quiet=2e-4,
    dt=1e-4,
    method=CrankNicolson(),
    coupling=ExplicitCoupling(),
    record=true,
    until=:limit,
    at_end=:restart,
)
    fixture = _stacked(k)
    (; chip, catalog, models, thermal, chip_power) = fixture
    trace = TraceData([[busy => _BUSY, quiet => _QUIET]]; idle=_QUIET)
    streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]])
    wl = build_workload(chip, models, streams; record, until, at_end)
    discrete = discretize(thermal, chip_power, dt; method)
    return (;
        fixture..., wl, discrete, sim=build_simulator(discrete, chip_power, wl; coupling)
    )
end

"""Every Tile at 318.15 K, the states warmer by a pattern, so that heat flows at once."""
_start(chip) = [t <= nstates(chip) ? 318.15 + 5 * (t % 3) : 318.15 for t in 1:ntiles(chip)]

const _F, _V = [2e9], [0.9]

@testset "simulate!" begin
    @testset "a call steps as the step functions say, Event by Event" begin
        # The same call written by hand from the step functions, on a simulator of its own.
        for coupling in (ExplicitCoupling(), ThetaCoupling(0.5))
            (; chip, sim) = _simulator(; coupling)
            mine = _simulator(; coupling)
            T = _start(chip)
            T_hand = copy(T)
            record = simulate!(T, sim, _F, _V, 20)
            (; discrete, chip_power, wl) = mine
            n = nstates(chip)
            static_voltage!(chip_power, _V)
            u, w, y, x_next = zeros(n), zeros(n), zeros(n), zeros(n)
            columns, statics, dynamics, held, k = Vector{Float64}[], [], [], Int[], 0
            while k < 20
                m = next_input!(wl, _F, _V, 20 - k, discrete.dt)
                p = dynamic_power!(chip_power, _V, _F, activity_values(wl))
                push!(dynamics, copy(p))
                push!(held, m)
                _held_input!(u, discrete, p, T_hand[(n + 1):end])
                for _ in 1:m
                    s = _couple!(x_next, coupling, discrete, chip_power, T_hand, u, w, y)
                    T_hand[1:n] .= x_next
                    push!(columns, copy(x_next))
                    push!(statics, copy(s))
                    k += 1
                end
            end
            @test temperatures(record) == reduce(hcat, columns)
            @test T == T_hand
            @test static_power_per_step(record) == reduce(hcat, statics)
            @test dynamic_power_per_event(record) == reduce(hcat, dynamics)
            @test steps_per_event(record) == held
        end
    end

    @testset "the record holds the call's inputs and the workload's counts" begin
        (; chip, sim, discrete) = _simulator()
        T = _start(chip)
        T0 = copy(T)
        record = simulate!(T, sim, _F, _V, 12)
        @test record.start == T0
        @test record.steps == 12
        @test (record.F, record.V, record.dt) == (_F, _V, discrete.dt)
        @test (record.first_step, record.first_event) == (0, 0)
        @test record.method == discrete.method && record.coupling == ExplicitCoupling()
        @test record.fingerprint == discrete.fingerprint
        @test sum(steps_per_event(record)) == 12
        @test temperatures(record)[:, end] == T[1:nstates(chip)]
        # the Boundary Tiles are held
        @test T[(nstates(chip) + 1):end] == T0[(nstates(chip) + 1):end]
    end

    @testset "a second call goes on where the first left the workload" begin
        (; chip, sim, wl) = _simulator()
        T = _start(chip)
        one = simulate!(T, sim, _F, _V, 7)
        two = simulate!(T, sim, _F, _V, 9)
        @test (two.first_step, two.first_event) == (7, one.events)
        @test times(two) ≈ (8:16) .* 1e-4
        @test event_numbers(two) == one.events .+ (1:(two.events))
        # the same steps in one call, F and V unchanged, give the same temperatures
        whole = _simulator()
        T_whole = _start(chip)
        all16 = simulate!(T_whole, whole.sim, _F, _V, 16)
        @test temperatures(all16) ≈ [temperatures(one) temperatures(two)] rtol = 1e-14
        # each Event's number is the history's
        h = only(history(wl))
        @test issubset(event_numbers(two), h.event)
    end

    @testset "the call stops where the workload's run ends, with no warning" begin
        (; chip, sim) = _simulator(; until=:first, at_end=:idle)
        T = _start(chip)
        record = @test_logs simulate!(T, sim, _F, _V, 100)
        # the trace lasts 5 steps of 1e-4 s: the run ends with them
        @test record.steps == 5
        @test size(temperatures(record), 2) == 5
        @test simulate!(T, sim, _F, _V, 10).steps == 0
    end

    @testset "a record is read through views of the part filled" begin
        (; chip, chip_power, sim) = _simulator()
        T = _start(chip)
        record = SimulationRecord(sim, 50)
        simulate!(record, T, sim, _F, _V, 13)
        n, N = nstates(chip), ntiles(chip)
        @test size(temperatures(record)) == (n, 13)
        @test size(static_power_per_step(record)) == (size(chip_power.static_map, 2), 13)
        @test size(dynamic_power_per_event(record), 2) ==
            record.events ==
            length(steps_per_event(record))
        @test length(times(record)) == 13 && times(record)[end] ≈ 13e-4
        # the dynamic power per step repeats each Event's column over its steps
        events = event_per_step(record)
        @test events ==
            reduce(vcat, [fill(i, m) for (i, m) in enumerate(steps_per_event(record))])
        @test collect(dynamic_power_per_step(record)) ==
            dynamic_power_per_event(record)[:, events]
        # every Tile: the states, then the Boundary Tiles held from the start
        all_tiles = tile_temperatures(record)
        @test size(all_tiles) == (N, 13)
        @test all_tiles[1:n, :] == temperatures(record)
        @test all(all_tiles[(n + 1):end, j] == record.start[(n + 1):end] for j in 1:13)
        @test_throws BoundsError all_tiles[n + 1, 14]
        @test_throws BoundsError all_tiles[n + 1, 0]
        # filled again, the record holds the second call alone
        simulate!(record, T, sim, _F, _V, 4)
        @test size(temperatures(record), 2) == 4 && record.first_step == 13
        @test sum(steps_per_event(record)) == 4
        @test size(dynamic_power_per_event(record), 2) ==
            record.events ==
            length(steps_per_event(record))
    end

    @testset "the second form allocates nothing, whatever the method and the coupling" begin
        # The trace changes every few Steps, so the calls cross Events as well as Steps.
        methods = (
            ZeroOrderHold(; mask=false),
            ZeroOrderHold(; mask=true),
            ForwardEuler(),
            BackwardEuler(),
            CrankNicolson(),
        )
        couplings = (
            ExplicitCoupling(), ThetaCoupling(0.5), ThetaCoupling(0.5; passes=3, tol=1e-9)
        )
        for method in methods, coupling in couplings
            (; chip, sim) = _simulator(;
                record=false, busy=5e-5, quiet=5e-5, dt=1e-5, method, coupling
            )
            T = _start(chip)
            record = SimulationRecord(sim, 30)
            simulate!(record, T, sim, _F, _V, 30)
            @test (@allocated simulate!(record, T, sim, _F, _V, 30)) == 0
            @test record.events >= 6
        end
    end

    @testset "a record's matrices read as rows, a table with Tables.jl" begin
        (; chip, sim) = _simulator()
        T = _start(chip)
        simulate!(T, sim, _F, _V, 3)                 # so that the rows' Steps start past 0
        record = simulate!(T, sim, _F, _V, 6)
        n = nstates(chip)
        rows = temperature_rows(record)
        @test Tables.istable(rows) && Tables.rowaccess(rows)
        @test Tables.schema(rows).names == (:step, :time, :tile, :temperature)
        table = Tables.columntable(rows)
        @test length(table.step) == length(rows) == n * 6
        @test table.temperature == vec(temperatures(record))
        @test table.tile == repeat(1:n, 6) && table.step == repeat(4:9; inner=n)
        @test table.time == repeat(times(record); inner=n)
        statics = Tables.columntable(static_power_rows(record))
        @test statics.power == vec(static_power_per_step(record))
        S = size(static_power_per_step(record), 1)
        @test statics.step == repeat(4:9; inner=S)
        @test statics.time == repeat(times(record); inner=S)
        dynamics = Tables.columntable(dynamic_power_rows(record))
        D = size(dynamic_power_per_event(record), 1)
        @test dynamics.power == vec(dynamic_power_per_event(record))
        @test dynamics.steps == repeat(steps_per_event(record); inner=D)
        starts = 3 .+ cumsum([0; steps_per_event(record)])[1:(record.events)]
        @test dynamics.start == repeat(starts; inner=D)
        # each Event's number and start are the workload's history's, for the rows it wrote
        h = only(history(sim.workload))
        for r in eachindex(dynamics.event)
            i = findfirst(==(dynamics.event[r]), h.event)
            @test h.start[i] == dynamics.start[r]
        end
        # rows read the record as it is: filled again, they give the new call
        rows = dynamic_power_rows(record)
        simulate!(record, T, sim, _F, _V, 2)
        @test first(rows).start == record.first_step == 9
        @test length(collect(rows)) == D * record.events
    end

    @testset "a record of negative room is refused" begin
        (; sim) = _simulator()
        @test_throws "`capacity` must not be negative" SimulationRecord(sim, -1)
        @test SimulationRecord(sim, 0).steps == 0
    end

    @testset "a simulator of pieces built for different chips is refused" begin
        (; discrete, chip_power, wl) = _simulator()
        other = _simulator()
        @test_throws "built for different chips" build_simulator(
            discrete, chip_power, other.wl
        )
        @test_throws "built for different chips" build_simulator(
            other.discrete, chip_power, other.wl
        )
        # the power and the workload of one chip, the discretization of another
        @test_throws "built for different chips" build_simulator(
            other.discrete, chip_power, wl
        )
    end

    @testset "show" begin
        (; chip, sim) = _simulator()
        @test startswith(sprint(show, sim), "ChipSimulator: 20 states, dt = 0.0001 s")
        record = simulate!(_start(chip), sim, _F, _V, 3)
        @test sprint(show, record) ==
            "SimulationRecord: 3 Steps, $(record.events) Event" *
              (record.events == 1 ? "" : "s") *
              ", dt = 0.0001 s"
    end
end

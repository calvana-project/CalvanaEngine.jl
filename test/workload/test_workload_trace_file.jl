# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power` and `_streams` of `workload_setup.jl`.
include("workload_setup.jl")

using CalvanaEngine.Power: AbstractActivity, CMOSActivity
using CalvanaEngine.Workload:
    AbstractRequirement,
    Cycles,
    Quantum,
    Roofline,
    Seconds,
    TraceData,
    dry_run,
    frozen_trace,
    history,
    load_scenario,
    save_trace
using CalvanaEngine.Format: load_workload_document
using Test

"""An Activity value with a field that is not a number, which no trace file can hold."""
struct _Tagged <: AbstractActivity
    tag::Symbol
end

"""A kind of requirement of the test's own, which no trace file can hold."""
struct _Stalled <: AbstractRequirement
    n::Float64
end
CalvanaEngine.Workload.amount(r::_Stalled) = r.n
CalvanaEngine.Workload.service_rate(::_Stalled, F) = F

@testset "a trace saved as files, and replayed from them" begin
    fixture = _workload_power()
    (; chip, catalog, models) = fixture
    busy, quiet = CMOSActivity(1e-9, 0, 0), CMOSActivity(1e-10, 0, 0.1)
    given = (;
        F=align(catalog, ClockDomain, (CA=2e9, CB=1e9)),
        dt=1e-3,
        steps=15,
        multiclock=:duplicate,
    )
    run(workloads) = only(history(dry_run(chip, models, workloads; given...)))
    function replay(path)
        folder = dirname(path)
        scenario = joinpath(folder, "replay.yaml")
        write(
            scenario,
            """
            workloads:
              - workload: $(basename(path))
                activities:
                  COMPUTE: {sequence: s1, idle: QUIET}
                  MEMORY: {sequence: s2, idle: QUIET}
            values: v.yaml
            """,
        )
        write(joinpath(folder, "v.yaml"), "values: {QUIET: {ceq: 1.0e-10, pact: 0.1}}\n")
        s = load_scenario(scenario, catalog, models)
        return _streams(fixture, s.workloads)
    end
    pairs_of(trace) =
        _streams(fixture, [trace => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]])

    @testset "seconds, cycles and a roofline read back to the same run" begin
        trace = TraceData([
            Any[0.002 => busy, busy => Cycles(4e6), busy => Roofline(4e6, 2.0, 2e9)],
            [0.003 => quiet],
        ])
        path = save_trace(joinpath(mktempdir(), "recorded.yaml"), trace)
        @test isfile(joinpath(dirname(path), "recorded", "s1.csv"))
        @test isequal(run(replay(path)), run(pairs_of(trace)))
    end

    @testset "a trace of labels is written with its values" begin
        trace = TraceData(
            [[0.002 => :BUSY], [0.003 => :QUIET]], Dict(:BUSY => busy, :QUIET => quiet)
        )
        path = save_trace(joinpath(mktempdir(), "labels.yaml"), trace)
        @test readline(joinpath(dirname(path), "labels", "s1.csv")) ==
            "seconds,ceq,coff,pact"
        @test isequal(run(replay(path)), run(pairs_of(trace)))
    end

    @testset "a run frozen into a trace is saved and replayed from the files" begin
        # MEMORY runs on one clock domain, which a frozen trace needs.
        trace = TraceData([Any[0.0025 => busy, quiet => Cycles(3e6)]])
        memory = _streams(fixture, [trace => [:MEMORY => (idle=quiet,)]])
        first_run = dry_run(chip, models, memory; given..., until=:limit)
        path = save_trace(
            joinpath(mktempdir(), "frozen.yaml"), only(frozen_trace(first_run, 1e-3))
        )
        folder = dirname(path)
        write(
            joinpath(folder, "s.yaml"),
            "values: v.yaml\nworkloads:\n  - {workload: frozen.yaml, " *
            "activities: {MEMORY: {idle: QUIET}}}\n",
        )
        write(joinpath(folder, "v.yaml"), "values: {QUIET: {ceq: 1.0e-10, pact: 0.1}}\n")
        s = load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        replayed = only(
            history(dry_run(chip, models, _streams(fixture, s.workloads); given...))
        )
        original = only(history(first_run))
        @test replayed.ceq == original.ceq && replayed.steps_held == original.steps_held
    end

    @testset "a trace of one Sequence is saved as one file, with no Sequence to name" begin
        # It was saved with its Sequence named `s1`, so its replay had to name `sequence: s1`.
        path = save_trace(joinpath(mktempdir(), "one.yaml"), TraceData([[0.002 => busy]]))
        @test readlines(path) == ["type: trace", "data: one/s1.csv"]
        @test only(load_workload_document(path).data).sequence === nothing
    end

    @testset "a trace of several Sequences is saved by name, and a scenario naming none is refused" begin
        folder = mktempdir()
        path = save_trace(
            joinpath(folder, "two.yaml"), TraceData([[0.002 => busy], [0.003 => quiet]])
        )
        @test readlines(path) ==
            ["type: trace", "data:", "  s1: two/s1.csv", "  s2: two/s2.csv"]
        write(
            joinpath(folder, "s.yaml"),
            "values: v.yaml\nworkloads:\n  - {workload: two.yaml, " *
            "activities: {COMPUTE: {idle: QUIET}}}\n",
        )
        write(joinpath(folder, "v.yaml"), "values: {QUIET: {ceq: 1.0e-10, pact: 0.1}}\n")
        @test_throws "names no `sequence:`, and its workload has several" load_scenario(
            joinpath(folder, "s.yaml"), catalog, models
        )
    end

    @testset "a roofline reads back to rounding; a ceiling of Inf as cycles; no work as no time" begin
        # 3e6 operations at 3 a cycle under 7e8 a second: its knee, 7e8 / 3, divided again
        # from the cycles and seconds written, may differ in the last bit.
        folder = mktempdir()
        trace = TraceData([
            Any[
                busy => Roofline(3e6, 3.0, 7e8),
                busy => Roofline(4e6, 2.0, Inf),
                busy => Roofline(0.0, 2.0, 1e9),
            ],
            Pair{Float64,CMOSActivity}[],
        ])
        path = save_trace(joinpath(folder, "r.yaml"), trace)
        read_back = load_workload_document(path)
        @test read_back.data[2].content.rows == Vector{Any}[]
        rows = read_back.data[1].content.rows
        @test rows[1][1] ≈ 3e6 / 7e8 && rows[1][2] == 1e6
        @test rows[2][1] === nothing && rows[2][2] == 2e6
        @test rows[3][1:2] == [0.0, 0.0]
        replayed = replay(path)
        h(workloads) = run(workloads)
        a, b = h(replayed), h(pairs_of(trace))
        @test a.steps_held == b.steps_held && a.ceq ≈ b.ceq
    end

    @testset "a path with no extension is refused; a field that is not a number too" begin
        @test_throws "has no extension, such as `.yaml`" save_trace(
            joinpath(mktempdir(), "recorded"), TraceData([[0.001 => busy]])
        )
        @test_throws "a _Tagged's field `tag` is a Symbol, and a trace's file holds numbers" save_trace(
            joinpath(mktempdir(), "t.yaml"), TraceData([[0.001 => _Tagged(:a)]])
        )
    end

    @testset "a barrier, and a requirement no file holds, are refused" begin
        waits = TraceData([
            [Quantum(busy, Seconds(0.001))], [Quantum(busy, Seconds(0.001), (1 => 1,))]
        ])
        @test_throws "Quantum 1 of the sequence `s2` waits for others" save_trace(
            joinpath(mktempdir(), "w.yaml"), waits
        )
        stalled = TraceData([[busy => _Stalled(4.0)]])
        @test_throws "asks for a _Stalled, which a trace's file cannot hold" save_trace(
            joinpath(mktempdir(), "x.yaml"), stalled
        )
    end
end

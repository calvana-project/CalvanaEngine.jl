# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power` and `_Switch` of `test_workload.jl`, which runs first.

using CalvanaEngine.Power: CMOSActivity, dynamic_power!, instantiate
using CalvanaEngine.Workload:
    AbstractWorkloadModel,
    Reroute,
    StochasticWorkload,
    shaped_gaussian,
    TraceReplay,
    TraceReplayReport,
    activity_values,
    as_trace,
    default_report,
    dry_run,
    history,
    next_input!,
    progress_unit,
    reset!,
    rewind!,
    validate_workload_model,
    workload
using Random: Xoshiro
using Test

"""A workload that writes every *Entry* at each call, whether or not it is still holding."""
struct _Careless <: AbstractWorkloadModel end

CalvanaEngine.Power.activity_type(::_Careless) = CMOSActivity
CalvanaEngine.Workload.default_report(::_Careless) = TraceReplayReport([0.0, 0.0])
CalvanaEngine.Workload.progress_unit(::_Careless) = :seconds
CalvanaEngine.Workload.rewind!(w::_Careless, e::Int) = w
function CalvanaEngine.Workload.next_input!(
    ::_Careless, out, held, report, F, V, steps_left, dt
)
    out .= Ref(CMOSActivity(1e-9, 0.0, 0.0))
    held .= min(3, steps_left)
    return nothing
end

"""A workload that names no *Activity* type."""
struct _Nameless <: AbstractWorkloadModel end

"""`trace` built for `entries` *Entries* of its first *Stream*, with an empty report and holds."""
function _replay(trace; entries=1)
    w = instantiate(
        trace,
        (;
            nstreams=length(trace.durations),
            stream=ones(Int, entries),
            clock=collect(1:entries),
            rng=nothing,
        ),
    )
    first_value = first(first(trace.values))
    return w, fill(first_value, entries), zeros(Int, entries), default_report(w)
end

"""Each event of `w`'s first *Entry*, `(steps held, value)`, until its *Stream* ends."""
function _events(w, out, held, report; steps_left=10^6, dt=1e-3)
    events = Tuple{Int,eltype(out)}[]
    while true
        held[1] = 0
        next_input!(w, out, held, report, [2e9], [0.8], steps_left, dt)
        iszero(held[1]) && return events
        push!(events, (held[1], out[1]))
    end
end

@testset "workload models" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    cmos(v, f, a) = v^2 * (f * a.ceq + a.coff) + a.pact

    @testset "TraceReplay: phases in order, then the end" begin
        trace = TraceReplay([[0.003 => busy, 0.002 => quiet]])
        @test _events(_replay(trace)...) == [(3, busy), (2, quiet)]
        @test progress_unit(first(_replay(trace))) == :seconds
    end

    @testset "TraceReplay: ten phases of 2.5 ms at steps of 1 ms take 25 steps" begin
        trace = TraceReplay([[0.0025 => (isodd(k) ? busy : quiet) for k in 1:10]])
        @test sum(first, _events(_replay(trace)...)) == 25
    end

    @testset "TraceReplay: phases shorter than a step are mixed, keeping their energy" begin
        trace = TraceReplay([[0.0003 => busy, 0.0002 => quiet, 0.0005 => busy]])
        ((n, mixed),) = _events(_replay(trace)...)
        @test n == 1
        @test mixed.ceq ≈ 0.8e-9 + 0.2e-10 rtol = 1e-12
        energy = (0.0008 * cmos(0.8, 2e9, busy) + 0.0002 * cmos(0.8, 2e9, quiet))
        @test 1e-3 * cmos(0.8, 2e9, mixed) ≈ energy rtol = 1e-12
    end

    @testset "TraceReplay: an event cut by steps_left is continued" begin
        trace = TraceReplay([[0.010 => busy, 0.001 => quiet]])
        events = _events(_replay(trace)...; steps_left=3)
        @test first.(events) == [3, 3, 3, 1, 1]
        @test last.(events) == [busy, busy, busy, busy, quiet]
    end

    @testset "TraceReplay: Inf holds for ever, 0 is skipped, and a Stream may end within a step" begin
        forever = TraceReplay([[0.0 => quiet, Inf => busy]])
        w, out, held, report = _replay(forever)
        next_input!(w, out, held, report, [2e9], [0.8], 7, 1e-3)
        @test held == [7] && out == [busy]
        # The last phase ends half way through the third step, which holds it alone.
        trailing = TraceReplay([[0.0025 => busy, 0.0 => quiet]])
        @test _events(_replay(trailing)...) == [(2, busy), (1, busy)]
    end

    @testset "TraceReplay: every Entry of a Stream replays it in the same time" begin
        trace = TraceReplay([[0.002 => busy, 0.0015 => quiet]])
        w, out, held, report = _replay(trace; entries=2)
        next_input!(w, out, held, report, [2e9, 1e9], [0.8], 100, 1e-3)
        @test held == [2, 2] && out == [busy, busy]
        @test report isa TraceReplayReport && report.seconds == [0.002, 0.002]
    end

    @testset "TraceReplay: an Entry rewound replays from the start" begin
        w, out, held, report = _replay(TraceReplay([[0.002 => busy, 0.001 => quiet]]))
        before = _events(w, out, held, report)
        @test rewind!(w, 1) === w
        @test _events(w, out, held, report) == before
    end

    @testset "TraceReplay: no allocation, whole steps and mixed ones alike" begin
        trace = TraceReplay([repeat([0.0015 => busy, 0.0004 => quiet], 1000)])
        w, out, held, report = _replay(trace)
        F, V = [2e9], [0.8]
        step!() = (held[1]=0; next_input!(w, out, held, report, F, V, 100, 1e-3))
        step!()
        @test (@allocated step!()) == 0     # a mixed step
        @test (@allocated step!()) == 0     # a whole one
    end

    @testset "TraceReplay: through the stage, every Stream run to its end" begin
        chip_power, catalog = _workload_power()
        trace = TraceReplay([[0.004 => busy, 0.0025 => quiet], [0.003 => quiet]])
        wl = workload(chip_power, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate)
        steps = 0
        while (n = next_input!(wl, [2e9, 1e9], [0.8, 0.9], 100, 1e-3)) > 0
            steps += n
        end
        @test steps == 3                    # MEMORY's 3 ms end the run
        h = only(history(wl))
        @test sum(h.steps_held[h.stream .== :MEMORY]) == 3
    end

    @testset "TraceReplay: an empty Stream, a negative or NaN duration, are refused" begin
        @test_throws "Stream 2 of the trace has no phase" TraceReplay([
            [0.001 => busy], Pair{Float64,CMOSActivity}[]
        ])
        @test_throws "phase 2 of Stream 1 of the trace lasts -0.001 s" TraceReplay([[
            0.001 => busy, -0.001 => quiet
        ]])
        @test_throws "lasts NaN s" TraceReplay([[NaN => busy]])
    end

    @testset "TraceReplay: given another number of Streams than its own, it is refused" begin
        chip_power, _ = _workload_power()
        trace = TraceReplay([[0.004 => busy]])
        @test_throws "the trace has 1 Stream and is given 2 to run" workload(
            chip_power, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
    end
end

@testset "Reroute" begin
    busy = CMOSActivity(1e-9, 0.2, 0.1)
    cmos(v, f, a) = v^2 * (f * a.ceq + a.coff) + a.pact
    switched, catalog = _workload_power(_Switch())
    V, F = [0.8, 0.9], [2e9, 1e9]
    trace = TraceReplay([[0.004 => busy], [0.003 => busy]])
    folded = Reroute(trace, _SwitchActivity) do a, v, f
        _SwitchActivity(a.ceq + a.coff / f + a.pact / (v^2 * f))
    end

    @testset "a folded trace gives the CMOS power at each Channel's own V and F" begin
        wl = workload(switched, [folded => [:COMPUTE, :MEMORY]]; multiclock=:duplicate)
        next_input!(wl, F, V, 100, 1e-3)
        cmos_values, switch_values = activity_values(wl)
        @test cmos_values == [busy, busy, busy]          # the CMOS Channels, unconverted
        p = dynamic_power!(switched, V, F, activity_values(wl))
        # MEMORY's Channel on CORE_2: voltage domain VB, clock domain CA.
        @test last(p) ≈ cmos(V[2], F[1], busy) rtol = 1e-12
    end

    @testset "rerouting again feeds a third type, and keeps the first two" begin
        third = Reroute(folded, CMOSActivity) do a, v, f
            CMOSActivity(2a.ceq, a.coff, a.pact)
        end
        wl = workload(switched, [third => [:COMPUTE, :MEMORY]]; multiclock=:duplicate)
        next_input!(wl, F, V, 100, 1e-3)
        cmos_values, switch_values = activity_values(wl)
        @test cmos_values == fill(CMOSActivity(2e-9, 0.2, 0.1), 3)
        @test only(switch_values).ceq ≈ 1e-9 + 0.2 / F[1] + 0.1 / (V[2]^2 * F[1])
    end

    @testset "a rerouted workload is built, reset and reported as its inner one" begin
        wl = workload(switched, [folded => [:COMPUTE, :MEMORY]]; multiclock=:duplicate)
        b = only(wl.bound)
        @test b.workload isa Reroute && b.report isa TraceReplayReport
        @test progress_unit(b.workload) == :seconds
        @test rewind!(b.workload, 1) === b.workload
    end
end

@testset "writing and checking a workload" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    chip_power, catalog = _workload_power()
    F, V = [2e9, 1e9], [0.8, 0.9]

    @testset "validate_workload_model passes a workload the stage can run" begin
        trace = TraceReplay([[0.0015 => busy, 0.0004 => quiet]])
        @test validate_workload_model(trace) === trace
        two = TraceReplay([[0.002 => busy], [0.001 => quiet]])
        @test validate_workload_model(two, 2) === two
    end

    @testset "validate_workload_model refuses what the stage could not run" begin
        @test_throws "`_Careless`: `next_input!` wrote an Entry that was still holding" validate_workload_model(
            _Careless()
        )
        @test_throws "`_Nameless`: add a method of `CalvanaEngine.Power.activity_type`" validate_workload_model(
            _Nameless()
        )
    end

    @testset "dry_run runs a workload alone, and stops at its steps" begin
        trace = TraceReplay([repeat([0.0015 => busy, 0.0004 => quiet], 10)])
        wl = dry_run(trace, chip_power, [:MEMORY]; F, V, dt=1e-3, steps=10)
        h = only(history(wl))
        @test sum(h.steps_held) == 10 && wl.now == 10
        @test all(==(:MEMORY), h.stream)
    end

    @testset "a run as a trace, replayed, writes the same values at the same steps" begin
        trace = TraceReplay([repeat([0.0015 => busy, 0.0004 => quiet], 10)])
        first_run = dry_run(trace, chip_power, [:MEMORY]; F, V, dt=1e-3, steps=15)
        (replay,) = as_trace(first_run, 1e-3)
        second_run = dry_run(replay, chip_power, [:MEMORY]; F, V, dt=1e-3, steps=15)
        a, b = only(history(first_run)), only(history(second_run))
        @test b.start == a.start && b.steps_held == a.steps_held
        @test b.ceq ≈ a.ceq rtol = 1e-12
        @test b.pact ≈ a.pact rtol = 1e-12
    end

    @testset "the manager allocates nothing over a mixing trace, with no history" begin
        trace = TraceReplay([repeat([0.0015 => busy, 0.0004 => quiet], 1000) for _ in 1:2])
        wl = workload(
            chip_power, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
        )
        call() = next_input!(wl, F, V, 100, 1e-3)
        call()
        @test all(_ -> (@allocated call()) == 0, 1:20)
    end

    @testset "as_trace refuses a run that kept no history" begin
        trace = TraceReplay([[0.002 => busy], [0.001 => quiet]])
        wl = workload(
            chip_power, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
        )
        @test_throws "built with `record=false`" as_trace(wl, 1e-3)
    end
end

@testset "shaped_gaussian" begin
    rng = Xoshiro(20261023)
    draws(shape) = [shaped_gaussian(10.0, shape, 2.0; rng) for _ in 1:20_000]
    @testset "no value leaves m ± D, at any shape" begin
        @test all(shape -> all(v -> 8 <= v <= 12, draws(shape)), (0.0, 0.3, 0.7, 1.0))
    end
    @testset "shape gathers the values: the spread falls as shape grows" begin
        # The formula once divided by the spread it had multiplied by, so shape changed nothing.
        spread(x) = sqrt(sum(abs2, x .- sum(x) / length(x)) / length(x))
        spreads = [spread(draws(shape)) for shape in (0.0, 0.5, 1.0)]
        @test spreads[1] > spreads[2] > spreads[3]
        @test spreads[3] < spreads[1] / 20
    end
    @testset "D = 0 gives m; a seeded generator repeats the values" begin
        @test shaped_gaussian(3.0, 0.5, 0.0) == 3.0
        @test shaped_gaussian(0.0, 0.2, 1.0; rng=Xoshiro(5)) ==
            shaped_gaussian(0.0, 0.2, 1.0; rng=Xoshiro(5))
    end
end

@testset "StochasticWorkload" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    chip_power, catalog = _workload_power()
    V = [0.8, 0.9]
    # One sample of exactly `cycles` cycles: every event alike.
    fixed(cycles; kw...) = StochasticWorkload(
        [(value=busy, cycles=(cycles, 0.0, 0.0), weight=(1.0, 0.0, 0.0))]; kw...
    )
    library = [
        (value=busy, cycles=(2e6, 0.3, 1.5e6), weight=(2.0, 0.5, 1.0)),
        (value=quiet, cycles=(1e6, 0.3, 8e5), weight=(1.0, 0.5, 1.0)),
    ]
    rows(h, e) = [
        (h.start[r], h.steps_held[r], h.ceq[r], h.pact[r]) for
        r in eachindex(h.entry) if h.entry[r] == e
    ]

    @testset "progress follows the frequency, and is measured against the nominal one" begin
        run = dry_run(
            fixed(2e6),
            chip_power,
            [:COMPUTE];
            F=[2e9, 1e9],
            V,
            dt=1e-3,
            steps=4,
            multiclock=:duplicate,
            nominal_frequency=[2e9, 2e9],
        )
        h = only(history(run))
        fast, slow = h.entry .== 1, h.entry .== 2
        @test h.steps_held[fast] == [1, 1, 1, 1] && h.steps_held[slow] == [2, 2]
        @test all(==(2e6), h.progress)
        @test h.nominal_progress[fast] == fill(2e6, 4) &&
            h.nominal_progress[slow] == fill(4e6, 2)
    end

    @testset "a linked Entry ends an event, idles until the others end it, and they go on together" begin
        run = dry_run(
            fixed(3e6),
            chip_power,
            [:COMPUTE => (multiclock=:link, idle=quiet)];
            F=[2e9, 1e9],
            V,
            dt=1e-3,
            steps=6,
        )
        h = only(history(run))
        fast = rows(h, 1)
        @test [r[1:2] for r in fast[1:3]] == [(0, 1), (1, 1), (2, 1)]
        @test fast[1][3] == busy.ceq                              # 2e6 cycles of work
        @test fast[2][3] ≈ (busy.ceq + quiet.ceq) / 2 rtol = 1e-12  # its last 1e6, then idle
        @test fast[3][3] == quiet.ceq                             # waiting
        @test fast[4][1] == 3 && rows(h, 2)[2][1] == 3            # the next event, together
    end

    @testset "every Entry of a duplicated Stream runs the same sequence" begin
        run = dry_run(
            StochasticWorkload(library; mix=[1 => 0.7, 2 => 0.3]),
            chip_power,
            [:COMPUTE];
            F=[2e9, 2e9],
            V,
            dt=1e-3,
            steps=40,
            multiclock=:duplicate,
            seed=3,
        )
        h = only(history(run))
        @test rows(h, 1) == rows(h, 2)
    end

    @testset "a seed repeats the run; a rewound Entry draws its sequence again" begin
        w = StochasticWorkload(library; length=5)
        run(seed) = only(
            history(
                dry_run(
                    w, chip_power, [:MEMORY]; F=[2e9, 1e9], V, dt=1e-3, steps=10^6, seed
                ),
            ),
        )
        @test rows(run(9), 1) == rows(run(9), 1)
        @test rows(run(9), 1) != rows(run(10), 1)
        twice = only(
            history(
                dry_run(
                    w,
                    chip_power,
                    [:MEMORY];
                    F=[2e9, 1e9],
                    V,
                    dt=1e-3,
                    steps=10^6,
                    at_end=:restart,
                    until=2,
                    seed=9,
                ),
            ),
        )
        first_pass = [r[2:4] for (r, k) in zip(rows(twice, 1), twice.repetition) if k == 1]
        second_pass = [r[2:4] for (r, k) in zip(rows(twice, 1), twice.repetition) if k == 2]
        @test first_pass == second_pass
    end

    @testset "a sequence of `length` events ends its Stream" begin
        run = dry_run(
            fixed(2e6; length=3), chip_power, [:MEMORY]; F=[2e9, 1e9], V, dt=1e-3, steps=100
        )
        @test run.now == 3
    end

    @testset "at 0 Hz an Entry makes no progress, and holds for every step left" begin
        run = dry_run(fixed(2e6), chip_power, [:MEMORY]; F=[0.0, 1e9], V, dt=1e-3, steps=7)
        h = only(history(run))
        @test h.steps_held == [7] && h.progress == [0.0]
    end

    @testset "the manager allocates nothing over a stochastic workload, with no history" begin
        w = StochasticWorkload(library; mix=[1 => 0.7, 2 => 0.3])
        wl = workload(
            chip_power,
            [w => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            record=false,
            seed=1,
        )
        F = [2e9, 1e9]
        call() = next_input!(wl, F, V, 100, 1e-3)
        call()
        @test all(_ -> (@allocated call()) == 0, 1:50)
    end

    @testset "validate_workload_model passes it, for one Stream or three" begin
        w = StochasticWorkload(library)
        @test validate_workload_model(w) === w
        # The check once gave two frequencies however many Entries it built.
        @test validate_workload_model(w, 3) === w
    end

    @testset "an empty library, a mix that cannot be drawn, or a length below 1, refused" begin
        @test_throws "needs at least one sample" StochasticWorkload(NamedTuple[])
        @test_throws "`mix` blends 0 samples" StochasticWorkload(library; mix=[0 => 1.0])
        @test_throws "`mix`'s probabilities sum to 0" StochasticWorkload(
            library; mix=[1 => 0.0]
        )
        @test_throws "`length` is 0" StochasticWorkload(library; length=0)
    end
end

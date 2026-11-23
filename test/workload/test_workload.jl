# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

include("workload_setup.jl")

"""A workload model that fails if it is ever asked for a *Quantum*."""
struct _Never <: CalvanaEngine.Workload.AbstractWorkloadModel end

CalvanaEngine.Power.activity_type(::_Never) = CMOSActivity
CalvanaEngine.Workload.idle_activity(::_Never) = CMOSActivity(0.0, 0.0, 0.0)
CalvanaEngine.Workload.requirement_type(::_Never) = Seconds
CalvanaEngine.Workload.rewind!(w::_Never, ::Int) = w
function CalvanaEngine.Workload.next_quantum!(::_Never, e::Int)
    return error("a Quantum was asked of Entry $(e)")
end

@testset "workload" begin
    fixture = _workload_power()
    (; chip_power, catalog) = fixture
    # The same chip, its clocks given their nominal frequencies, CA 2 GHz and CB 1 GHz.
    timed = _workload_power(; nominal=(2e9, 1e9))
    V = [something(v) for v in align(catalog, VoltageDomain, Dict(:VA => 0.8, :VB => 0.9))]
    F = [something(f) for f in align(catalog, ClockDomain, Dict(:CA => 2e9, :CB => 1e9))]
    dt = 1e-3
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(2e-10, 0.0, 0.5)

    @testset "the Channels the tests rely on" begin
        @test dynamic_channels(chip_power) == (
            activity=[1, 1, 2, 2],
            voltage=[1, 1, 1, 2],
            clock=[1, 2, 1, 1],
            model=[1, 1, 1, 2],
        )
    end

    @testset "an Entry per Stream and clock; each Entry feeds its Stream's Channels" begin
        steady = _Steady(busy, [5, 5], 10)
        wl_manager = _workload_on(
            fixture, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        @test wl_manager isa ChipWorkload
        @test sprint(show, wl_manager) == "ChipWorkload: 1 workload, 2 Streams, 3 Entries"
        b = only(wl_manager.bound)
        @test b.stream == [1, 1, 2] && b.clock == [1, 2, 1]
        @test next_input!(wl_manager, F, V, 100, dt) == 5
        cmos, lite = activity_values(wl_manager)
        @test cmos == [busy, busy, busy] && lite == [busy]
    end

    @testset "values reach power, through each Channel's own model" begin
        two = _workload_on(
            fixture,
            [
                _Steady(busy, [5], 10) => [:COMPUTE => (multiclock=:duplicate,)],
                _Steady(quiet, [3], 10) => [:MEMORY],
            ],
        )
        next_input!(two, F, V, 100, dt)
        @test activity_values(two) == ([busy, busy, quiet], [quiet])
        p = dynamic_power!(chip_power, V, F, activity_values(two))
        cmos(v, f, a) = v^2 * (f * a.ceq + a.coff) + a.pact
        @test p ≈ [
            cmos(V[1], F[1], busy),
            cmos(V[1], F[2], busy),
            cmos(V[1], F[1], quiet),
            cmos(V[2], F[1], quiet),
        ] rtol = 1e-14
    end

    @testset "the steps returned are the fewest any Entry holds, and at most steps_left" begin
        two = _workload_on(
            fixture,
            [_Steady(busy, [5], 10) => [:COMPUTE], _Steady(quiet, [3], 10) => [:MEMORY]];
            multiclock=:duplicate,
        )
        @test next_input!(two, F, V, 100, dt) == 3    # MEMORY's 3, COMPUTE's 5
        @test next_input!(two, F, V, 100, dt) == 2    # COMPUTE's last 2; MEMORY rewritten
        @test [b.held for b in two.bound] == [[0, 0], [1]]
        @test next_input!(two, F, V, 2, dt) == 1      # MEMORY's last 1, COMPUTE capped at 2
        @test [b.held for b in two.bound] == [[1, 1], [0]]
    end

    @testset "the history: one row per Entry written, with its event's account and values" begin
        wl_manager = _workload_on(
            fixture,
            [_Steady(busy, [4, 2], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        next_input!(wl_manager, F, V, 100, dt)
        next_input!(wl_manager, F, V, 100, dt)
        h = only(history(wl_manager))
        @test h.event == [1, 1, 1, 2]
        @test h.entry == [1, 2, 3, 3] && h.state == fill(:run, 4)
        @test only(entries(wl_manager)).stream == [1, 1, 2]    # COMPUTE twice, then MEMORY
        @test only(entries(wl_manager)).clock == [1, 2, 1]
        @test h.start == [0, 0, 0, 2] && h.steps_held == [4, 4, 2, 2]
        @test h.progress ≈ [4, 4, 2, 2] .* dt && h.nominal_progress == h.progress
        @test h.ceq == fill(1e-9, 4) && h.pact == zeros(4)
    end

    @testset "each Entry's rows cover every step, with no gap, whatever it holds" begin
        trace = TraceData([[0.0025 => busy, 0.001 => quiet], [0.004 => quiet]]; idle=quiet)
        library = SampleLibrary(
            [(
                value=busy,
                cycles=ShapedGaussian(; mean=3e6, bound=2e6, tightness=0.3),
                weight=ShapedGaussian(; mean=1, bound=0, tightness=0),
            )];
            length=4,
            idle=quiet,
        )
        for (w, at_end, multiclock, until) in (
            (trace, :hold, :duplicate, :last),
            (trace, :idle, :link, :last),
            (trace, :restart, :duplicate, 3),
            (trace, :restart_together, :duplicate, :limit),
            (library, :idle, :link, :last),
            (library, :restart, :duplicate, :limit),
        )
            wl_manager = _workload_on(
                timed, [w => [:COMPUTE, :MEMORY]]; multiclock, at_end, until, seed=2
            )
            ended = false
            for _ in 1:40
                ended = iszero(next_input!(wl_manager, F, V, 3, dt))
                ended && break
            end
            @test isempty(_check_history(only(history(wl_manager)), wl_manager.now; ended))
        end
    end

    @testset "the reports are live" begin
        wl_manager = _workload_on(
            fixture,
            [_Steady(busy, [4, 2], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        live = only(report(wl_manager))
        next_input!(wl_manager, F, V, 100, dt)
        @test live.progress ≈ [4, 4, 2] .* dt && live.nominal_progress == live.progress
        @test isnothing(live.model)
    end

    @testset "until = :first: a Stream's end ends the run, 0 is returned" begin
        wl_manager = _workload_on(
            fixture,
            [_Steady(busy, [1, 3], 2) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            until=:first,
        )
        @test next_input!(wl_manager, F, V, 100, dt) == 1
        @test next_input!(wl_manager, F, V, 100, dt) == 1
        @test next_input!(wl_manager, F, V, 100, dt) == 0     # COMPUTE has had its 2 events
    end

    @testset "reset! restarts every workload and clears the history" begin
        wl_manager = _workload_on(
            fixture,
            [_Steady(busy, [1, 3], 2) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        while next_input!(wl_manager, F, V, 100, dt) > 0
        end
        @test reset!(wl_manager) === wl_manager
        @test all(isempty, only(history(wl_manager)))
        @test next_input!(wl_manager, F, V, 100, dt) == 1
        @test only(history(wl_manager)).entry == [1, 2, 3]
    end

    @testset "no allocation where no history is recorded" begin
        wl_manager = _workload_on(
            fixture,
            [_Steady(busy, [4, 2], 10^9) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            record=false,
        )
        next_input!(wl_manager, F, V, 100, dt)
        @test (@allocated next_input!(wl_manager, F, V, 100, dt)) == 0
        @test all(isempty, only(history(wl_manager)))
    end

    @testset "a Stream that is no Activity, or run twice, is refused by align, by name" begin
        steady = _Steady(busy, [5, 5, 5], 10)
        @test_throws "the Streams `:CACHE` name no Activity of the chip, which declares " *
            "`COMPUTE`, `MEMORY`" _streams(fixture, [steady => [:COMPUTE, :MEMORY, :CACHE]])
        @test_throws "the Streams `:MEMORY` are listed more than once" _streams(
            fixture, [steady => [:COMPUTE, :MEMORY], steady => [:MEMORY]]
        )
        @test_throws "a Stream is given as \"COMPUTE\"" _streams(
            fixture, [steady => ["COMPUTE", :MEMORY]]
        )
    end

    @testset "an Activity driving dynamic Channels and run by none is refused, by code" begin
        @test_throws "the Streams of Activity 2 are run by no workload, and drive tiles with a dynamic " *
            "power model" _workload_on(
            fixture, [_Steady(busy, [5], 10) => [:COMPUTE]]; multiclock=:duplicate
        )
    end

    @testset "an Activity no Leaf runs needs no workload, and one fed is warned about" begin
        # SPARE, code 3, is declared and runs on no Leaf.
        document = replace(
            _WORKLOAD_CHIP,
            "activities: [COMPUTE, MEMORY]" => "activities: [COMPUTE, MEMORY, SPARE]",
        )
        spare = @test_logs (:warn, r"`:SPARE`") _workload_power(; document)
        unfed = [_Steady(busy, [5, 5], 10) => [:COMPUTE, :MEMORY]]
        @test _workload_on(spare, unfed; multiclock=:duplicate) isa ChipWorkload
        fed = [_Steady(busy, [5, 5, 5], 10) => [:COMPUTE, :MEMORY, :SPARE]]
        wl_manager = @test_logs (:warn, r"the Streams of Activity 3 are on no clock domain") _workload_on(
            spare, fed; multiclock=:duplicate
        )
        @test only(entries(wl_manager)).stream == [1, 1, 2]
    end

    @testset "a Stream with no Entry is never asked for a Quantum, and holds nothing back" begin
        # A workload with no Entry once threw at the first call, its reductions over its
        # Entries taken over none. `_Never` fails if it is asked for anything.
        document = replace(
            _WORKLOAD_CHIP,
            "activities: [COMPUTE, MEMORY]" => "activities: [COMPUTE, MEMORY, SPARE]",
        )
        spare = @test_logs (:warn, r"`:SPARE`") _workload_power(; document)
        pairs = [_Steady(busy, [5, 5], 2) => [:COMPUTE, :MEMORY], _Never() => [:SPARE]]
        wl_manager = @test_logs (:warn, r"the Streams of Activity 3 are on no clock domain") _workload_on(
            spare, pairs; multiclock=:duplicate
        )
        @test next_input!(wl_manager, F, V, 100, dt) == 5    # the first workload's pace alone
        while next_input!(wl_manager, F, V, 100, dt) > 0
        end
        @test wl_manager.now == 10    # two Quanta of 5 ms on each Entry; the other waits for none
        @test isempty(entries(wl_manager)[2].stream)
    end

    @testset "workloads aligned for another chip are refused" begin
        other = _workload_power()
        streams = _streams(other, [_Steady(busy, [5, 5], 10) => [:COMPUTE, :MEMORY]])
        @test_throws "the workloads were not aligned for this chip" build_workload(
            fixture.chip, fixture.models, streams; multiclock=:duplicate
        )
        @test_throws "the models were not aligned for this chip" build_workload(
            fixture.chip,
            other.models,
            _streams(fixture, [_Steady(busy, [5, 5], 10) => [:COMPUTE, :MEMORY]]);
            multiclock=:duplicate,
        )
    end

    @testset "a catalog names the Activities and clock domains an error is about" begin
        bare = TraceData([[0.002 => busy], [0.002 => busy]])
        named = (; catalog=fixture.catalog)
        @test_throws "the Streams of COMPUTE (Activity 1), MEMORY (Activity 2) have no idle value" _workload_on(
            fixture, [bare => [:COMPUTE, :MEMORY]]; named..., multiclock=:duplicate
        )
        steady = _Steady(busy, [5, 5], 10)
        @test_throws "the Streams of COMPUTE (Activity 1) (on CA (clock domain 1), CB (clock domain 2)) run on more than one clock" _workload_on(
            fixture, [steady => [:COMPUTE, :MEMORY]]; named...
        )
        @test_throws "MEMORY (Activity 2)'s `multiclock` is :spread" _workload_on(
            fixture,
            [steady => [:COMPUTE => (multiclock=:link,), :MEMORY => (multiclock=:spread,)]];
            named...,
        )
        @test_throws "the Streams of MEMORY (Activity 2) are run by no workload" _workload_on(
            fixture, [steady => [:COMPUTE]]; named..., multiclock=:duplicate
        )
        switched = _workload_power(_Switch())
        @test_throws "the Stream of MEMORY (Activity 2) drives _Switch" _workload_on(
            switched,
            [steady => [:COMPUTE, :MEMORY]];
            catalog=switched.catalog,
            multiclock=:duplicate,
        )
        @test_throws "the `sequence` of the Stream of COMPUTE (Activity 1) is 0" _workload_on(
            fixture, [steady => [:COMPUTE => (sequence=0,), :MEMORY]]; named...
        )
        @test_throws "the idle value of the Stream of COMPUTE (Activity 1) is a _SwitchActivity" _workload_on(
            fixture,
            [steady => [:COMPUTE => (idle=_SwitchActivity(1e-9),), :MEMORY]];
            named...,
            multiclock=:link,
        )
        trace = TraceData([[0.004 => busy]]; idle=quiet)
        @test_throws "the Stream of MEMORY (Activity 2) reads sequence 2, and its workload has 1" _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; named..., multiclock=:duplicate
        )
    end

    @testset "a catalog of another chip is refused, and changes nothing else" begin
        other = _workload_power()
        steady = _Steady(busy, [5, 5], 10)
        pairs = [steady => [:COMPUTE => (multiclock=:duplicate,), :MEMORY]]
        @test_throws "the catalog was compiled with another chip" _workload_on(
            fixture, pairs; catalog=other.catalog
        )
        with = _workload_on(fixture, pairs; catalog=fixture.catalog)
        without = _workload_on(fixture, pairs)
        @test next_input!(with, F, V, 100, dt) == next_input!(without, F, V, 100, dt)
    end

    @testset "a Stream on two clocks needs multiclock" begin
        steady = _Steady(busy, [5, 5], 10)
        @test_throws "the Streams of Activity 1 (on clock domain 1, clock domain 2) run on more than one clock" _workload_on(
            fixture, [steady => [:COMPUTE, :MEMORY]]
        )
        @test_throws "the default `multiclock` is :spread; give one of :duplicate, :link" _workload_on(
            fixture, [steady => [:COMPUTE, :MEMORY]]; multiclock=:spread
        )
        @test_throws "Activity 1's `multiclock` is :spread" _workload_on(
            fixture, [steady => [:COMPUTE => (multiclock=:spread,), :MEMORY]]
        )
    end

    @testset "a power model reading another Activity type is refused, naming both" begin
        switched = _workload_power(_Switch())
        @test_throws "the Stream of Activity 2 drives _Switch, which reads _SwitchActivity; its " *
            "workload writes CMOSActivity; give the Stream a workload that writes what " *
            "its model reads: its values of that type, or its labels with a table of " *
            "that type" _workload_on(
            switched,
            [_Steady(busy, [5, 5], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
    end

    @testset "the manager keeps each Stream's flag and idle value, and each Entry's clock" begin
        steady = _Steady(busy, [5, 5], 10)
        wl_manager = _workload_on(
            fixture, [steady => [:COMPUTE => (multiclock=:link, idle=quiet), :MEMORY]]
        )
        b = only(wl_manager.bound)
        @test (b.workload.setup.nsequences, b.workload.setup.sequence) == (2, [1, 1, 2])
        @test only(entries(wl_manager)).clock == [1, 2, 1]
        @test b.waits.linked == [[1, 2], Int[]]                       # COMPUTE linked
        @test b.idle == [quiet, CMOSActivity(0.0, 0.0, 0.0)]          # the model's default
    end

    @testset "every Stream needs an idle value, its own or its workload's" begin
        bare = TraceData([[0.002 => busy], [0.002 => busy]])
        @test_throws "the Streams of Activity 1, Activity 2 have no idle value" _workload_on(
            fixture, [bare => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        @test_throws "the Streams of Activity 2 have no idle value" _workload_on(
            fixture, [bare => [:COMPUTE => (idle=quiet,), :MEMORY]]; multiclock=:link
        )
        trace = TraceData([[0.002 => busy], [0.002 => busy]]; idle=quiet)
        wl_manager = _workload_on(fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:link)
        @test next_input!(wl_manager, F, V, 100, dt) == 2      # open-loop: nothing to wait for
        @test only(wl_manager.bound).workload.trace.idle == quiet
    end

    @testset "an idle value of the wrong type, or a setting of no name, is refused" begin
        steady = _Steady(busy, [5, 5], 10)
        @test_throws "the idle value of the Stream of Activity 1 is a _SwitchActivity, its workload writes " *
            "CMOSActivity" _workload_on(
            fixture,
            [steady => [:COMPUTE => (idle=_SwitchActivity(1e-9),), :MEMORY]];
            multiclock=:link,
        )
        @test_throws "the Stream of Activity 1 is given `idel`; a Stream's settings are" _workload_on(
            fixture, [steady => [:COMPUTE => (idel=quiet,), :MEMORY]]; multiclock=:duplicate
        )
    end

    @testset "workloads built by hand are those the stage builds, given the same seed" begin
        compute, memory = _Steady(busy, [5], 10), _Steady(quiet, [3], 10)
        pairs = [compute => [:COMPUTE], memory => [:MEMORY]]
        by_hand = _instantiate_on(fixture, pairs; seed=7)
        staged = _workload_on(fixture, pairs; multiclock=:duplicate, seed=7)
        @test by_hand isa Tuple{_SteadyBuilt,_SteadyBuilt}    # one model each, in order
        @test [m.setup for m in by_hand] == [b.workload.setup for b in staged.bound]
        @test [m.model for m in by_hand] == [compute, memory]
        # By hand, a workload need not run every Stream.
        @test only(_instantiate_on(fixture, [compute => [:MEMORY]])).setup.sequence == [1]
    end

    @testset "a model is told its Entries' sequences and its seed, and nothing of the chip" begin
        # A model was once handed each Entry's clock, nominal frequency, `multiclock` and idle
        # value, the manager's, which no model read.
        steady = _Steady(busy, [5, 5], 10)
        staged = _workload_on(
            timed, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, seed=3
        )
        setup = only(staged.bound).workload.setup
        @test keys(setup) == (:nsequences, :sequence, :seed)
        @test setup.sequence == [1, 1, 2]    # COMPUTE on two clocks: two cursors of sequence 1
    end

    @testset "at_end = :restart: an Entry starts its sequence again, the run going on" begin
        steady = _Steady(busy, [1, 3], 2)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=:limit,
        )
        @test [next_input!(wl_manager, F, V, 100, dt) for _ in 1:3] == [1, 1, 1]
        b = only(wl_manager.bound)
        @test b.repetition == [2, 2, 1] && b.ended == [1, 1, 0]
        h = only(history(wl_manager))
        @test h.repetition[h.event .== 3] == [2, 2]
    end

    @testset "until = n: the run ends once every Stream has reached its end n times" begin
        steady = _Steady(busy, [1, 3], 2)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=2,
        )
        steps = 0
        while (n = next_input!(wl_manager, F, V, 100, dt)) > 0
            steps += n
        end
        @test steps == 12                   # MEMORY's two sequences of 6 steps
        @test only(wl_manager.bound).ended[3] == 2
    end

    @testset "at_end = :hold, until = :last: the first to end holds until the last ends" begin
        steady = _Steady(busy, [1, 3], 2)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:hold,
            until=:last,
        )
        steps = 0
        while (n = next_input!(wl_manager, F, V, 100, dt)) > 0
            steps += n
        end
        @test steps == 6
        @test first(activity_values(wl_manager)) == [busy, busy, busy]
    end

    @testset "at_end = :idle: an ended Stream's Channels take its idle value" begin
        steady = _Steady(busy, [1, 3], 2)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE => (at_end=:idle, idle=quiet), :MEMORY]];
            multiclock=:duplicate,
            until=:last,
        )
        foreach(_ -> next_input!(wl_manager, F, V, 100, dt), 1:3)
        @test activity_values(wl_manager) == ([quiet, quiet, busy], [busy])
    end

    @testset "at_end = :restart_together: ended Streams idle, then all start again at once" begin
        steady = _Steady(busy, [1, 3], 2)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]];
            multiclock=:duplicate,
            at_end=:restart_together,
            until=:limit,
        )
        foreach(_ -> next_input!(wl_manager, F, V, 100, dt), 1:3)
        @test first(activity_values(wl_manager)) == [quiet, quiet, busy]      # COMPUTE waits
        @test next_input!(wl_manager, F, V, 100, dt) == 3                     # MEMORY's last event
        @test next_input!(wl_manager, F, V, 100, dt) == 1                     # all start again
        b = only(wl_manager.bound)
        @test b.repetition == [2, 2, 2] && !any(b.waiting)
        @test first(activity_values(wl_manager)) == [busy, busy, busy]
    end

    @testset "at_end and until: their values refused" begin
        steady = _Steady(busy, [1, 3], 2)
        run(; kw...) = _workload_on(
            fixture, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, kw...
        )
        @test_throws "the default `at_end` is :spin" run(; at_end=:spin)
        @test_throws "`until` is 0" run(; until=0)
        @test_throws "`until` is :never" run(; until=:never)
    end

    @testset "reset! rewinds every Entry, restarts the repetitions, and allocates nothing" begin
        steady = _Steady(busy, [1, 3], 10^9)
        wl_manager = _workload_on(
            fixture,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=:limit,
            record=false,
        )
        foreach(_ -> next_input!(wl_manager, F, V, 100, dt), 1:5)
        reset!(wl_manager)
        @test only(wl_manager.bound).repetition == [1, 1, 1]
        @test only(wl_manager.bound).workload.done == zeros(Int, 3)
        foreach(_ -> next_input!(wl_manager, F, V, 100, dt), 1:5)
        @test (@allocated reset!(wl_manager)) == 0
    end
end

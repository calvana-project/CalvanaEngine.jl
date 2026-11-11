# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power`, and the runs of one workload alone, of `workload_setup.jl`.
# A step a boundary cuts a repetition in, such as the step an average is found in, can move
# by that repetition's share of the step, T / dt of the range: that is the bound it is checked
# to. A step held whole by an average is checked to rounding.
include("workload_setup.jl")

using CalvanaEngine.Workload:
    AllOf,
    AnyOf,
    Cycles,
    Quantum,
    Seconds,
    TraceData,
    history,
    next_input!,
    reset!,
    workload

@testset "the long-run average of a sequence that repeats many times a step" begin
    busy, half, quiet = _BUSY, _HALF, _QUIET
    dt = 1e-3
    restart = (; at_end=:restart, until=:limit)
    rows(run, entry) = count(==(entry), only(history(run)).entry)

    @testset "an Entry alone holds the mix of its Quanta, by their time" begin
        r = _run_alone([[2e-8 => busy, 5e-8 => half]]; steps=6, restart...)
        values, mean, share = _step_values(r), (2 * 1.0 + 5 * 0.4) / 7, 7e-5
        @test all(≈(mean; rtol=1e-12), values[2:end])
        # The first step, served to its 16th end: within a repetition's share of it, 7e-5.
        @test values[1] ≈ mean atol = share
        # One row for the step it was found in, one holding the rest.
        h = only(history(r))
        @test h.steps_held == [1, 5]
        # Its progress, Seconds at any clock: a step's time each step held, and over the
        # run to the first step's share.
        @test h.progress[2] / 5 ≈ dt rtol = 1e-12
        @test sum(h.progress) ≈ 6e-3 atol = share * 1e-3
    end

    @testset "a sequence shorter than a step can place never filled the step" begin
        # 1e-300 s in a step of 1 ms is 1e-297 of it, which added to any instant inside the
        # step leaves it where it was: served repetition by repetition, the step never ended.
        # 1e-12 s is served a billion times a step.
        for d in (1e-12, 1e-300)
            r = _run_alone([[d => busy, 3d => half]]; steps=4, restart...)
            @test r.now == 4
            @test all(≈(0.55), only(history(r)).ceq)
        end
    end

    @testset "the third end of a sequence a millionth of a step long ends the run in step 1" begin
        r = _run_alone([[1e-9 => busy]]; steps=2, at_end=:restart, until=3)
        # Its third end, 3e-6 into the first step: served, the run ends with that step.
        @test r.now == 1 && only(history(r)).steps_held == [1]
    end

    @testset "the end `until` asks for falls in the step its time comes in" begin
        # 7e-5 of a step a repetition: the 40,000th end at 2.8 steps, the 100,000th on the
        # start of step 8, the 100,001st 70 ns into it. The run was once ended at that start,
        # read from the step's first end; served, at 1e-12, it ends alike.
        cases = (
            (1e-3, 3),
            (1e-3, 40_000),
            (1e-3, 100_000),
            (1e-3, 100_001),
            (1e-12, 100_000),
            (1e-12, 100_001),
        )
        for (averaging_threshold, n) in cases
            r = _run_alone(
                [[2e-8 => busy, 5e-8 => half]];
                at_end=:restart,
                until=n,
                averaging_threshold,
            )
            @test r.now == ceil(Int, n * 7e-5 - 1e-9)
        end
    end

    @testset "a row names the repetition it starts in" begin
        r = _run_alone([[2.5e-7 => busy]]; steps=5, restart...)
        h = only(history(r))
        # 4000 repetitions a step: the second row starts at step 1, in the 4001st. The 4000th
        # end falls on that boundary, so rounding may count it on either side of it.
        @test h.start == [0, 1] && h.repetition[2] in (4000, 4001)
    end

    @testset "a cut at every step changes nothing" begin
        sequences = [[2e-8 => busy, 5e-8 => half]]
        whole = _run_alone(sequences; steps=20, restart...)
        cut = _run_alone(sequences; steps=0, restart...)
        for _ in 1:20
            next_input!(cut, [1e9], (), 1, dt)
        end
        @test _step_values(cut) ≈ _step_values(whole) atol = 7e-5
    end

    @testset "linked Entries repeat as one, the faster idling" begin
        r = _run_alone(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            streams=[:S => (multiclock=:link,)],
            clocks=[[1, 2]],
            F=[1e9, 0.5e9],
            nominal_frequency=[1e9, 1e9],
            steps=6,
            restart...,
        )
        mean = (30 * 1.0 + 50 * 0.4) / 80
        fast, slow = _step_values(r, 1), _step_values(r, 2)
        # The Entry at 1 GHz runs half the time of the one at 0.5 GHz, and idles the rest.
        @test all(≈(mean / 2; rtol=1e-9), fast[2:end])
        @test all(≈(mean; rtol=1e-9), slow[2:end])
        # A repetition takes 160 ns, at the slower clock: 1.6e-4 of a step.
        @test fast[1] ≈ mean / 2 atol = 1.6e-4
        @test slow[1] ≈ mean atol = 1.6e-4
    end

    @testset "Entries that start again together repeat at the longest's pace" begin
        sequences = [[2e-8 => busy], [5e-8 => busy, 3e-8 => half], [1e-8 => half]]
        r = _run_alone(
            sequences;
            streams=[:A, :B, :C],
            clocks=[[1], [1], [1]],
            steps=6,
            at_end=:restart_together,
            until=:limit,
        )
        first_entry, third_entry = _step_values(r, 1), _step_values(r, 3)
        @test first_entry[2:end] ≈ fill(2 / 8, 5)
        @test third_entry[2:end] ≈ fill(0.4 / 8, 5)
        @test first_entry[1] ≈ 2 / 8 atol = 8e-5
        @test third_entry[1] ≈ 0.4 / 8 atol = 8e-5
    end

    @testset "a waiter faster than what it waits for repeats at that one's pace" begin
        waiter = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [waiter, [6e-8 => busy, 3e-8 => half]]
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=6, restart...)
        # 2e-8 s of its own every 9e-8 s of the other's.
        values = _step_values(r, 1)
        @test values[2:end] ≈ fill(1.4 / 9, 5)
        @test values[1] ≈ 1.4 / 9 atol = 9e-5
    end

    @testset "a waiter slower than what it waits for repeats at its own" begin
        waiter = [Quantum(busy, Seconds(8e-8), (2 => 1,)), Quantum(half, Seconds(7e-8))]
        sequences = [waiter, [2e-8 => busy, 1e-8 => half]]
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=6, restart...)
        # Each at its own pace: the faster always repetitions ahead of the slower.
        slower, faster = _step_values(r, 1), _step_values(r, 2)
        @test slower[2:end] ≈ fill((8 + 7 * 0.4) / 15, 5)
        @test faster[2:end] ≈ fill((2 + 0.4) / 3, 5)
        @test slower[1] ≈ (8 + 7 * 0.4) / 15 atol = 1.5e-4
        @test faster[1] ≈ (2 + 0.4) / 3 atol = 3e-5
    end

    @testset "an AnyOf waits for the fastest of its conditions, an AllOf for the slowest" begin
        for (condition, period) in ((AnyOf, 6), (AllOf, 9))
            first_quantum = Quantum(busy, Seconds(1e-8), (condition(2 => 1, 3 => 1),))
            waiter = [first_quantum, Quantum(half, Seconds(1e-8))]
            sequences = [waiter, [6e-8 => busy], [9e-8 => half]]
            r = _run_alone(
                sequences; streams=[:A, :B, :C], clocks=[[1], [1], [1]], steps=6, restart...
            )
            values = _step_values(r, 1)
            @test values[2:end] ≈ fill(1.4 / period, 5)
            @test values[1] ≈ 1.4 / period atol = 9e-5
        end
    end

    @testset "beside a long sequence, only the short one is averaged" begin
        # The long one's first Quantum waits once for the short one's first, 2e-8 s; after
        # that the short one is always repetitions ahead.
        long = [Quantum(busy, Seconds(2.3e-3), (2 => 1,)), Quantum(half, Seconds(1.1e-3))]
        sequences = [long, [2e-8 => busy, 1e-8 => half]]
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=12, restart...)
        # The long Entry is served as before, its barrier on the averaged one holding.
        @test rows(r, 2) == 2
        @test rows(r, 1) > 2
        exact = _exact_means([2.3e-3 => 1.0, 1.1e-3 => 0.4], 12, dt; t0=2e-8)
        @test _step_values(r, 1) ≈ exact atol = _EXACT
    end

    @testset "a short waiter held by a long sequence keeps the long one's pace" begin
        # A short waiter held to a long sequence's pace is not short, and is served.
        short = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [short, [2e-3 => busy, 1e-3 => half]]
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=9, restart...)
        @test rows(r, 1) > 2
        # 20 ns of value in each repetition of 3 steps.
        @test all(≈(0.0; atol=2e-5), _step_values(r, 1))
    end

    @testset "Entries waiting for each other still raise, short as they are" begin
        sequences = [
            [Quantum(busy, Seconds(1e-8), (2 => 1,))],
            [Quantum(half, Seconds(1e-8), (1 => 1,))],
        ]
        @test_throws "wait for each other" _run_alone(
            sequences; streams=[:A, :B], clocks=[[1], [1]], steps=3, at_end=:restart
        )
    end

    @testset "a new frequency has it served again, and averaged again where still short" begin
        # 80 cycles a repetition: 4 steps at 1 GHz and at 2.5 GHz are whole repetitions, so
        # at 20 kHz the sequence starts on a step's start, a repetition then 4 steps long.
        wl = _run_alone(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            steps=0,
            nominal_frequency=[1e9],
            restart...,
        )
        for F in (1e9, 2.5e9, 2e4), _ in 1:4
            next_input!(wl, [F], (), 1, dt)
        end
        values, h = _step_values(wl), only(history(wl))
        @test all(≈(0.625; atol=8e-5), values[1:8])
        # One row a step, as the calls are: at 2.5 GHz a step makes 2.5 steps' time of
        # progress at the nominal 1 GHz.
        @test h.progress[6:8] ≈ fill(2.5 * dt, 3) rtol = 1e-9
        # A repetition of 4 steps is served, from the start of its sequence.
        @test values[9:12] ≈ [1.0, 0.7, 0.4, 0.4] atol = 1e-9
        @test rows(wl, 1) == 12
    end

    @testset "an Entry alone resumes where it was, at a new frequency or step" begin
        # 80 cycles a repetition, about 8e-5 of a step at 1 GHz: averaged within the first
        # step. At 10 kHz, or in steps of 10 ns, a repetition is about 8 steps long, so
        # where in it the Entry was shows for steps. It was served again from its sequence's
        # start, its steps up to a repetition off those of a run that serves every
        # repetition, which is what it is compared with here. Each interval of 3 steps ends
        # inside a Quantum, away from a step boundary at the next pace: there, the two runs'
        # rounding, about 1e-13 of a step at 1 GHz and 1e5 times that at 10 kHz, could put
        # one end on either side of it.
        sequences = [[busy => Cycles(30.0), half => Cycles(50.0)]]
        settings = (; nominal_frequency=[1e9], restart...)
        compare(calls; kw...) = (
            _run_in_calls(sequences, calls; settings..., kw...),
            _run_in_calls(sequences, calls; averaging_threshold=1e-12, settings..., kw...),
        )
        cases = [
            "a new frequency" => [(1.0031234e9, dt, 3), (1e4, dt, 12)],
            "a new step" => [(1.003e9, dt, 3), (1.003e9, 1e-8, 30)],
            # Three steps holding 37,612 repetitions and a hundredth, then 99 hundredths.
            "a phase near 0" => [(80 * 37_612.01 / 3e-3, dt, 3), (1e4, dt, 12)],
            "a phase near 1" => [(80 * 37_612.99 / 3e-3, dt, 3), (1e4, dt, 12)],
        ]
        for (name, calls) in cases
            averaged, served = compare(calls)
            @test only(averaged.bound).averaging.on == [false]
            @test _same_rows(
                _rows_from(averaged, 3), _rows_from(served, 3); atol=_EXACT, dt
            )
            @test only(averaged.bound).ended == only(served.bound).ended
        end
        # 12,500 repetitions a step at 1 GHz: the 37,500th end falls on the boundary of the
        # control interval, and ends the run there, as served.
        averaged, served = compare([(1e9, dt, 3), (1e4, dt, 12)]; until=37_500)
        @test averaged.now == served.now == 3
    end

    @testset "the value does not jump where averaging starts" begin
        # Repetitions of 0.9 and 1.1 thousandths of a step: averaged, then served.
        under, over = (
            _run_alone([[T => busy, 3T => half]]; steps=4, restart...) for
            T in (0.225e-6, 0.275e-6)
        )
        @test _step_values(under) ≈ _step_values(over) atol = 2e-3
    end

    @testset "a larger averaging threshold averages a longer repetition, as exactly" begin
        # 2e-3 of a step: served at the default threshold, averaged at 1e-2.
        pieces = [0.5e-6 => busy, 1.5e-6 => half]
        served, averaged = (
            _run_alone([pieces]; steps=4, averaging_threshold=a, restart...) for
            a in (1e-3, 1e-2)
        )
        @test _step_values(averaged) ≈ _step_values(served) atol = 2e-3
    end

    @testset "a call that holds an average allocates nothing; reset! serves it again" begin
        chip_power, _ = _workload_power()
        trace = TraceData([[2e-8 => busy, 5e-8 => half], [1e-300 => half]]; idle=quiet)
        wl = workload(
            chip_power,
            [trace => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=:limit,
            record=false,
        )
        F, V = [1e9, 1e9], [0.8, 0.9]
        next_input!(wl, F, V, 1, dt)
        call() = next_input!(wl, F, V, 1, dt)
        call()
        @test all(_ -> (@allocated call()) == 0, 1:20)
        @test all(only(wl.bound).averaging.on)
        reset!(wl)
        @test !any(only(wl.bound).averaging.on)
        @test next_input!(wl, F, V, 3, dt) == 1    # served up to its 16th end, then held
        @test next_input!(wl, F, V, 3, dt) == 3
    end
end

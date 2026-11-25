# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Edge cases of time inside a step, each checked at the precision that matters for a step's
# value, which is a mean over the step fed to a power model: values to a millionth of the
# range (below any power model's accuracy, above floating-point rounding, so a correct
# implementation passes and a lost or misplaced piece fails), step counts exactly. Where a
# sequence repeats many times a step, a step boundary cuts one repetition, which can move the
# step's value by that repetition's share of the step, T / dt of the range: that is the bound.
# Every case runs through the public API, with the manager's default settings.

include("workload_setup.jl")

using CalvanaEngine.Workload: AllOf, AnyOf, Cycles, Quantum, Seconds, history, next_input!

@testset "time inside a step: edge cases" begin
    busy, half, quiet = _BUSY, _HALF, _QUIET
    restart = (; at_end=:restart, until=:limit)

    @testset "Quanta far shorter than a step are weighted by their exact time" begin
        # 0.25 and 0.75, then 2.3 and 1.7, of 2^-20 of a step: a grid of 2^-20 a step read
        # the first as all quiet and the second as 0.5.
        for (a, b, mean) in ((0.25, 0.75, 0.25), (2.3, 1.7, 0.575))
            r = _run_alone(
                [[a / 2^20 => busy, b / 2^20 => quiet]]; dt=1.0, steps=1, restart...
            )
            # A repetition is (a + b) / 2^20 of the step: the most a boundary can move it.
            @test only(_step_values(r)) ≈ mean atol = (a + b) / 2^20
        end
    end

    @testset "a length written as a decimal holds its whole steps, and the run ends there" begin
        # 0.043 / 0.001 is 42.99999999999999 in Float64.
        r = _run_alone([[0.043 => busy]])
        h = only(history(r))
        @test (h.start[1], h.steps_held[1]) == (0, 43)
        @test r.now == 43
    end

    @testset "pieces that sum to a step boundary end the run on it" begin
        # 3000 pieces of 1 µs: the sum lands within rounding of 3 ms, not past it.
        r = _run_alone([fill(1e-6 => busy, 3000)])
        @test r.now == 3
        # 0.1 + 0.2 lands an ulp past 0.3: one step, not a sliver of a second.
        @test _run_alone([[0.1 => busy, 0.2 => busy]]; dt=0.3).now == 1
    end

    @testset "an end a few ulps past a boundary releases a waiter on it" begin
        sequences = [[0.1 => busy, 0.2 => busy], [Quantum(half, Seconds(0.3), (1 => 2,))]]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], dt=0.3)
        @test r.now == 2
        @test _step_values(r, 2) ≈ [0.0, 0.4] atol = _EXACT
    end

    @testset "an end just short of a boundary changes the step's value by its distance" begin
        # 0.0429995 s ends half a µs before the 43rd step's end, 5e-4 of a step.
        r = _run_alone([[0.0429995 => busy]])
        @test r.now == 43
        @test all(≈(1.0; atol=5e-4), _step_values(r))
    end

    @testset "a Quantum cut at every call ends on its own step" begin
        # Counted down in seconds, a rounding at every call put its end a step early.
        n, dt = 2 * 10^5, 1e-3
        r = _run_alone([[n * dt => busy, 2dt => half]]; dt, steps=0)
        now = 0
        while now < n + 2
            now += next_input!(r, [1e9], (), 1, dt)
        end
        v = _step_values(r)
        @test v[n] == 1.0 && v[n + 1] == 0.4
    end

    @testset "a Quantum of cycles under a changing clock ends where its cycles run out" begin
        # 1e7 cycles, then half: 3 steps at 1 GHz and 3 at 0.7 GHz, in turn, served 2 steps
        # a call. Its cycles run out 0.5 / 0.7 into the 12th step.
        r = _run_alone(
            [[busy => Cycles(1e7), half => Cycles(1e9)]]; steps=0, nominal_frequency=[1e9]
        )
        for k in 0:4, F in (1e9, 0.7e9)
            left = 3
            while left > 0
                left -= next_input!(r, [F], (), min(left, 2), 1e-3)
            end
        end
        x = 0.5 / 0.7
        @test _step_values(r)[11:13] ≈ [1.0, x + 0.4 * (1 - x), 0.4] atol = _EXACT
    end

    @testset "Quanta shorter than a µs do not push the run's end later" begin
        # 100.5 ms of 0.7 µs and 0.3 µs pieces: the run ends in the 101st step.
        r = _run_alone([repeat([0.7e-6 => busy, 0.3e-6 => half], 100_500)]; steps=200)
        @test r.now == 101
    end

    @testset "a short barrier wait holds the idle value" begin
        # A works 2 µs, then waits for B's 2.5 µs repetition: a fifth of A's time is idle.
        sequences = [
            [Quantum(busy, Seconds(2e-6), (2 => 1,))], [Quantum(half, Seconds(2.5e-6))]
        ]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=3, restart...)
        @test _step_values(r, 1)[2:3] ≈ [0.8, 0.8] atol = _EXACT
    end

    @testset "a repetition of 0.4 of a step is served as it falls" begin
        pieces = [0.2e-3 => busy, 0.2e-3 => half]
        r = _run_alone([pieces]; steps=10, restart...)
        exact = _exact_means([0.2e-3 => 1.0, 0.2e-3 => 0.4], 10, 1e-3)
        @test _step_values(r) ≈ exact atol = _EXACT
    end

    @testset "a history row records the repetition its values start in" begin
        # A repetition of 0.3 of a step: repetition k starts at 0.3 (k - 1), so step 0 starts
        # in the 1st, step 1 in the 4th (0.9 to 1.2) and step 2 in the 7th (1.8 to 2.1). The
        # repetition a step ends in is the 4th, the 7th and the 10th.
        r = _run_alone([[0.15e-3 => busy, 0.15e-3 => half]]; steps=3, restart...)
        @test only(history(r)).repetition == [1, 4, 7]
        # A repetition of exactly a step ends on each step's start: the row starts in the next.
        r = _run_alone([[0.5e-3 => busy, 0.5e-3 => half]]; steps=3, restart...)
        @test only(history(r)).repetition == [1, 2, 3]
    end

    @testset "a row's repetition, where Entries wait for each other or restart together" begin
        # The cases above, on the path where Entries wait for each other: one Stream on two
        # linked clocks restarting, and two Streams restarting together.
        linked = (; clocks=[[1, 2]], F=[1e9, 1e9], multiclock=:link, at_end=:restart)
        together = (; streams=[1, 2], clocks=[[1], [1]], at_end=:restart_together)
        for (kw, sequences) in ((linked, 1), (together, 2))
            for (pieces, expected) in (
                ([0.15e-3 => busy, 0.15e-3 => half], [1, 4, 7]),
                ([0.5e-3 => busy, 0.5e-3 => half], [1, 2, 3]),
            )
                r = _run_alone(fill(pieces, sequences); steps=3, until=:limit, kw...)
                h = only(history(r))
                @test all(h.repetition[h.entry .== e] == expected for e in unique(h.entry))
                @test length(unique(h.entry)) == 2
            end
        end
    end

    @testset "a repetition too short for the step to resolve raises, not spins, naming it" begin
        # 1e-300 s added to an instant inside a step of 1 ms leaves it where it was: started
        # again, the repetition ended at the same instant for ever.
        message(name) =
            "the Stream $(name) repeats in less than Float64 can resolve in a step: at " *
            "1.0e9 Hz, in steps of 0.001 s"
        @test_throws message(1) _run_alone([[1e-300 => busy, 3e-300 => half]]; restart...)
        # In a group, the Entries that wait for each other each repeat at that instant.
        two = (; streams=[1, 2], clocks=[[1], [1]])
        @test_throws message(1) _run_alone(
            [[1e-300 => busy], [3e-300 => half]]; two..., at_end=:restart_together
        )
        waiter = [Quantum(busy, Seconds(1e-300), (2 => 1,))]
        @test_throws message(2) _run_alone([waiter, [1e-300 => half]]; two..., restart...)
        @test_throws message(1) _run_alone(
            [[1e-300 => busy]];
            streams=[1 => (multiclock=:link,)],
            clocks=[[1, 2]],
            F=[1e9, 1e9],
            restart...,
        )
    end

    @testset "a repetition of no time is the limit: every end at once" begin
        @test _run_alone([[0.0 => busy]]; at_end=:restart, until=3).now == 0
    end

    @testset "ends meant to coincide show no wait" begin
        # A waits for B's second end: 0.1 + 0.2 against 0.3 ms, a few ulps apart.
        sequences = [
            [0.3e-3 => busy, Quantum(busy, Seconds(0.2e-3), (2 => 2,))],
            [0.1e-3 => half, 0.2e-3 => half],
        ]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=2)
        @test only(_step_values(r, 1)) ≈ 0.5 atol = _EXACT
    end

    @testset "a clock at 0 Hz serves no cycles, and loses none" begin
        r = _run_alone(
            [[Quantum(busy, Cycles(2e6)), Quantum(half, Seconds(1e-3))]];
            steps=0,
            nominal_frequency=[1e9],
        )
        for F in (1e9, 0.0, 0.0, 1e9, 1e9)
            next_input!(r, [F], (), 1, 1e-3)
        end
        @test _step_values(r)[[1, 4, 5]] ≈ [1.0, 1.0, 0.4] atol = _EXACT
    end

    @testset "a repetition far shorter than a step holds the mix of its Quanta" begin
        r = _run_alone([[2e-8 => busy, 5e-8 => half]]; steps=6, restart...)
        mean, share = (2 * 1.0 + 5 * 0.4) / 7, 7e-5
        @test all(≈(mean; atol=share), _step_values(r))
        # Its progress, Seconds at any clock: a step's time each step, to the same share.
        h = only(history(r))
        @test sum(h.progress) ≈ 6e-3 atol = share * 1e-3
    end

    @testset "the third end of a sequence a millionth of a step long ends the run in step 1" begin
        r = _run_alone([[1e-9 => busy]]; steps=2, at_end=:restart, until=3)
        # Its third end, 3e-6 into the first step: the run ends with that step.
        @test r.now == 1 && only(history(r)).steps_held == [1]
    end

    @testset "the end `until` asks for falls in the step its time comes in" begin
        # 7e-5 of a step a repetition: the 40,000th end at 2.8 steps, the 100,000th on the
        # start of step 8, the 100,001st 70 ns into it. The run was once ended at that start,
        # read from the step's first end.
        for n in (3, 40_000, 100_000, 100_001)
            r = _run_alone([[2e-8 => busy, 5e-8 => half]]; at_end=:restart, until=n)
            @test r.now == ceil(Int, n * 7e-5 - 1e-9)
        end
    end

    @testset "a cut at every step changes nothing" begin
        sequences = [[2e-8 => busy, 5e-8 => half]]
        whole = _run_alone(sequences; steps=20, restart...)
        cut = _run_alone(sequences; steps=0, restart...)
        for _ in 1:20
            next_input!(cut, [1e9], (), 1, 1e-3)
        end
        @test _step_values(cut) ≈ _step_values(whole) atol = 7e-5
    end

    @testset "linked Entries repeat as one, the faster idling" begin
        r = _run_alone(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            streams=[1 => (multiclock=:link,)],
            clocks=[[1, 2]],
            F=[1e9, 0.5e9],
            nominal_frequency=[1e9, 1e9],
            steps=6,
            restart...,
        )
        mean = (30 * 1.0 + 50 * 0.4) / 80
        # A repetition takes 160 ns, at the slower clock: 1.6e-4 of a step.
        @test all(≈(mean / 2; atol=1.6e-4), _step_values(r, 1))
        @test all(≈(mean; atol=1.6e-4), _step_values(r, 2))
    end

    @testset "Entries restarting together repeat at the longest's pace" begin
        sequences = [[2e-8 => busy], [5e-8 => busy, 3e-8 => half], [1e-8 => half]]
        r = _run_alone(
            sequences;
            streams=[1, 2, 3],
            clocks=[[1], [1], [1]],
            steps=6,
            at_end=:restart_together,
            until=:limit,
        )
        @test all(≈(2 / 8; atol=8e-5), _step_values(r, 1))
        @test all(≈(0.4 / 8; atol=8e-5), _step_values(r, 3))
    end

    @testset "a waiter faster than what it waits for repeats at that one's pace" begin
        waiter = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [waiter, [6e-8 => busy, 3e-8 => half]]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=6, restart...)
        @test all(≈(1.4 / 9; atol=9e-5), _step_values(r, 1))
    end

    @testset "a waiter slower than what it waits for runs at its own pace" begin
        waiter = [Quantum(busy, Seconds(8e-8), (2 => 1,)), Quantum(half, Seconds(7e-8))]
        sequences = [waiter, [2e-8 => busy, 1e-8 => half]]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=6, restart...)
        @test all(≈((8 + 7 * 0.4) / 15; atol=1.5e-4), _step_values(r, 1))
        @test all(≈((2 + 0.4) / 3; atol=3e-5), _step_values(r, 2))
    end

    @testset "an AnyOf waits for the fastest of its conditions, an AllOf for the slowest" begin
        for (condition, period) in ((AnyOf, 6), (AllOf, 9))
            first_quantum = Quantum(busy, Seconds(1e-8), (condition(2 => 1, 3 => 1),))
            waiter = [first_quantum, Quantum(half, Seconds(1e-8))]
            sequences = [waiter, [6e-8 => busy], [9e-8 => half]]
            r = _run_alone(
                sequences; streams=[1, 2, 3], clocks=[[1], [1], [1]], steps=6, restart...
            )
            @test all(≈(1.4 / period; atol=9e-5), _step_values(r, 1))
        end
    end

    @testset "a long sequence waiting on a short one is served as it falls" begin
        # Its first Quantum waits once for the short one's first, 2e-8 s; after that the
        # short one is always repetitions ahead.
        long = [Quantum(busy, Seconds(2.3e-3), (2 => 1,)), Quantum(half, Seconds(1.1e-3))]
        sequences = [long, [2e-8 => busy, 1e-8 => half]]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=12, restart...)
        exact = _exact_means([2.3e-3 => 1.0, 1.1e-3 => 0.4], 12, 1e-3; t0=2e-8)
        @test _step_values(r, 1) ≈ exact atol = _EXACT
    end

    @testset "a short waiter held by a long sequence keeps the long one's pace" begin
        short = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [short, [2e-3 => busy, 1e-3 => half]]
        r = _run_alone(sequences; streams=[1, 2], clocks=[[1], [1]], steps=9, restart...)
        # 20 ns of value in each repetition of 3 steps.
        @test all(≈(0.0; atol=2e-5), _step_values(r, 1))
    end

    @testset "Entries waiting for each other raise, however short" begin
        sequences = [
            [Quantum(busy, Seconds(1e-8), (2 => 1,))],
            [Quantum(half, Seconds(1e-8), (1 => 1,))],
        ]
        @test_throws "wait for each other" _run_alone(
            sequences; streams=[1, 2], clocks=[[1], [1]], steps=3, at_end=:restart
        )
    end

    @testset "a new clock serves a short repetition at its new pace" begin
        # 80 cycles a repetition: 4 steps at 1 GHz and at 2.5 GHz are whole repetitions, so
        # at 20 kHz the sequence starts on a step's start, a repetition then 4 steps long.
        r = _run_alone(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            steps=0,
            nominal_frequency=[1e9],
            restart...,
        )
        for F in (1e9, 2.5e9, 2e4), _ in 1:4
            next_input!(r, [F], (), 1, 1e-3)
        end
        v, h = _step_values(r), only(history(r))
        @test all(≈(0.625; atol=8e-5), v[1:8])
        # One row a step, as the calls are: at 2.5 GHz a step makes 2.5 steps' time of
        # progress at the nominal 1 GHz.
        @test h.progress[6:8] ≈ fill(2.5e-3, 3) rtol = 1e-9
        @test v[9:12] ≈ [1.0, 0.7, 0.4, 0.4] atol = _EXACT
    end
end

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

using CalvanaEngine.Workload: Cycles, Quantum, Seconds, history, next_input!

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
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], dt=0.3)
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
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=3, restart...)
        @test _step_values(r, 1)[2:3] ≈ [0.8, 0.8] atol = _EXACT
    end

    @testset "a repetition of 0.4 of a step is served as it falls" begin
        pieces = [0.2e-3 => busy, 0.2e-3 => half]
        r = _run_alone([pieces]; steps=10, restart...)
        exact = _exact_means([0.2e-3 => 1.0, 0.2e-3 => 0.4], 10, 1e-3)
        @test _step_values(r) ≈ exact atol = _EXACT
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
        r = _run_alone(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=2)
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
end

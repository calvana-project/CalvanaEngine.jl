# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Edge cases of time inside a step, each checked at the precision that matters for a step's
# value, which is a mean over the step fed to a power model: values to a millionth of the
# range (below any power model's accuracy, above floating-point rounding, so a correct
# implementation passes and a lost or misplaced piece fails), step counts exactly. Where a
# sequence repeats many times a step, a step boundary cuts one repetition, which can move the
# step's value by that repetition's share of the step, T / dt of the range: that is the bound.
# Every case runs through the public API, with the manager's default settings.

using Test
using CalvanaEngine.Power: CMOSActivity
using CalvanaEngine.Workload:
    AllOf, AnyOf, Cycles, Quantum, Seconds, TraceData, dry_run, history, next_input!

const _EC_BUSY, _EC_HALF, _EC_QUIET = CMOSActivity(1.0, 0.0, 0.0),
CMOSActivity(0.4, 0.0, 0.0),
CMOSActivity(0.0, 0.0, 0.0)
const _EC_EXACT = 1e-6

"""Run `sequences` alone, one clock domain each unless `clocks` says, the quiet value idle."""
function _ec_run(sequences; streams=[:S], clocks=[[1]], F=[1e9], dt=1e-3, steps=50, kw...)
    trace = TraceData(sequences; idle=_EC_QUIET)
    return dry_run(trace, streams, clocks; F, dt, steps, kw...)
end

"""Each step's value of `entry`, as `ceq`, over the steps the run took."""
function _ec_steps(run, entry=1)
    h = only(history(run))
    v = fill(NaN, run.now)
    for r in eachindex(h.entry), s in h.start[r] .+ (0:(h.steps_held[r] - 1))
        h.entry[r] == entry && s < run.now && (v[s + 1] = h.ceq[r])
    end
    return v
end

"""
The exact mean over each of `n` steps of `dt` of `pieces`, `duration => ceq`, repeated for
ever from `t0`, `0` before it.
"""
function _ec_exact(pieces, n, dt; t0=0.0)
    period = sum(first, pieces)
    return map(1:n) do k
        a, b = (k - 1) * dt, k * dt
        s, total = t0 + max(0, floor((a - t0) / period)) * period, 0.0
        while s < b
            for (d, v) in pieces
                total += max(0.0, min(b, s + d) - max(a, s)) * v
                s += d
            end
        end
        return total / dt
    end
end

@testset "time inside a step: edge cases" begin
    busy, half, quiet = _EC_BUSY, _EC_HALF, _EC_QUIET
    restart = (; at_end=:restart, until=:limit)

    @testset "Quanta far shorter than a step are weighted by their exact time" begin
        # 0.25 and 0.75, then 2.3 and 1.7, of 2^-20 of a step: a grid of 2^-20 a step read
        # the first as all quiet and the second as 0.5.
        for (a, b, mean) in ((0.25, 0.75, 0.25), (2.3, 1.7, 0.575))
            r = _ec_run(
                [[a / 2^20 => busy, b / 2^20 => quiet]]; dt=1.0, steps=1, restart...
            )
            # A repetition is (a + b) / 2^20 of the step: the most a boundary can move it.
            @test only(_ec_steps(r)) ≈ mean atol = (a + b) / 2^20
        end
    end

    @testset "a length written as a decimal holds its whole steps, and the run ends there" begin
        # 0.043 / 0.001 is 42.99999999999999 in Float64.
        r = _ec_run([[0.043 => busy]])
        h = only(history(r))
        @test (h.start[1], h.steps_held[1]) == (0, 43)
        @test r.now == 43
    end

    @testset "pieces that sum to a step boundary end the run on it" begin
        # 3000 pieces of 1 µs: the sum lands within rounding of 3 ms, not past it.
        r = _ec_run([fill(1e-6 => busy, 3000)])
        @test r.now == 3
        # 0.1 + 0.2 lands an ulp past 0.3: one step, not a sliver of a second.
        @test _ec_run([[0.1 => busy, 0.2 => busy]]; dt=0.3).now == 1
    end

    @testset "an end a few ulps past a boundary releases a waiter on it" begin
        sequences = [[0.1 => busy, 0.2 => busy], [Quantum(half, Seconds(0.3), (1 => 2,))]]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], dt=0.3)
        @test r.now == 2
        @test _ec_steps(r, 2) ≈ [0.0, 0.4] atol = _EC_EXACT
    end

    @testset "an end just short of a boundary changes the step's value by its distance" begin
        # 0.0429995 s ends half a µs before the 43rd step's end, 5e-4 of a step.
        r = _ec_run([[0.0429995 => busy]])
        @test r.now == 43
        @test all(≈(1.0; atol=5e-4), _ec_steps(r))
    end

    @testset "a Quantum cut at every call ends on its own step" begin
        # Counted down in seconds, a rounding at every call put its end a step early.
        n, dt = 2 * 10^5, 1e-3
        r = _ec_run([[n * dt => busy, 2dt => half]]; dt, steps=0)
        now = 0
        while now < n + 2
            now += next_input!(r, [1e9], (), 1, dt)
        end
        v = _ec_steps(r)
        @test v[n] == 1.0 && v[n + 1] == 0.4
    end

    @testset "a Quantum of cycles under a changing clock ends where its cycles run out" begin
        # 1e7 cycles, then half: 3 steps at 1 GHz and 3 at 0.7 GHz, in turn, served 2 steps
        # a call. Its cycles run out 0.5 / 0.7 into the 12th step.
        r = _ec_run(
            [[busy => Cycles(1e7), half => Cycles(1e9)]]; steps=0, nominal_frequency=[1e9]
        )
        for k in 0:4, F in (1e9, 0.7e9)
            left = 3
            while left > 0
                left -= next_input!(r, [F], (), min(left, 2), 1e-3)
            end
        end
        x = 0.5 / 0.7
        @test _ec_steps(r)[11:13] ≈ [1.0, x + 0.4 * (1 - x), 0.4] atol = _EC_EXACT
    end

    @testset "Quanta shorter than a µs do not push the run's end later" begin
        # 100.5 ms of 0.7 µs and 0.3 µs pieces: the run ends in the 101st step.
        r = _ec_run([repeat([0.7e-6 => busy, 0.3e-6 => half], 100_500)]; steps=200)
        @test r.now == 101
    end

    @testset "a short barrier wait holds the idle value" begin
        # A works 2 µs, then waits for B's 2.5 µs repetition: a fifth of A's time is idle.
        sequences = [
            [Quantum(busy, Seconds(2e-6), (2 => 1,))], [Quantum(half, Seconds(2.5e-6))]
        ]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=3, restart...)
        @test _ec_steps(r, 1)[2:3] ≈ [0.8, 0.8] atol = _EC_EXACT
    end

    @testset "a repetition of 0.4 of a step is served as it falls" begin
        pieces = [0.2e-3 => busy, 0.2e-3 => half]
        r = _ec_run([pieces]; steps=10, restart...)
        exact = _ec_exact([0.2e-3 => 1.0, 0.2e-3 => 0.4], 10, 1e-3)
        @test _ec_steps(r) ≈ exact atol = _EC_EXACT
    end

    @testset "a repetition far shorter than a step holds the mix of its Quanta" begin
        r = _ec_run([[2e-8 => busy, 5e-8 => half]]; steps=6, restart...)
        mean, share = (2 * 1.0 + 5 * 0.4) / 7, 7e-5
        @test all(≈(mean; atol=share), _ec_steps(r))
        # Its progress, Seconds at any clock: a step's time each step, to the same share.
        h = only(history(r))
        @test sum(h.progress) ≈ 6e-3 atol = share * 1e-3
    end

    @testset "repetitions of 1e-12 s and 1e-300 s finish, holding their mix" begin
        for d in (1e-12, 1e-300)
            r = _ec_run([[d => busy, 3d => half]]; steps=3, restart...)
            @test r.now == 3
            @test all(≈(0.55; atol=_EC_EXACT), _ec_steps(r))
        end
    end

    @testset "a repetition of no time is the limit: every end at once" begin
        @test _ec_run([[0.0 => busy]]; at_end=:restart, until=3).now == 0
    end

    @testset "until counts the ends of a short repetition" begin
        # 7e-5 of a step a repetition: the 40,000th end at 2.8 steps, the 100,001st at
        # 7.00007, 7e-5 past a boundary.
        for (n, now) in ((40_000, 3), (100_001, 8))
            r = _ec_run([[2e-8 => busy, 5e-8 => half]]; at_end=:restart, until=n)
            @test r.now == now
        end
    end

    @testset "a cut at every step changes nothing" begin
        sequences = [[2e-8 => busy, 5e-8 => half]]
        whole = _ec_run(sequences; steps=20, restart...)
        cut = _ec_run(sequences; steps=0, restart...)
        for _ in 1:20
            next_input!(cut, [1e9], (), 1, 1e-3)
        end
        @test _ec_steps(cut) ≈ _ec_steps(whole) atol = 7e-5
    end

    @testset "linked Entries repeat as one, the faster idling" begin
        r = _ec_run(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            streams=[:S => (multiclock=:link,)],
            clocks=[[1, 2]],
            F=[1e9, 0.5e9],
            nominal_frequency=[1e9, 1e9],
            steps=6,
            restart...,
        )
        mean = (30 * 1.0 + 50 * 0.4) / 80
        # A repetition takes 160 ns, at the slower clock: 1.6e-4 of a step.
        @test all(≈(mean / 2; atol=1.6e-4), _ec_steps(r, 1))
        @test all(≈(mean; atol=1.6e-4), _ec_steps(r, 2))
    end

    @testset "Entries restarting together repeat at the longest's pace" begin
        sequences = [[2e-8 => busy], [5e-8 => busy, 3e-8 => half], [1e-8 => half]]
        r = _ec_run(
            sequences;
            streams=[:A, :B, :C],
            clocks=[[1], [1], [1]],
            steps=6,
            at_end=:restart_together,
            until=:limit,
        )
        @test all(≈(2 / 8; atol=8e-5), _ec_steps(r, 1))
        @test all(≈(0.4 / 8; atol=8e-5), _ec_steps(r, 3))
    end

    @testset "a waiter faster than what it waits for repeats at that one's pace" begin
        waiter = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [waiter, [6e-8 => busy, 3e-8 => half]]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=6, restart...)
        @test all(≈(1.4 / 9; atol=9e-5), _ec_steps(r, 1))
    end

    @testset "a waiter slower than what it waits for runs at its own pace" begin
        waiter = [Quantum(busy, Seconds(8e-8), (2 => 1,)), Quantum(half, Seconds(7e-8))]
        sequences = [waiter, [2e-8 => busy, 1e-8 => half]]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=6, restart...)
        @test all(≈((8 + 7 * 0.4) / 15; atol=1.5e-4), _ec_steps(r, 1))
        @test all(≈((2 + 0.4) / 3; atol=3e-5), _ec_steps(r, 2))
    end

    @testset "an AnyOf waits for the fastest of its conditions, an AllOf for the slowest" begin
        for (condition, period) in ((AnyOf, 6), (AllOf, 9))
            first_quantum = Quantum(busy, Seconds(1e-8), (condition(2 => 1, 3 => 1),))
            waiter = [first_quantum, Quantum(half, Seconds(1e-8))]
            sequences = [waiter, [6e-8 => busy], [9e-8 => half]]
            r = _ec_run(
                sequences; streams=[:A, :B, :C], clocks=[[1], [1], [1]], steps=6, restart...
            )
            @test all(≈(1.4 / period; atol=9e-5), _ec_steps(r, 1))
        end
    end

    @testset "a long sequence waiting on a short one is served as it falls" begin
        # Its first Quantum waits once for the short one's first, 2e-8 s; after that the
        # short one is always repetitions ahead.
        long = [Quantum(busy, Seconds(2.3e-3), (2 => 1,)), Quantum(half, Seconds(1.1e-3))]
        sequences = [long, [2e-8 => busy, 1e-8 => half]]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=12, restart...)
        exact = _ec_exact([2.3e-3 => 1.0, 1.1e-3 => 0.4], 12, 1e-3; t0=2e-8)
        @test _ec_steps(r, 1) ≈ exact atol = _EC_EXACT
    end

    @testset "Entries waiting for each other raise, however short" begin
        sequences = [
            [Quantum(busy, Seconds(1e-8), (2 => 1,))],
            [Quantum(half, Seconds(1e-8), (1 => 1,))],
        ]
        @test_throws "wait for each other" _ec_run(
            sequences; streams=[:A, :B], clocks=[[1], [1]], steps=3, at_end=:restart
        )
    end

    @testset "a new clock serves a short repetition at its new pace" begin
        # 80 cycles a repetition: 4 steps at 1 GHz and at 2.5 GHz are whole repetitions, so
        # at 20 kHz the sequence starts on a step's start, a repetition then 4 steps long.
        r = _ec_run(
            [[busy => Cycles(30.0), half => Cycles(50.0)]];
            steps=0,
            nominal_frequency=[1e9],
            restart...,
        )
        for F in (1e9, 2.5e9, 2e4), _ in 1:4
            next_input!(r, [F], (), 1, 1e-3)
        end
        v = _ec_steps(r)
        @test all(≈(0.625; atol=8e-5), v[1:8])
        @test v[9:12] ≈ [1.0, 0.7, 0.4, 0.4] atol = _EC_EXACT
    end

    @testset "ends meant to coincide show no wait" begin
        # A waits for B's second end: 0.1 + 0.2 against 0.3 ms, a few ulps apart.
        sequences = [
            [0.3e-3 => busy, Quantum(busy, Seconds(0.2e-3), (2 => 2,))],
            [0.1e-3 => half, 0.2e-3 => half],
        ]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=2)
        @test only(_ec_steps(r, 1)) ≈ 0.5 atol = _EC_EXACT
    end

    @testset "a short waiter held by a long sequence keeps the long one's pace" begin
        short = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        sequences = [short, [2e-3 => busy, 1e-3 => half]]
        r = _ec_run(sequences; streams=[:A, :B], clocks=[[1], [1]], steps=9, restart...)
        # 20 ns of value in each repetition of 3 steps.
        @test all(≈(0.0; atol=2e-5), _ec_steps(r, 1))
    end

    @testset "the value does not jump where averaging starts" begin
        # Repetitions of 0.9 and 1.1 thousandths of a step: averaged, then served.
        under, over = (
            _ec_run([[T => busy, 3T => half]]; steps=4, restart...) for
            T in (0.225e-6, 0.275e-6)
        )
        @test _ec_steps(under) ≈ _ec_steps(over) atol = 2e-3
    end

    @testset "a larger averaging threshold averages a longer repetition, as exactly" begin
        # 2e-3 of a step: served at the default threshold, averaged at 1e-2.
        pieces = [0.5e-6 => busy, 1.5e-6 => half]
        served, averaged = (
            _ec_run([pieces]; steps=4, averaging_threshold=a, restart...) for
            a in (1e-3, 1e-2)
        )
        @test _ec_steps(averaged) ≈ _ec_steps(served) atol = 2e-3
    end

    @testset "a clock at 0 Hz serves no cycles, and loses none" begin
        r = _ec_run(
            [[Quantum(busy, Cycles(2e6)), Quantum(half, Seconds(1e-3))]];
            steps=0,
            nominal_frequency=[1e9],
        )
        for F in (1e9, 0.0, 0.0, 1e9, 1e9)
            next_input!(r, [F], (), 1, 1e-3)
        end
        @test _ec_steps(r)[[1, 4, 5]] ≈ [1.0, 1.0, 0.4] atol = _EC_EXACT
    end

    @testset "the run ends with the step its deciding end falls in, not its first end's" begin
        # 70 ns repetitions: the 100,000th end falls on the start of step 8, the 100,001st
        # 70 ns into it. The run was ended at that start, read from the step's first end.
        for averaging_threshold in (1e-3, 1e-12), (n, steps) in ((100_000, 7), (100_001, 8))
            r = _ec_run(
                [[2e-8 => busy, 5e-8 => half]];
                at_end=:restart,
                until=n,
                averaging_threshold,
            )
            @test r.now == steps
        end
    end
end

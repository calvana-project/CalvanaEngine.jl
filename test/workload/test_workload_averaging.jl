# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip and `_workload_power` of `test_workload.jl`, which runs first.

using CalvanaEngine.Power: CMOSActivity, combine_activities
using CalvanaEngine.Workload:
    AllOf,
    AnyOf,
    Cycles,
    Quantum,
    Seconds,
    TraceData,
    dry_run,
    history,
    next_input!,
    reset!,
    workload

@testset "the long-run average of a sequence that repeats many times a step" begin
    busy, half, quiet = CMOSActivity(1.0, 0.0, 0.0),
    CMOSActivity(0.4, 0.0, 0.0),
    CMOSActivity(0.0, 0.0, 0.0)
    dt = 1e-3
    # Each Entry's value and progress at every step of a run, the step's share of a row's.
    function per_step(run, entry, steps)
        h = only(history(run))
        values, progress = fill(NaN, steps), fill(NaN, steps)
        for r in eachindex(h.entry)
            h.entry[r] == entry || continue
            for s in h.start[r]:(min(h.start[r] + h.steps_held[r], steps) - 1)
                values[s + 1] = h.ceq[r]
                progress[s + 1] = h.progress[r] / h.steps_held[r]
            end
        end
        return values, progress
    end
    # The same run averaged, at `snap`, and with every repetition served, at a snap of 0.
    function both(w, streams, clocks; steps=6, snap=1e-3, F=[1e9], kw...)
        run(snap) =
            dry_run(w, streams, clocks; F, dt, steps, quantum_boundary_snap=snap, kw...)
        return run(snap), run(0.0)
    end
    rows(run, entry) = count(==(entry), only(history(run)).entry)

    @testset "an Entry alone holds the mix of its Quanta, by their time" begin
        trace = TraceData([[2e-8 => busy, 5e-8 => half]]; idle=quiet)
        averaged, served = both(trace, [:S], [[1]]; at_end=:restart, until=:limit)
        values, progress = per_step(averaged, 1, 6)
        mean = combine_activities((busy, half), (2e-8, 5e-8)).ceq
        @test all(≈(mean; rtol=1e-12), values[2:end])
        @test all(≈(dt; rtol=1e-12), progress[2:end])
        # Against every repetition served: within a repetition's share of a step, 7e-5.
        exact, exact_progress = per_step(served, 1, 6)
        @test maximum(abs, values .- exact) < 7e-5
        @test maximum(abs, progress .- exact_progress) < 7e-5 * dt
        # One row for the step it was found in, one holding the rest; 14 thousand a step served.
        @test only(history(averaged)).steps_held == [1, 5]
        @test rows(served, 1) == 6
    end

    @testset "a sequence shorter than a step can place never filled the step" begin
        # 1e-300 s in a step of 1 ms is 1e-297 of it, which added to any instant inside the
        # step leaves it where it was: served repetition by repetition, the step never ended.
        trace = TraceData([[1e-300 => busy, 3e-300 => half]]; idle=quiet)
        for snap in (1e-3, 0.0)
            run = dry_run(
                trace,
                [:S],
                [[1]];
                F=[1e9],
                dt,
                steps=4,
                at_end=:restart,
                until=:limit,
                quantum_boundary_snap=snap,
            )
            @test run.now == 4
            @test all(≈(0.55), only(history(run)).ceq)
        end
    end

    @testset "a snap of 0 still serves a sequence a millionth of a step long" begin
        trace = TraceData([[1e-9 => busy]]; idle=quiet)
        run = dry_run(
            trace,
            [:S],
            [[1]];
            F=[1e9],
            dt,
            steps=2,
            at_end=:restart,
            until=3,
            quantum_boundary_snap=0.0,
        )
        # Its third end, 3e-6 into the first step: served, the run ends with that step.
        @test run.now == 1 && only(history(run)).steps_held == [1]
    end

    @testset "the end `until` asks for falls in the step its time comes in" begin
        trace = TraceData([[2e-8 => busy, 5e-8 => half]]; idle=quiet)
        for n in (3, 40_000, 100_000, 100_001)
            averaged, served = both(trace, [:S], [[1]]; steps=40, at_end=:restart, until=n)
            # 7e-5 of a step a repetition: the 100 000th ends on the boundary of step 7.
            @test averaged.now == ceil(Int, n * 7e-5 - 1e-9)
            # Served, the sum of 100 000 repetitions lands an ulp past that boundary.
            n == 100_000 || @test served.now == averaged.now
        end
    end

    @testset "a row names the repetition it starts in" begin
        trace = TraceData([[2.5e-7 => busy]]; idle=quiet)
        run = dry_run(
            trace, [:S], [[1]]; F=[1e9], dt, steps=5, at_end=:restart, until=:limit
        )
        h = only(history(run))
        # 4000 repetitions a step: the second row starts at step 1, in the 4001st.
        @test h.start == [0, 1] && h.repetition[2] == 4001
    end

    @testset "linked Entries repeat as one, the faster idling" begin
        trace = TraceData([[busy => Cycles(30.0), half => Cycles(50.0)]]; idle=quiet)
        averaged, served = both(
            trace,
            [:S => (multiclock=:link,)],
            [[1, 2]];
            F=[1e9, 0.5e9],
            at_end=:restart,
            until=:limit,
            nominal_frequency=[1e9, 1e9],
        )
        mean = combine_activities((busy, half), (30, 50)).ceq
        fast, _ = per_step(averaged, 1, 6)
        slow, _ = per_step(averaged, 2, 6)
        # The Entry at 1 GHz runs half the time of the one at 0.5 GHz, and idles the rest.
        @test all(≈(mean / 2; rtol=1e-9), fast[2:end])
        @test all(≈(mean; rtol=1e-9), slow[2:end])
        for entry in 1:2
            exact, _ = per_step(served, entry, 6)
            @test maximum(abs, per_step(averaged, entry, 6)[1][2:end] .- exact[2:end]) <
                1.6e-4
        end
    end

    @testset "Entries that start again together repeat at the longest's pace" begin
        trace = TraceData(
            [[2e-8 => busy], [5e-8 => busy, 3e-8 => half], [1e-8 => half]]; idle=quiet
        )
        averaged, served = both(
            trace, [:A, :B, :C], [[1], [1], [1]]; at_end=:restart_together, until=:limit
        )
        @test per_step(averaged, 1, 6)[1][2:end] ≈ fill(2 / 8, 5)
        @test per_step(averaged, 3, 6)[1][2:end] ≈ fill(0.4 / 8, 5)
        for entry in 1:3
            exact, _ = per_step(served, entry, 6)
            @test maximum(abs, per_step(averaged, entry, 6)[1][2:end] .- exact[2:end]) <
                8e-5
        end
    end

    @testset "a waiter faster than what it waits for repeats at that one's pace" begin
        waiter = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        trace = TraceData([waiter, [6e-8 => busy, 3e-8 => half]]; idle=quiet)
        averaged, served = both(trace, [:A, :B], [[1], [1]]; at_end=:restart, until=:limit)
        # 2e-8 s of its own every 9e-8 s of the other's.
        @test per_step(averaged, 1, 6)[1][2:end] ≈ fill(1.4 / 9, 5)
        exact, _ = per_step(served, 1, 6)
        @test maximum(abs, per_step(averaged, 1, 6)[1][2:end] .- exact[2:end]) < 9e-5
    end

    @testset "a waiter slower than what it waits for repeats at its own" begin
        waiter = [Quantum(busy, Seconds(8e-8), (2 => 1,)), Quantum(half, Seconds(7e-8))]
        trace = TraceData([waiter, [2e-8 => busy, 1e-8 => half]]; idle=quiet)
        averaged, served = both(trace, [:A, :B], [[1], [1]]; at_end=:restart, until=:limit)
        for entry in 1:2
            exact, _ = per_step(served, entry, 6)
            @test maximum(abs, per_step(averaged, entry, 6)[1][2:end] .- exact[2:end]) <
                1.5e-4
        end
    end

    @testset "an AnyOf waits for the fastest of its conditions, an AllOf for the slowest" begin
        for (condition, period) in ((AnyOf, 6), (AllOf, 9))
            waiter = [
                Quantum(busy, Seconds(1e-8), (condition(2 => 1, 3 => 1),)),
                Quantum(half, Seconds(1e-8)),
            ]
            trace = TraceData([waiter, [6e-8 => busy], [9e-8 => half]]; idle=quiet)
            averaged, _ = both(
                trace, [:A, :B, :C], [[1], [1], [1]]; at_end=:restart, until=:limit
            )
            @test per_step(averaged, 1, 6)[1][2:end] ≈ fill(1.4 / period, 5)
        end
    end

    @testset "beside a long sequence, only the short one is averaged" begin
        long = [Quantum(busy, Seconds(2.3e-3), (2 => 1,)), Quantum(half, Seconds(1.1e-3))]
        trace = TraceData([long, [2e-8 => busy, 1e-8 => half]]; idle=quiet)
        averaged, served = both(
            trace, [:A, :B], [[1], [1]]; steps=12, at_end=:restart, until=:limit
        )
        # The long Entry is served as before, its barrier on the averaged one holding.
        @test per_step(averaged, 1, 12)[1] ≈ per_step(served, 1, 12)[1] atol = 1e-4
        @test rows(averaged, 2) == 2
        # A short waiter held to a long sequence's pace is not short, and is served.
        short = [Quantum(busy, Seconds(1e-8), (2 => 1,)), Quantum(half, Seconds(1e-8))]
        trace = TraceData([short, [2.3e-3 => busy, 1.1e-3 => half]]; idle=quiet)
        averaged, served = both(
            trace, [:A, :B], [[1], [1]]; steps=12, at_end=:restart, until=:limit
        )
        @test per_step(averaged, 1, 12)[1] ≈ per_step(served, 1, 12)[1] atol = 1e-4
    end

    @testset "Entries waiting for each other still raise, short as they are" begin
        trace = TraceData(
            [
                [Quantum(busy, Seconds(1e-8), (2 => 1,))],
                [Quantum(half, Seconds(1e-8), (1 => 1,))],
            ];
            idle=quiet,
        )
        @test_throws "wait for each other" dry_run(
            trace, [:A, :B], [[1], [1]]; F=[1e9], dt, steps=3, at_end=:restart
        )
    end

    @testset "a new frequency has it served again, and averaged again where still short" begin
        trace = TraceData([[busy => Cycles(30.0), half => Cycles(50.0)]]; idle=quiet)
        function run(snap)
            wl = dry_run(
                trace,
                [:S],
                [[1]];
                F=[1e9],
                dt,
                steps=0,
                at_end=:restart,
                until=:limit,
                nominal_frequency=[1e9],
                quantum_boundary_snap=snap,
            )
            reset!(wl)
            # 4 steps each at 1 GHz, 2.5 GHz, and 20 kHz, where a repetition is 4 steps long.
            for F in (1e9, 2.5e9, 2e4), _ in 1:4
                next_input!(wl, [F], (), 1, dt)
            end
            return wl
        end
        averaged, served = run(1e-3), run(0.0)
        values, progress = per_step(averaged, 1, 12)
        exact, exact_progress = per_step(served, 1, 12)
        @test maximum(abs, values .- exact) < 2e-4
        @test maximum(abs, progress .- exact_progress) < 2e-4 * dt * 2.5
        # A repetition of 4 steps is served: the same but for where the short one was left.
        @test values[9:12] ≈ exact[9:12] atol = 1e-4
        @test count(==(1), only(history(averaged)).entry) == 12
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
        @test next_input!(wl, F, V, 3, dt) == 1    # served up to its second end, then held
        @test next_input!(wl, F, V, 3, dt) == 3
    end

    @testset "a rhythm too long to come evenly is taken once its mean has settled" begin
        # Five long repetitions, then a rhythm of seven, longer than the rhythm of two Entries
        # the evenness test looks for: its mean, 11/7, is taken once the mean over the first
        # half of the ends agrees with that over all of them, to within the snap.
        spacing = CalvanaEngine.Workload._spacing
        ends = cumsum(
            [0.0; fill(3.0, 5); repeat([1.0, 2.0, 1.0, 1.0, 2.0, 1.0, 3.0], 1000)]
        )
        @test isnan(spacing(ends[1:12], 2, 1e-3))
        found = findfirst(k -> !isnan(spacing(ends[1:k], 2, 1e-3)), 13:length(ends))
        @test !isnothing(found)
        @test spacing(ends[1:(12 + found)], 2, 1e-3) ≈ 11 / 7 rtol = 2e-3
    end
end

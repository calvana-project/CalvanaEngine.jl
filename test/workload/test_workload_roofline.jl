# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

include("workload_setup.jl")

using CalvanaEngine: parse_floorplan
using CalvanaEngine.Compile: compile_chip
using CalvanaEngine.Catalog: align
using CalvanaEngine.Power:
    CMOSActivity,
    RooflineActivity,
    RooflineDynamic,
    combine_activities,
    dynamic_power!,
    instantiate,
    build_power,
    power_model_library
using CalvanaEngine.Workload:
    Roofline,
    RooflineKernels,
    Seconds,
    TraceData,
    activity_values,
    as_trace,
    dry_run,
    history,
    knee,
    next_input!,
    next_quantum!,
    validate_workload_model,
    build_workload

"""
Return a roofline chip, `(; chip, catalog, models, chip_power)`, as `_workload_power` does,
its voltage and clock domains `VA`, `VB` and `CA`, `CB`, given the nominal frequencies
`nominal`: as one piece, `:unit`, the *Activity* `ACCEL` driving a block under the shipped
power model `model`; or as two, `:split`, `CORE` and `MEMORY`, codes 1 and 2, each driving a
block on its own voltage and clock domain under `model`.
"""
function _roofline_power(form, model; nominal=(2e9, 2e9))
    leaves = form === :unit ? ["ACCEL"] : ["CORE", "MEM"]
    names = form === :unit ? ["ACCEL"] : ["CORE", "MEMORY"]
    blocks = join(
        "  - {block: $(leaf), voltage_domain: V$(c), clock_domain: C$(c), power_model: " *
        "$(model), activity: $(name)}\n" for (leaf, name, c) in zip(leaves, names, "AB")
    )
    description =
        "vocabulary:\n" *
        "  voltage_domains: [VA, VB]\n" *
        "  clock_domains: [CA, CB]\n" *
        "  power_models: [default, roofline]\n" *
        "  activities: [$(join(names, ", "))]\n" *
        "materials:\n" *
        "  silicon: {conductivity: 150, density: 2330, specific_heat: 700}\n" *
        "  air: {conductivity: 1000, density: .inf, specific_heat: .inf}\n" *
        "stack:\n" *
        "  - {layer: DIE, material: silicon, thickness: 0.7, datum: true}\n" *
        "  - {layer: AMBIENT, material: air, thickness: 1, on: DIE}\n" *
        "clock_domains: {CA: {nominal: $(nominal[1])}, CB: {nominal: $(nominal[2])}}\n" *
        "tree:\n" *
        blocks
    width = 10length(leaves)
    floorplan =
        "floorplan:\n" *
        "  - {layer: AMBIENT, extent: [0, 0, $(width), 10]}\n" *
        "  - layer: DIE\n" *
        "    extent: [0, 0, $(width), 10]\n" *
        "    contains:\n" *
        join(
            "      - {path: /$(leaf), footprint: [$(10(i - 1)), 0, $(10i), 10]}\n" for
            (i, leaf) in enumerate(leaves)
        )
    (; chip, catalog) = compile_chip(parse_config(description), parse_floorplan(floorplan))
    models = align(catalog, PowerModelType, power_model_library())
    return (; chip, catalog, models, chip_power=build_power(chip, models))
end

@testset "the roofline" begin
    # Four operations a cycle and 10 GB/s. The kernel, 4e6 operations over 8e6 bytes, has its
    # knee at 1.25 GHz: 1e6 cycles on the compute side, 0.8 ms on memory.
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    kernel = (ops=4e6, bytes=8e6, value=busy, compute=busy, memory=busy)
    chip = (; per_cycle=4, bandwidth=10e9)
    piece = RooflineKernels([kernel]; chip..., idle=quiet)
    parts = RooflineKernels([kernel]; chip..., form=:split, idle=quiet)
    # A run alone, with no chip: as one piece on one clock, or apart, memory on a clock of its
    # own at 1 GHz; the nominal frequency 2 GHz.
    function alone(w, F; dt=1e-5)
        return dry_run(w, [1], [[1]]; F=[F], dt, steps=10^4, nominal_frequency=[2e9])
    end
    function apart(w, F; dt=1e-5)
        return dry_run(
            w, [1, 2], [[1], [2]]; F=[F, 1e9], dt, steps=10^4, nominal_frequency=[2e9, 1e9]
        )
    end
    rows(run) = only(history(run))
    ran(run) = (h=rows(run); sum(h.steps_held[h.entry .== 1]))

    @testset "a kernel lasts its time by the clock below the knee, by memory above it" begin
        for (F, seconds) in
            ((0.5e9, 2e-3), (1e9, 1e-3), (1.25e9, 8e-4), (2e9, 8e-4), (4e9, 8e-4))
            @test ran(alone(piece, F)) == round(Int, seconds / 1e-5)
            @test ran(apart(parts, F)) == round(Int, seconds / 1e-5)
        end
        @test knee(Roofline(4e6, 4, 5e9)) == 1.25e9
        @test knee(Roofline(4e6, 4, Inf)) == Inf
    end

    @testset "a kernel cut by a call whose frequency crosses the knee is retimed by piece" begin
        roof = _roofline_power(:unit, "default")
        # 3 steps of 0.1 ms at 1 GHz serve 1.2e6 operations; the other 2.8e6 at 4 GHz, bound
        # by memory at 5e9 a second, take 0.56 ms: the kernel ends 0.6 into step 8. The other
        # way, 3 steps at 4 GHz serve 1.5e6, and the other 2.5e6 at 0.5 GHz take 1.25 ms: it
        # ends 0.5 into step 15.
        for (first_F, then_F, at, share) in ((1e9, 4e9, 8, 0.6), (4e9, 0.5e9, 15, 0.5))
            wl_manager = _workload_on(roof, [piece => [:ACCEL]])
            @test next_input!(wl_manager, [first_F, 1e9], [0.8, 0.8], 3, 1e-4) == 3
            while next_input!(wl_manager, [then_F, 1e9], [0.8, 0.8], 100, 1e-4) > 0
            end
            h = only(history(wl_manager))
            r = findfirst(eachindex(h.start)) do r
                return h.start[r] <= at < h.start[r] + h.steps_held[r]
            end
            @test h.ceq[r] ≈ share * busy.ceq + (1 - share) * quiet.ceq rtol = 1e-12
        end
    end

    @testset "a kernel's progress is its time at the nominal frequency, at any frequency" begin
        # At the nominal 2 GHz the kernel is bound by memory: 0.8 ms, whatever it runs at.
        for F in (0.5e9, 1e9, 4e9)
            @test sum(rows(alone(piece, F)).progress) ≈ 8e-4 rtol = 1e-12
        end
    end

    @testset "the model sets a RooflineActivity's knee to its kernel's, and holds another" begin
        value = RooflineActivity(; ceq=1e-9, knee=7.0)
        w = RooflineKernels(
            [(ops=4e6, bytes=8e6, value), (ops=4e6, bytes=0.0, value)]; chip...
        )
        setup = (; nsequences=1, sequence=[1], seed=UInt64(0))
        replay = instantiate(w, setup)
        first_q, second_q = next_quantum!(replay, 1), next_quantum!(replay, 1)
        @test first_q.value.knee == 1.25e9 && first_q.requirement == Roofline(4e6, 4, 5e9)
        @test second_q.value.knee == Inf && second_q.requirement.ceiling == Inf
        @test next_quantum!(instantiate(piece, setup), 1).value === busy
        @test TraceData(w) === w.trace
    end

    @testset "a copy, no operations over some bytes, lasts its bytes' time, not 0 / 0" begin
        # 8e6 bytes at 10 GB/s: 0.8 ms at any frequency, 0 Hz included. As a Roofline of no
        # operations its ceiling was 0, and its time 0 / 0 left NaN in the history's progress.
        value = RooflineActivity(; ceq=1e-9, transfer=0.5)
        copies = RooflineKernels(
            [(ops=0.0, bytes=8e6, value)]; chip..., idle=RooflineActivity(; ceq=0.0)
        )
        for F in (0.0, 1e9, 4e9)
            run = alone(copies, F)
            @test ran(run) == 80
            @test all(isfinite, rows(run).progress)
        end
        setup = (; nsequences=1, sequence=[1], seed=UInt64(0))
        q = next_quantum!(instantiate(copies, setup), 1)
        @test q.requirement == Seconds(8e-4) && q.value.knee == 0
    end

    @testset "with its compute and its memory apart, each side waits for the other's kernel" begin
        # At 1 GHz, a kernel bound by the clock takes 1 ms on the compute side and 0.1 on
        # memory; one bound by memory 0.25 ms on the compute side and 0.8 on memory. Each
        # lasts the longer side: 2.8 ms for three, memory waiting through the first and the
        # compute side through the third.
        # After its last kernel, a side holds its idle value as idle, not waiting.
        clock_bound = (ops=4e6, bytes=1e6, compute=busy, memory=busy)
        memory_bound = (ops=1e6, bytes=8e6, compute=busy, memory=busy)
        two = RooflineKernels(
            [clock_bound, memory_bound, clock_bound]; chip..., form=:split, idle=quiet
        )
        run = apart(two, 1e9; dt=5e-5)
        @test ran(run) == 56
        h = rows(run)
        @test all(e -> :wait in h.state[h.entry .== e], (1, 2))
    end

    @testset "two Streams reading the compute side: the memory waits for both, each for it" begin
        # Three kernels bound by the clock, the compute side read by two Streams at 1 and
        # 2 GHz: 1 ms and 0.5 ms a kernel; the memory, 0.1 ms. The memory's kernel k waits
        # for both computes' kernel k - 1, and each compute's kernel k for the memory's
        # kernel k - 1: the fast compute ends at 1.6 ms, the memory at 2.1, the slow compute
        # at 3.
        kernels = RooflineKernels(
            fill((ops=4e6, bytes=1e6, compute=busy, memory=busy), 3);
            chip...,
            form=:split,
            idle=quiet,
        )
        run = dry_run(
            kernels,
            [1 => (sequence=1,), 2 => (sequence=1,), 3 => (sequence=2,)],
            [[1], [2], [3]];
            F=[1e9, 2e9, 1e9],
            dt=5e-5,
            steps=10^4,
            nominal_frequency=[2e9, 2e9, 1e9],
        )
        h = rows(run)
        until_end(e) = sum(h.steps_held[(h.entry .== e) .& (h.state .!= :idle)])
        @test (until_end(1), until_end(2), until_end(3)) == (60, 32, 42)
        @test :wait in h.state[h.entry .== 3]
    end

    @testset "RooflineDynamic draws the clock's switching up to the knee, memory's above it" begin
        a = RooflineActivity(1e-9, 2e-10, 0.05, 0.02, 1.25e9, 0.5)
        out, V, F, values = zeros(3), fill(0.9, 3), [1e9, 1.25e9, 3e9], fill(a, 3)
        by_hand(F) =
            0.81 * (min(F, 1.25e9) * 1e-9 + (F - min(F, 1.25e9)) * 2e-10 + 0.05) +
            0.02 +
            min(F, 1.25e9) / 1.25e9 * 0.5
        @test dynamic_power!(out, RooflineDynamic(), V, F, values) ≈ by_hand.(F)
        @test (@allocated dynamic_power!(out, RooflineDynamic(), V, F, values)) == 0
        never = RooflineActivity(; ceq=1e-9, transfer=0.5)    # its knee Inf: never waits
        @test dynamic_power!(zeros(1), RooflineDynamic(), [1.0], [2e9], [never]) == [2.0]
        @test dynamic_power!(zeros(1), RooflineDynamic(), [0.9], [0.0], [a]) ≈
            [0.81 * 0.05 + 0.02]
    end

    @testset "at a knee of 0, RooflineDynamic draws memory's transfer at any frequency" begin
        # A copy's knee, 0, gave memory's share as 0 / 0, NaN, at every frequency.
        a_copy = RooflineActivity(1e-9, 2e-10, 0.05, 0.02, 0.0, 0.5)
        F = [0.0, 1e9, 3e9]
        drawn = dynamic_power!(
            zeros(3), RooflineDynamic(), fill(0.9, 3), F, fill(a_copy, 3)
        )
        @test drawn ≈ @. 0.81 * (F * 2e-10 + 0.05) + 0.02 + 0.5
        # A step mixing a copy and a kernel draws the mean of their powers, at 0 Hz too, where
        # the copy still runs and its memory still draws.
        kernel_value = RooflineActivity(1e-9, 2e-10, 0.05, 0.02, 1.25e9, 0.5)
        for f in (2e9, 0.0)
            P(x) = only(dynamic_power!(zeros(1), RooflineDynamic(), [0.8], [f], [x]))
            mixed = combine_activities((kernel_value, a_copy), (1, 1), f)
            @test P(mixed) ≈ (P(kernel_value) + P(a_copy)) / 2
        end
    end

    @testset "a step that mixes kernels of two knees draws the mean of their powers" begin
        # At 2 GHz, half a step each: one bound by the clock, its knee at 1e11 Hz; one bound
        # by memory, its knee at 0.625 GHz. Combined field by field instead, the step would
        # switch at the whole clock.
        value = RooflineActivity(;
            ceq=1e-9, ceq_wait=1e-10, coff=0.05, pact=0.02, transfer=0.5
        )
        w = RooflineKernels(
            [(ops=4e5, bytes=1e4, value), (ops=1.25e5, bytes=5e5, value)];
            chip...,
            idle=value,
        )
        roof = _roofline_power(:unit, "roofline")
        wl_manager = _workload_on(roof, [w => [:ACCEL]])
        F, V = [2e9, 1e9], [0.8, 0.8]
        @test next_input!(wl_manager, F, V, 1, 1e-4) == 1
        mixed = only(dynamic_power!(roof.chip_power, V, F, activity_values(wl_manager)))
        P(x) = only(dynamic_power!(zeros(1), RooflineDynamic(), [0.8], [2e9], [x]))
        with_knee(κ) = RooflineActivity(1e-9, 1e-10, 0.05, 0.02, κ, 0.5)
        @test mixed ≈ (P(with_knee(1e11)) + P(with_knee(0.625e9))) / 2 rtol = 1e-12
        step_value = only(only(activity_values(wl_manager)))
        @test P(combine_activities((step_value, value), (1, 0), 2e9)) ≈ mixed
    end

    @testset "both forms pass the validator, and the manager allocates nothing for them" begin
        @test validate_workload_model(piece, 1) === piece
        @test validate_workload_model(parts, 2) === parts
        # As one piece under RooflineDynamic, whose values a step combines at its frequency;
        # as two under CMOS. Kernels of 0.08 ms in steps of 0.01 ms, and of a knee above the
        # clock and one below it, so that steps mix.
        working = RooflineActivity(; ceq=1e-9, ceq_wait=1e-10, transfer=0.5)
        waiting = RooflineActivity(; ceq=0.0, pact=0.1)
        unit_kernels = repeat(
            [(ops=4e5, bytes=1e4, value=working), (ops=1.25e5, bytes=5e5, value=working)],
            500,
        )
        cases = (
            (
                :unit,
                "roofline",
                [:ACCEL],
                RooflineKernels(unit_kernels; chip..., idle=waiting),
            ),
            (
                :split,
                "default",
                [:CORE, :MEMORY],
                RooflineKernels(fill(kernel, 1000); chip..., form=:split, idle=quiet),
            ),
        )
        for (form, model, streams, many) in cases
            wl_manager = _workload_on(
                _roofline_power(form, model; nominal=(2e9, 1e9)),
                [many => [s => (at_end=:restart,) for s in streams]];
                record=false,
            )
            F, V = [2e9, 1e9], [0.8, 0.8]
            call() = next_input!(wl_manager, F, V, 100, 1e-5)
            call()
            @test all(_ -> (@allocated call()) == 0, 1:20)
        end
    end

    @testset "a run replays from its trace of Quanta as the same steps, at any frequency" begin
        three = RooflineKernels(fill(kernel, 3); chip..., form=:split, idle=quiet)
        for (w, run) in ((piece, alone), (three, apart))
            (trace,) = as_trace(run(w, 2e9; dt=1e-4))
            for F in (2e9, 1e9)
                a, b = rows(run(w, F; dt=1e-4)), rows(run(trace, F; dt=1e-4))
                @test (b.start, b.steps_held, b.state, b.ceq) ==
                    (a.start, a.steps_held, a.state, a.ceq)
            end
        end
    end

    @testset "the shipped :roofline is RooflineDynamic" begin
        @test power_model_library()[:roofline].dynamic isa RooflineDynamic
        @test only(_roofline_power(:unit, "roofline").chip_power.models).dynamic isa
            RooflineDynamic
    end

    @testset "a form other than :unit or :split is refused, naming it" begin
        @test_throws "`:half` was given" RooflineKernels([kernel]; chip..., form=:half)
    end

    @testset "a number a roofline cannot run is refused at the builder, naming it" begin
        # In one piece, a negative bytes, per_cycle or bandwidth left the kernel no history
        # row, a NaN one threw a bare InexactError during the run, and a per_cycle or
        # bandwidth of 0 or an infinite bytes ran for ever with NaN progress; with the
        # compute and memory apart, a refusal named the amount derived, not the number given.
        for form in (:unit, :split)
            bad_chip = ((-4, 10e9), (0, 10e9), (NaN, 10e9), (4, -10e9), (4, 0), (4, Inf))
            for (per_cycle, bandwidth) in bad_chip
                @test_throws ArgumentError RooflineKernels(
                    [kernel]; per_cycle, bandwidth, form
                )
            end
            for (ops, bytes) in
                ((-4e6, 8e6), (NaN, 8e6), (Inf, 8e6), (4e6, -8e6), (4e6, Inf))
                bad = (; kernel..., ops, bytes)
                @test_throws ArgumentError RooflineKernels([kernel, bad]; chip..., form)
            end
        end
        @test_throws "`bandwidth` is finite and above 0; -1.0e10 was given" RooflineKernels(
            [kernel]; per_cycle=4, bandwidth=-10e9
        )
        @test_throws "`bytes` is finite and 0 or more; kernel 2 has -8.0e6" RooflineKernels(
            [kernel, (; kernel..., bytes=-8e6)]; chip...
        )
    end
end

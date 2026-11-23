# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power` and `_workload_on` of `workload_setup.jl`.
include("workload_setup.jl")

using CalvanaEngine.Power: CMOSActivity, RooflineActivity, instantiate
using CalvanaEngine.Workload:
    Cycles,
    RooflineKernels,
    SampleLibrary,
    ShapedGaussian,
    TraceData,
    ValueTable,
    dry_run,
    history,
    next_input!,
    next_quantum!
using Test

@testset "labels and value tables" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    table = Dict(:busy => busy, :quiet => quiet)
    run(w; F=[2e9], steps=40) =
        only(history(dry_run(w, [1], [[1]]; F, dt=1e-3, steps, nominal_frequency=[2e9])))

    @testset "a trace of labels replays as the trace of their values" begin
        labelled = TraceData(
            [Any[0.003 => :busy, 0.002 => :quiet, :busy => Cycles(4e6)]], table; idle=quiet
        )
        valued = TraceData(
            [Any[0.003 => busy, 0.002 => quiet, busy => Cycles(4e6)]]; idle=quiet
        )
        @test run(labelled) == run(valued)
        @test run(labelled; F=[1e9]) == run(valued; F=[1e9])
    end

    @testset "the same labels run on another table as its values" begin
        other = Dict(:busy => CMOSActivity(3e-9, 0.0, 0.0), :quiet => quiet)
        phases = [[0.003 => :busy, 0.002 => :quiet]]
        rows = run(TraceData(phases, other; idle=quiet))
        @test rows.ceq[1] == 3e-9
        @test rows.ceq[1] != run(TraceData(phases, table; idle=quiet)).ceq[1]
    end

    @testset "a trace keeps the values of the labels it gives, coded in the order it first gives them" begin
        trace = TraceData(
            [[0.001 => :quiet, 0.001 => :busy, 0.001 => :quiet]],
            Dict(:busy => busy, :quiet => quiet, :unused => busy),
        )
        @test trace.mapping isa ValueTable
        @test trace.mapping.values == [quiet, busy]
        @test trace.keys == [Int32[1, 2, 1]]
    end

    @testset "a label missing from the table is refused, every one named at once" begin
        @test_throws (
            "the table has no value for the labels `:copy`, `:gemm`, which the trace's " *
            "Quanta carry; it values `:busy`, `:quiet`"
        ) TraceData([[0.001 => :gemm, 0.001 => :busy, 0.001 => :copy]], table)
        @test_throws "the label `:busy`, which the trace's Quanta carry; it is empty" TraceData(
            [[0.001 => :busy]], Dict{Symbol,CMOSActivity}()
        )
    end

    @testset "labels given without a table are refused, naming the first" begin
        @test_throws (
            "Quantum 2 of sequence 1 of the trace is the label `:quiet`, and the trace is " *
            "given no table; give the table that values its labels, " *
            "`TraceData(streams, table)`"
        ) TraceData([Any[0.001 => busy, 0.001 => :quiet]])
        @test_throws "Quantum 1 of sequence 1 of the trace is the label `:busy`" TraceData([[
            0.001 => :busy
        ]])
    end

    @testset "a value given beside a table is refused: a trace holds labels or values" begin
        @test_throws (
            "Quantum 2 of sequence 1 of the trace is a CMOSActivity, and a trace given a " *
            "table holds labels only"
        ) TraceData([Any[0.001 => :busy, 0.001 => quiet]], table)
    end

    @testset "a table whose values are of no one concrete type is refused" begin
        @test_throws "the trace's values are of the type Any, which is not concrete" TraceData(
            [[0.001 => :busy]], Dict{Symbol,Any}(:busy => busy)
        )
    end

    @testset "a trace of labels allocates nothing in the run" begin
        fixture = _workload_power()
        trace = TraceData(
            [repeat([0.0015 => :busy, 0.0004 => :quiet], 1000) for _ in 1:2],
            table;
            idle=quiet,
        )
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
        )
        F, V = [2e9, 1e9], [0.8, 0.9]
        call() = next_input!(wl_manager, F, V, 100, 1e-3)
        call()
        @test all(_ -> (@allocated call()) == 0, 1:20)
    end

    @testset "a library of labels draws as the library of their values" begin
        sample(value, mean) = (
            value=value,
            cycles=ShapedGaussian(; mean, bound=mean / 2, tightness=0.5),
            weight=ShapedGaussian(; mean=1.0, bound=0.5, tightness=0.5),
        )
        given = (; mix=[1 => 0.7, 2 => 0.3], length=12, idle=quiet, seed=7)
        labelled = SampleLibrary([sample(:busy, 2e6), sample(:quiet, 1e6)], table; given...)
        valued = SampleLibrary([sample(busy, 2e6), sample(quiet, 1e6)]; given...)
        @test run(labelled) == run(valued)
    end

    @testset "a library refuses labels without a table, values with one, and unvalued labels" begin
        draw = ShapedGaussian(; mean=1e6, bound=5e5, tightness=0.5)
        @test_throws (
            "sample 2's `value` is the label `:quiet`, and the library is given no table"
        ) SampleLibrary([
            (value=busy, cycles=draw, weight=1.0), (value=:quiet, cycles=draw, weight=1.0)
        ])
        @test_throws (
            "sample 1's `value` is a CMOSActivity, and a workload given a table holds " *
            "labels only"
        ) SampleLibrary([(value=busy, cycles=draw, weight=1.0)], table)
        @test_throws "the table has no value for the label `:copy`, which the samples carry" SampleLibrary(
            [(value=:copy, cycles=draw, weight=1.0)], table
        )
    end

    @testset "kernels of labels run as the kernels of their values, each with its knee" begin
        compute = RooflineActivity(; ceq=1e-9)
        roofline = Dict(:compute => compute, :wait => RooflineActivity(; ceq=0.0))
        chip = (; per_cycle=4, bandwidth=10e9, idle=roofline[:wait])
        kernels(v) = [(ops=4e6, bytes=8e6, value=v), (ops=8e6, bytes=2e6, value=v)]
        labelled = RooflineKernels(kernels(:compute), roofline; chip...)
        valued = RooflineKernels(kernels(compute); chip...)
        @test TraceData(labelled).keys == TraceData(valued).keys
        @test TraceData(labelled).keys[1][1].knee != TraceData(labelled).keys[1][2].knee
        split(c, m) = [(ops=4e6, bytes=8e6, compute=c, memory=m)]
        @test TraceData(
            RooflineKernels(split(:compute, :wait), roofline; form=:split, chip...)
        ).keys == TraceData(
            RooflineKernels(split(compute, roofline[:wait]); form=:split, chip...)
        ).keys
    end

    @testset "kernels refuse labels without a table, values with one, and unvalued labels" begin
        chip = (; per_cycle=4, bandwidth=10e9)
        @test_throws "kernel 1's `value` is the label `:busy`, and the roofline is given no table" RooflineKernels(
            [(ops=4e6, bytes=8e6, value=:busy)]; chip...
        )
        @test_throws "kernel 1's `compute` is a CMOSActivity" RooflineKernels(
            [(ops=4e6, bytes=8e6, compute=busy, memory=:quiet)], table; form=:split, chip...
        )
        @test_throws "the table has no value for the label `:copy`, which the kernels carry" RooflineKernels(
            [(ops=4e6, bytes=8e6, compute=:busy, memory=:copy)], table; form=:split, chip...
        )
        @test_throws "a roofline's form is `:unit` or `:split`; `:bad` was given" RooflineKernels(
            [(ops=4e6, bytes=8e6, value=:busy)], table; form=:bad, chip...
        )
    end
end

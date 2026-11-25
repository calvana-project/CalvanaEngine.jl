# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power`, `_Switch` and `_dry_run_on` of `workload_setup.jl`.
include("workload_setup.jl")

using CalvanaEngine.Power: CMOSActivity, NoDynamic, RooflineActivity, RooflineDynamic
using CalvanaEngine.Workload:
    Cycles,
    Roofline,
    RooflineKernels,
    SampleLibrary,
    ShapedGaussian,
    TraceData,
    dry_run,
    history,
    load_scenario
using Test

"""Write each `name => text` of `files` under a new temporary folder, and return the folder."""
function _study(files...)
    folder = mktempdir()
    for (name, text) in files
        path = joinpath(folder, name)
        mkpath(dirname(path))
        write(path, text)
    end
    return folder
end

const _TABLE =
    "values:\n  BUSY: {ceq: 1.0e-9}\n  QUIET: {ceq: 1.0e-10, pact: 0.1}\n" *
    "  READ: {ceq: 3.0e-10}\n"

@testset "a scenario's workloads, built for a chip" begin
    fixture = _workload_power()
    (; chip, catalog, models) = fixture
    busy, quiet, read = CMOSActivity(1e-9, 0, 0),
    CMOSActivity(1e-10, 0, 0.1),
    CMOSActivity(3e-10, 0, 0)
    table = Dict(:BUSY => busy, :QUIET => quiet, :READ => read)
    given = (; F=align(catalog, ClockDomain, (CA=2e9, CB=1e9)), dt=1e-3, steps=12)
    function run(workloads, settings)
        return only(history(dry_run(chip, models, workloads; given..., settings...)))
    end

    @testset "kernels apart, from files, run as the same kernels written in code" begin
        folder = _study(
            "scenarios/s.yaml" => """
            multiclock: duplicate
            values: ../w/v.yaml
            workloads:
              - workload: ../w/k.yaml
                activities:
                  COMPUTE: {sequence: compute, idle: QUIET}
                  MEMORY: {sequence: memory, idle: QUIET}
            """,
            "w/v.yaml" => _TABLE,
            "w/k.yaml" => "type: roofline_kernels\nparameters: {per_cycle: 4, bandwidth: 1.0e10, form: split}\ndata: k.csv\n",
            "w/k.csv" => "ops,bytes,compute,memory\n4e6,1e6,BUSY,READ\n1e6,8e6,BUSY,READ\n",
        )
        s = load_scenario(joinpath(folder, "scenarios", "s.yaml"), catalog, models)
        @test s.settings == (multiclock=:duplicate,)
        kernels = RooflineKernels(
            [
                (ops=4e6, bytes=1e6, compute=busy, memory=read),
                (ops=1e6, bytes=8e6, compute=busy, memory=read),
            ];
            per_cycle=4,
            bandwidth=1e10,
            form=:split,
        )
        code = _streams(
            fixture, [kernels => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]]
        )
        @test isequal(
            run(_streams(fixture, s.workloads), s.settings), run(code, s.settings)
        )
    end

    @testset "a trace of two named sequences, a row of both kinds read as a Roofline" begin
        folder = _study(
            "s.yaml" => """
            multiclock: duplicate
            workloads:
              - workload: t.yaml
                values: v.yaml
                activities:
                  COMPUTE: {sequence: c, idle: QUIET}
                  MEMORY: {sequence: m, idle: QUIET}
            """,
            "v.yaml" => _TABLE,
            "t.yaml" => "type: trace\ndata: {m: m.csv, c: c.csv}\n",
            "c.csv" => "seconds,cycles,label\n0.002,,BUSY\n,4e6,QUIET\n0.001,4e6,BUSY\n",
            "m.csv" => "seconds,ceq,coff,pact\n0.003,3e-10,0,0\n",
        )
        # One sequence of labels and one of values: a trace holds labels or values, not both.
        @test_throws "writes labels in some data files and values in others" load_scenario(
            joinpath(folder, "s.yaml"), catalog, models
        )
        write(joinpath(folder, "m.csv"), "seconds,label\n0.003,READ\n")
        s = load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        trace = TraceData(
            [
                Any[
                    0.002 => :BUSY, :QUIET => Cycles(4e6), :BUSY => Roofline(4e6, 1.0, 4e9)
                ],
                [0.003 => :READ],
            ],
            table,
        )
        code = _streams(
            fixture, [trace => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]]
        )
        @test isequal(
            run(_streams(fixture, s.workloads), s.settings), run(code, s.settings)
        )
    end

    @testset "a library draws as one built in code with the item's seed" begin
        folder = _study(
            "s.yaml" => """
            values: v.yaml
            workloads:
              - workload: l.yaml
                seed: 7
                activities:
                  MEMORY: {idle: QUIET}
            """,
            "v.yaml" => _TABLE,
            "l.yaml" => "type: sample_library\nparameters: {mix: [[1, 0.7], [2, 0.3]]}\ndata: d.yaml\n",
            "d.yaml" => """
            - {label: BUSY, cycles: {type: shaped_gaussian, mean: 2.0e6, bound: 1.0e6, tightness: 0.5}, weight: 1.0}
            - {label: QUIET, seconds: 1.0e-3, weight: 3}
            """,
        )
        s = load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        library = SampleLibrary(
            [
                (
                    value=:BUSY,
                    cycles=ShapedGaussian(; mean=2e6, bound=1e6, tightness=0.5),
                    weight=1.0,
                ),
                (value=:QUIET, seconds=1e-3, weight=3),
            ],
            table;
            mix=[1 => 0.7, 2 => 0.3],
            seed=7,
        )
        code = _streams(fixture, [library => [:MEMORY => (idle=quiet,)]])
        @test isequal(
            run(_streams(fixture, s.workloads), s.settings), run(code, s.settings)
        )
    end

    @testset "an Activity the chip lacks, and a seed on a trace, are warned about" begin
        folder = _study(
            "s.yaml" => """
            values: v.yaml
            workloads:
              - workload: t.yaml
                seed: 3
                activities:
                  MEMORY: {idle: QUIET}
                  GPU: {idle: QUIET}
            """,
            "v.yaml" => _TABLE,
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "t.csv" => "seconds,label\n0.002,BUSY\n",
        )
        s = @test_logs (:warn, r"feeds `GPU`, which the chip does not declare") (
            :warn, r"is a trace, which draws nothing; its `seed:` is ignored"
        ) load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        @test length(s.workloads) == 1
    end

    @testset "what a scenario's files get wrong is refused, naming the file" begin
        folder = _study(
            "v.yaml" => _TABLE,
            "bad.yaml" => "values: {BUSY: {ceq: 1.0e-9, cap: 2}}\n",
            "x.yaml" => "type: traces\ndata: t.csv\n",
            "p.yaml" => "type: trace\nparameters: {speed: 2}\ndata: t.csv\n",
            "t.csv" => "seconds,label\n0.002,BUSY\n",
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "two.yaml" => "type: trace\ndata: {a: t.csv, b: t.csv}\n",
            "l.yaml" => "type: sample_library\ndata: d.yaml\n",
            "d.yaml" => "- {label: BUSY, seconds: 1.0e-3, weight: 1}\n",
            "k.yaml" => "type: roofline_kernels\nparameters: {per_cycle: 4, bandwidth: 1.0e10, form: split}\ndata: k.csv\n",
            "k.csv" => "ops,bytes,compute,memory\n4e6,1e6,BUSY,READ\n",
        )
        function scenario(item; values="v.yaml")
            write(
                joinpath(folder, "s.yaml"), "values: $(values)\nworkloads:\n  - $(item)\n"
            )
            return load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        end
        @test_throws "is of the kind `traces`, which is not a workload kind; the kinds are " *
            "`trace`, `roofline_kernels`, `sample_library`" scenario(
            "{workload: x.yaml, activities: {MEMORY: }}"
        )
        @test_throws "trace takes no parameter `speed`" scenario(
            "{workload: p.yaml, activities: {MEMORY: }}"
        )
        @test_throws "names no `sequence:`, and its workload has several: `a`, `b`" scenario(
            "{workload: two.yaml, activities: {MEMORY: }}"
        )
        @test_throws "names the sequence `c`, which its workload lacks; it has `a`, `b`" scenario(
            "{workload: two.yaml, activities: {MEMORY: {sequence: c}}}"
        )
        @test_throws "a library draws a sequence of its own for each Activity" scenario(
            "{workload: l.yaml, activities: {MEMORY: {sequence: a}}}"
        )
        @test_throws "feeds no Activity from its kernels' `memory` side" scenario(
            "{workload: k.yaml, activities: {MEMORY: {sequence: compute}}}"
        )
        @test_throws "gives `cap`, which a CMOSActivity does not have" scenario(
            "{workload: t.yaml, activities: {MEMORY: }}"; values="bad.yaml"
        )
        write(
            joinpath(folder, "s.yaml"),
            "workloads:\n  - {workload: t.yaml, activities: {MEMORY: }}\n",
        )
        @test_throws "writes labels, and neither the item nor the scenario names a `values:`" load_scenario(
            joinpath(folder, "s.yaml"), catalog, models
        )
    end

    @testset "an item's own table wins; a trace of values; kernels as one piece" begin
        folder = _study(
            "s.yaml" => """
            values: v.yaml
            workloads:
              - workload: t.yaml
                values: own.yaml
                activities:
                  MEMORY: {idle: QUIET}
              - workload: d.yaml
                activities:
                  COMPUTE: {multiclock: duplicate}
              - workload: k.yaml
                seed: 5
                activities:
                  COMPUTE: {idle: QUIET}
            """,
            "v.yaml" => _TABLE,
            "own.yaml" => "values: {BUSY: {ceq: 5.0e-9}, QUIET: {ceq: 0}}\n",
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "t.csv" => "seconds,label\n0.002,BUSY\n",
            "d.yaml" => "type: trace\ndata: d.csv\n",
            "d.csv" => "seconds,ceq,pact\n0.002,1.0e-9,0.1\n",
            "k.yaml" => "type: roofline_kernels\nparameters: {per_cycle: 4, bandwidth: 1.0e10}\ndata: k.csv\n",
            "k.csv" => "ops,bytes,label\n4e6,1e6,BUSY\n",
        )
        # COMPUTE fed twice is for `align` to refuse; each item is checked alone here.
        s = @test_logs (:warn, r"which draws nothing; its `seed:` is ignored") load_scenario(
            joinpath(folder, "s.yaml"), catalog, models
        )
        (trace, values, kernels) = first.(s.workloads)
        @test trace isa TraceData && trace.mapping.values == [CMOSActivity(5e-9, 0, 0)]
        @test values isa TraceData && only(only(values.keys)) == CMOSActivity(1e-9, 0, 0.1)
        @test kernels isa RooflineKernels
        @test last(s.workloads[1]) == [:MEMORY => (sequence=1, idle=CMOSActivity(0, 0, 0))]
    end

    @testset "an idle value written as its fields needs no value table" begin
        # `idle:` took only a Label, so a trace of values needed a table to name its idle value.
        folder = _study(
            "s.yaml" => """
            workloads:
              - workload: d.yaml
                activities:
                  MEMORY: {idle: {pact: 0.1, ceq: 1.0e-10}}
            """,
            "d.yaml" => "type: trace\ndata: d.csv\n",
            "d.csv" => "seconds,ceq,pact\n0.002,1.0e-9,0.1\n",
            "mix.yaml" => """
            values: v.yaml
            workloads:
              - workload: d.yaml
                activities:
                  COMPUTE: {idle: QUIET}
                  MEMORY: {idle: {ceq: 1.0e-10, pact: 0.1}}
            """,
            "v.yaml" => _TABLE,
            "word.yaml" => """
            workloads:
              - workload: d.yaml
                activities:
                  MEMORY: {idle: QUIET}
            """,
        )
        s = load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        @test last(only(s.workloads)) == [:MEMORY => (sequence=1, idle=quiet)]
        # The form is chosen for each Activity: a Label under a table, and fields beside it.
        mixed = load_scenario(joinpath(folder, "mix.yaml"), catalog, models)
        @test last(only(mixed.workloads)) ==
            [:COMPUTE => (sequence=1, idle=quiet), :MEMORY => (sequence=1, idle=quiet)]
        @test_throws "neither the item nor the scenario names a `values:` table" load_scenario(
            joinpath(folder, "word.yaml"), catalog, models
        )
    end

    @testset "an idle value written as fields is built as the type its Activity's models read" begin
        # The chip's three models made `RooflineDynamic`: the item's type is a RooflineActivity.
        document = replace(_WORKLOAD_CHIP, "power_model: cmos" => "power_model: lite")
        roofline = _workload_power(RooflineDynamic(); document)
        folder = _study(
            "s.yaml" => """
            workloads:
              - workload: d.yaml
                activities:
                  MEMORY: {idle: {ceq: 1.0e-10, knee: 5.0e9}}
            """,
            "d.yaml" => "type: trace\ndata: d.csv\n",
            "d.csv" => "seconds,ceq\n0.002,1.0e-9\n",
        )
        s = load_scenario(joinpath(folder, "s.yaml"), roofline.catalog, roofline.models)
        @test last(only(s.workloads)) ==
            [:MEMORY => (sequence=1, idle=RooflineActivity(; ceq=1e-10, knee=5e9))]
    end

    @testset "an item feeding Activities that drive no dynamic power is left out" begin
        # CORE_0 put under the second model, made NoDynamic: MEMORY then drives no power.
        document = replace(
            _WORKLOAD_CHIP,
            r"(block: CORE_0\n(?:.*\n){2}\s*)power_model: cmos" => s"\1power_model: lite",
        )
        dark = _workload_power(NoDynamic(); document)
        folder = _study(
            "s.yaml" => "workloads:\n  - {workload: t.yaml, activities: {MEMORY: }}\n",
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "t.csv" => "seconds\n0.002\n",
        )
        s = @test_logs (:warn, r"drive no dynamic power") load_scenario(
            joinpath(folder, "s.yaml"), dark.catalog, dark.models
        )
        @test isempty(s.workloads)
    end

    @testset "more of what a scenario's files get wrong, each refused naming the file" begin
        folder = _study(
            "v.yaml" => _TABLE,
            "nopact.yaml" => "values: {BUSY: {pact: 1}}\n",
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "t.csv" => "seconds,label\n0.002,NOPE\n",
            "n.yaml" => "type: trace\ndata: n.csv\n",
            "n.csv" => "seconds,cycles,label\n,,BUSY\n",
            "x.yaml" => "type: trace\ndata: x.yaml.d/s.yaml\n",
            "x.yaml.d/s.yaml" => "- {label: BUSY, seconds: 1, weight: 1}\n",
            "l.yaml" => "type: sample_library\nparameters: {mix: 1}\ndata: d.yaml\n",
            "g.yaml" => "type: sample_library\ndata: g2.yaml\n",
            "g2.yaml" => "- {label: BUSY, seconds: {type: gaussian, mean: 1}, weight: 1}\n",
            "h.yaml" => "type: sample_library\ndata: h2.yaml\n",
            "h2.yaml" => "- {label: BUSY, seconds: {type: shaped_gaussian, mean: 1}, weight: 1}\n",
            "d.yaml" => "- {label: BUSY, seconds: 1.0e-3, weight: 1}\n",
            "e.yaml" => "type: roofline_kernels\nparameters: {per_cycle: 4, bandwidth: 1.0e10}\ndata: e.csv\n",
            "e.csv" => "ops,bytes,label\n",
            "ok.yaml" => "type: trace\ndata: ok.csv\n",
            "ok.csv" => "seconds,label\n0.002,BUSY\n",
            "b.yaml" => "type: trace\ndata: b.csv\n",
            "b.csv" => "seconds,cycles,label\n-1,4e6,BUSY\n",
        )
        function scenario(item; values="v.yaml")
            write(
                joinpath(folder, "s.yaml"), "values: $(values)\nworkloads:\n  - $(item)\n"
            )
            return load_scenario(joinpath(folder, "s.yaml"), catalog, models)
        end
        @test_throws r"\(`.*t.yaml`\) writes the label `:NOPE`, which its table does not value" scenario(
            "{workload: t.yaml, activities: {MEMORY: }}"
        )
        @test_throws "gives no `ceq`, which a CMOSActivity needs" scenario(
            "{workload: ok.yaml, activities: {MEMORY: }}"; values="nopact.yaml"
        )
        @test_throws "asks for neither `seconds` nor `cycles`" scenario(
            "{workload: n.yaml, activities: {MEMORY: }}"
        )
        @test_throws "asks for -1.0 `seconds`; an amount is 0 or more" scenario(
            "{workload: b.yaml, activities: {MEMORY: }}"
        )
        @test_throws "holds samples; a trace's data is a CSV file" scenario(
            "{workload: x.yaml, activities: {MEMORY: }}"
        )
        @test_throws "`mix` is a list of `[count, probability]`" scenario(
            "{workload: l.yaml, activities: {MEMORY: }}"
        )
        @test_throws "is of the distribution `gaussian`; the distributions are " *
            "`shaped_gaussian`" scenario("{workload: g.yaml, activities: {MEMORY: }}")
        @test_throws "the distribution `shaped_gaussian` cannot be built from `mean`" scenario(
            "{workload: h.yaml, activities: {MEMORY: }}"
        )
        @test_throws "holds no kernel" scenario(
            "{workload: e.yaml, activities: {MEMORY: }}"
        )
        @test_throws "and its workload has none to name: its one sequence feeds every Activity" scenario(
            "{workload: ok.yaml, activities: {MEMORY: {sequence: a}}}"
        )
        @test_throws r"writes the label `:GONE`, which its table does not value" scenario(
            "{workload: ok.yaml, activities: {MEMORY: {idle: GONE}}}"
        )
        @test_throws r"the `idle:` of the Activity `MEMORY` .* gives `speed`, which a CMOSActivity does not have" scenario(
            "{workload: ok.yaml, activities: {MEMORY: {idle: {ceq: 1.0e-10, speed: 3}}}}"
        )
        @test_throws r"the `idle:` of the Activity `MEMORY` .* gives no `ceq`, which a CMOSActivity needs" scenario(
            "{workload: ok.yaml, activities: {MEMORY: {idle: {pact: 0.1}}}}"
        )
        @test_logs (:warn, r"names no Activity; it is left out") scenario(
            "{workload: ok.yaml}"
        )
    end

    @testset "a row asking for both kinds gives its knee to a roofline value" begin
        # Labelled, the table's value takes the row's knee, as the same value written as
        # fields does: 4e6 cycles at most over 2 ms, a knee of 2 GHz.
        row = CalvanaEngine.Workload._both(:FAST, 4e6, 0.002, "a row")
        valued = only(
            CalvanaEngine.Workload._valued_rows(
                [row], Dict(:FAST => RooflineActivity(; ceq=1e-9))
            ),
        )
        @test first(valued).knee == 2e9
        fields = only(
            CalvanaEngine.Workload._plain_rows([
                CalvanaEngine.Workload._both(
                    RooflineActivity(; ceq=1e-9), 4e6, 0.002, "a row"
                ),
            ]),
        )
        @test first(fields).knee == 2e9
        # A both-row of no cycles is a phase of its seconds, not a roofline of no work.
        @test CalvanaEngine.Workload._both(:FAST, 0, 0.002, "a row") == (0.002 => :FAST)
    end

    @testset "one item feeding Activities whose models read two types is refused" begin
        switched = _workload_power(_Switch())
        folder = _study(
            "s.yaml" => "workloads:\n  - {workload: t.yaml, activities: {MEMORY: }}\n",
            "t.yaml" => "type: trace\ndata: t.csv\n",
            "t.csv" => "seconds\n0.002\n",
        )
        @test_throws r"feeds `MEMORY`, whose models read CMOSActivity and _SwitchActivity" load_scenario(
            joinpath(folder, "s.yaml"), switched.catalog, switched.models
        )
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine.Format:
    load_scenario_document,
    load_value_table_document,
    load_workload_document,
    save_workload_document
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

const _GEMM = "type: roofline_kernels\nparameters: {per_cycle: 16, form: split}\ndata: data/g.csv\n"
const _KERNELS = "ops,bytes,compute,memory\n# one kernel\n2.0e9,1.0e8,FMA,READ\n"

@testset "a scenario and its files read into plain values" begin
    @testset "a scenario: its settings as written, its paths resolved, its Activities by name" begin
        folder = _study(
            "scenarios/s.yaml" => """
            until: 3
            record: false
            values: ../w/v.yaml
            workloads:
              - workload: ../w/g.yaml
                seed: 7
                activities:
                  SM: {sequence: compute, at_end: idle, idle: SM_IDLE}
                  HBM:
            """,
            "w/g.yaml" => _GEMM,
            "w/data/g.csv" => _KERNELS,
            "w/v.yaml" => "values: {FMA: {ceq: 1.0e-9}}\n",
        )
        s = load_scenario_document(joinpath(folder, "scenarios", "s.yaml"))
        @test s.settings == (until=3, record=false)
        @test s.values == joinpath(folder, "w", "v.yaml")
        item = only(s.workloads)
        @test item.workload == joinpath(folder, "w", "g.yaml") && item.seed == 7
        @test [x.name for x in item.activities] == [:HBM, :SM]
        @test item.activities[2] ==
            (name=:SM, sequence=:compute, settings=(at_end=:idle, idle=:SM_IDLE))
        @test item.activities[1].sequence === nothing &&
            isempty(item.activities[1].settings)
    end

    @testset "the simulation: block, read into plain values, or nothing where unwritten" begin
        workloads = "workloads:\n  - workload: ../w/g.yaml\n    activities: {SM: {sequence: compute}}\n"
        files = ("w/g.yaml" => _GEMM, "w/data/g.csv" => _KERNELS)
        read(text) = load_scenario_document(
            joinpath(
                _study("scenarios/s.yaml" => text * workloads, files...),
                "scenarios",
                "s.yaml",
            ),
        )
        @test read("").simulation === nothing
        @test read("simulation:\n").simulation === nothing   # written with no value
        full = read("""
            simulation:
              dt: 1.0e-4
              duration: 1
              initial_temperature: 318.15
              F: {CLK_B: 2, CLK_A: 1.5e9}
              V: {VDD: 0.8}
              discretization: {type: zero_order_hold, mask: true, rtol: 1.0e-6}
              coupling: explicit
            """).simulation
        @test full == (
            dt=1e-4,
            duration=1.0,
            initial_temperature=318.15,
            F=(CLK_A=1.5e9, CLK_B=2.0),
            V=(VDD=0.8,),
            discretization=(type=:zero_order_hold, parameters=(mask=true, rtol=1e-6)),
            coupling=(type=:explicit, parameters=(;)),
        )
        @test full.duration isa Float64 && full.F.CLK_B isa Float64
        least = read("simulation: {dt: 1.0e-4, initial_temperature: 300}\n").simulation
        @test least.duration === least.F === least.V === nothing
        @test least.discretization === least.coupling === nothing
        @test_throws "has no `dt:`" read("simulation: {initial_temperature: 300}\n")
        @test_throws "has no `initial_temperature:`" read("simulation: {dt: 1.0e-4}\n")
        @test_throws "1 unknown key: `step`; the keys are `dt`" read(
            "simulation: {dt: 1.0e-4, initial_temperature: 300, step: 1}\n"
        )
        @test_throws "the `dt:` of the `simulation:`" read(
            "simulation: {dt: fast, initial_temperature: 300}\n"
        )
        @test_throws "the `CLK:` of the `F:`" read(
            "simulation: {dt: 1.0e-4, initial_temperature: 300, F: {CLK: true}}\n"
        )
        @test_throws "the `F:` of the `simulation:`" read(
            "simulation: {dt: 1.0e-4, initial_temperature: 300, F: 2.0e9}\n"
        )
        @test_throws "has no `type:`" read(
            "simulation: {dt: 1.0e-4, initial_temperature: 300, coupling: {theta: 0.5}}\n"
        )
    end

    @testset "an idle value is read as a Label, or as its fields sorted by name" begin
        folder = _study("w/g.yaml" => _GEMM, "w/data/g.csv" => _KERNELS)
        function read(idle)
            write(
                joinpath(folder, "s.yaml"),
                "workloads: [{workload: w/g.yaml, activities: {SM: {idle: $(idle)}}}]\n",
            )
            return only(load_scenario_document(joinpath(folder, "s.yaml")).workloads)
        end
        @test only(read("QUIET").activities).settings == (idle=:QUIET,)
        @test only(read("{pact: 0.1, ceq: 1.0e-10}").activities).settings ==
            (idle=(ceq=1.0e-10, pact=0.1),)
        @test only(read("{}").activities).settings == (idle=NamedTuple(),)
        @test_throws "must be a number" read("{ceq: fast}")
        @test_throws "not a number" read("{ceq: true}")
    end

    @testset "a scenario's wrong keys, missing files and values of the wrong kind are refused" begin
        folder = _study("w/g.yaml" => _GEMM, "w/data/g.csv" => _KERNELS)
        function read(text)
            write(joinpath(folder, "s.yaml"), text)
            return load_scenario_document(joinpath(folder, "s.yaml"))
        end
        @test_throws "has 1 unknown key: `untill`" read("untill: last\nworkloads: []\n")
        @test_throws "has no `workloads:`" read("seed: 1\n")
        @test_throws "has no `workload:`" read("workloads: [{seed: 1}]\n")
        @test_throws r"`workload: w/x.yaml` of item 1 .* names no file; looked for `.*w/x.yaml`" read(
            "workloads: [{workload: w/x.yaml}]\n"
        )
        @test_throws "the `record:` of" read("record: 1\nworkloads: []\n")
        @test_throws "must be a whole number" read("seed: 1.5\nworkloads: []\n")
        @test_throws "has 1 unknown setting: `at_ends`" read(
            "workloads: [{workload: w/g.yaml, activities: {SM: {at_ends: idle}}}]\n"
        )
    end

    @testset "a workload file reads its data files, one, or one per Sequence named" begin
        folder = _study(
            "g.yaml" => _GEMM,
            "data/g.csv" => _KERNELS,
            "t.yaml" => "type: trace\ndata: {memory: m.csv, compute: c.csv}\n",
            "c.csv" => "seconds,cycles,label\n0.002,,BUSY\n,4e6,QUIET\n0.001,2e6,BUSY\n",
            "m.csv" => "seconds,label\n",
            "l.yaml" => "type: sample_library\nparameters: {mix: [[1, 0.8], [2, 0.2]]}\ndata: s.yaml\n",
            "s.yaml" => """
            - {label: BURST, cycles: {type: shaped_gaussian, mean: 1.0e6, bound: 2.0e5, tightness: 0.5}, weight: 1}
            - {label: WAIT, seconds: 1.0e-4, weight: 3.0}
            """,
        )
        g = load_workload_document(joinpath(folder, "g.yaml"))
        @test g.type === :roofline_kernels && g.parameters == (form=:split, per_cycle=16)
        @test only(g.data).sequence === nothing
        @test only(g.data).content == (
            header=[:ops, :bytes, :compute, :memory], rows=[Any[2.0e9, 1.0e8, :FMA, :READ]]
        )
        t = load_workload_document(joinpath(folder, "t.yaml"))
        @test [d.sequence for d in t.data] == [:compute, :memory]
        @test t.data[1].content.rows == [
            Any[0.002, nothing, :BUSY], Any[nothing, 4e6, :QUIET], Any[0.001, 2e6, :BUSY]
        ]
        @test isempty(t.data[2].content.rows)
        l = load_workload_document(joinpath(folder, "l.yaml"))
        @test l.parameters.mix == [[1, 0.8], [2, 0.2]]
        @test only(l.data).content == [
            (
                label=:BURST,
                cycles=(
                    type=:shaped_gaussian, parameters=(bound=2e5, mean=1e6, tightness=0.5)
                ),
                weight=1,
            ),
            (label=:WAIT, seconds=1e-4, weight=3.0),
        ]
    end

    @testset "a data file's header, cells and extension are refused where they are wrong" begin
        folder = _study(
            "w.yaml" => "type: trace\ndata: d.csv\n",
            "x.yaml" => "type: trace\ndata: d.txt\n",
            "d.txt" => "seconds\n1\n",
            "s.yaml" => "type: sample_library\ndata: s2.yaml\n",
        )
        read(csv) = (
            write(joinpath(folder, "d.csv"), csv);
            load_workload_document(joinpath(folder, "w.yaml"))
        )
        @test_throws "row 2 of the data file" read("seconds,label\n0.1,A\nfast,B\n")
        @test_throws "has `fast` in the column `seconds`, which holds numbers" read(
            "seconds,label\n0.1,A\nfast,B\n"
        )
        @test_throws "names a column twice: `label`" read("seconds,label,label\n")
        @test_throws "has no header naming its columns" read("# nothing\n\n")
        @test_throws "is neither `.csv` nor `.yaml`" load_workload_document(
            joinpath(folder, "x.yaml")
        )
        write(joinpath(folder, "s2.yaml"), "- {label: A, seconds: fast, weight: 1}\n")
        @test_throws "must be a number or a distribution" load_workload_document(
            joinpath(folder, "s.yaml")
        )
        write(joinpath(folder, "s2.yaml"), "- {label: A, secs: 1, weight: 1}\n")
        @test_throws "has 1 unknown key: `secs`" load_workload_document(
            joinpath(folder, "s.yaml")
        )
    end

    @testset "a key written with no value is not written; until is a word or a whole number" begin
        folder = _study(
            "w/g.yaml" => _GEMM, "w/data/g.csv" => _KERNELS, "w/v.yaml" => "values: {}\n"
        )
        function read(text)
            write(joinpath(folder, "s.yaml"), text)
            return load_scenario_document(joinpath(folder, "s.yaml"))
        end
        table = joinpath(folder, "w", "v.yaml")
        item =
            "workloads: [{workload: w/g.yaml, values: $(table), " *
            "activities: {SM: {multiclock: link}}}]\n"
        s = read("until: ~\nseed:\nat_end: restart\n" * item)
        @test s.settings == (at_end=:restart,)
        @test only(s.workloads).values == table    # an absolute path, read as written
        @test only(only(s.workloads).activities).settings == (multiclock=:link,)
        @test read("until: last\n" * item).settings == (until=:last,)
        @test_throws "must be a word or a whole number, got" read("until: 1.5\n" * item)
    end

    @testset "a data: naming no file, and CSV cells once misread" begin
        folder = _study(
            "e.yaml" => "type: trace\ndata: {}\n",
            "n.yaml" => "type: trace\ndata: {a: ~}\n",
            "w.yaml" => "type: trace\ndata: d.csv\n",
        )
        @test_throws "has no `data:` naming a file" load_workload_document(
            joinpath(folder, "e.yaml")
        )
        @test_throws "the sequence `a` of the workload file" load_workload_document(
            joinpath(folder, "n.yaml")
        )
        function read(csv)
            write(joinpath(folder, "d.csv"), csv)
            return only(load_workload_document(joinpath(folder, "w.yaml")).data).content
        end
        # A label was read as a number first, losing its text: 010 became :10, 1e3 :1000.0;
        # and a # within a cell cut the rest of the line.
        @test read("seconds,label\n1,010\n2,1e3\n3,A#b\n4,\n").rows == [
            Any[1.0, Symbol("010")],
            Any[2.0, Symbol("1e3")],
            Any[3.0, Symbol("A#b")],
            Any[4.0, nothing],
        ]
        @test read("﻿seconds,label\r\n1,A\r\n").rows == [Any[1.0, :A]]
        @test_throws "row 1 of the data file" read("seconds,label\n1,A,extra\n")
        @test_throws "has more cells than its header names" read(
            "seconds,label\n1,A,extra\n"
        )
        @test_throws "column 2 of the header" read("seconds,,label\n")
    end

    @testset "a lone sample is a list of one; a value table needs its values" begin
        folder = _study(
            "l.yaml" => "type: sample_library\ndata: s.yaml\n",
            "s.yaml" => "{label: A, seconds: 1.0e-4, weight: 1}\n",
            "none.yaml" => "values:\n",
        )
        @test only(load_workload_document(joinpath(folder, "l.yaml")).data).content ==
            [(label=:A, seconds=1e-4, weight=1)]
        @test_throws "has no `values:`" load_value_table_document(
            joinpath(folder, "none.yaml")
        )
    end

    @testset "a value table: each label's fields, numbers sorted by name" begin
        folder = _study(
            "v.yaml" => "values:\n  BUSY: {pact: 0, ceq: 1.0e-9}\n  QUIET: {ceq: 1.0e-10}\n",
            "bad.yaml" => "values: {BUSY: {ceq: high}}\n",
            "none.yaml" => "type: cmos_activity\n",
        )
        @test load_value_table_document(joinpath(folder, "v.yaml")) ==
            Dict(:BUSY => (ceq=1e-9, pact=0.0), :QUIET => (ceq=1e-10,))
        @test_throws "the `ceq:` of the label `BUSY`" load_value_table_document(
            joinpath(folder, "bad.yaml")
        )
        @test_throws "has 1 unknown key: `type`" load_value_table_document(
            joinpath(folder, "none.yaml")
        )
    end

    @testset "a workload file written reads back, names YAML would misread quoted" begin
        folder = mktempdir()
        value = (
            type=:trace,
            parameters=(;),
            data=[
                (
                    sequence=Symbol("#a: b"),
                    file="data/#a: b.csv",
                    content=(
                        header=[:seconds, :label],
                        rows=[Any[0.002, :BUSY], Any[1e-300, nothing]],
                    ),
                ),
                (
                    sequence=Symbol("true"),
                    file="data/t.csv",
                    content=(header=[:cycles], rows=Any[]),
                ),
            ],
        )
        path = save_workload_document(joinpath(folder, "w.yaml"), value)
        back = load_workload_document(path)
        @test back.type === :trace && back.parameters == (;)
        @test [d.sequence for d in back.data] == [Symbol("#a: b"), Symbol("true")]
        @test back.data[1].content == value.data[1].content
        @test back.data[2].content == (header=[:cycles], rows=Vector{Any}[])
    end
end

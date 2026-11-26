# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: load_floorplan
using CalvanaEngine.Compile: compile_chip
using CalvanaEngine.Catalog: align, resolve_workload_streams
using CalvanaEngine.Power:
    CMOSActivity,
    CMOSDynamic,
    ExponentialStaticLaw,
    NoStatic,
    PowerModel,
    dynamic_power!,
    load_power_models,
    build_power,
    power_model_library
using CalvanaEngine.Workload:
    TraceData, activity_values, history, load_scenario, next_input!, build_workload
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

# A core and a memory, each running its own Activity on one clock; the core's power model is
# read from a file, the memory's is the engine's `default`.
const _CHIP = """
vocabulary:
  voltage_domains: [VDD]
  clock_domains: [CLK]
  power_models: [core, default]
  activities: [COMPUTE, MEMORY]
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  air: {conductivity: 1000, density: .inf, specific_heat: .inf}
stack:
  - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
  - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
voltage_domains: {VDD: "**"}
clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
power_models: {core: {file: models/core.yaml}}
tree:
  - {block: CORE, power_model: core, activity: COMPUTE}
  - {block: MEM, power_model: default, activity: MEMORY}
"""

const _FLOORPLAN = """
floorplan:
  - {layer: AMBIENT, extent: [0, 0, 20, 10]}
  - layer: DIE
    extent: [0, 0, 20, 10]
    contains:
      - {path: /CORE, footprint: [0, 0, 10, 10]}
      - {path: /MEM, footprint: [10, 0, 20, 10]}
"""

# The scenario feeds both Activities; `_ONE` feeds COMPUTE only.
const _BOTH = """
until: first
seed: 3
values: values.yaml
workloads:
  - workload: trace.yaml
    activities:
      COMPUTE: {idle: QUIET}
  - workload: trace.yaml
    activities:
      MEMORY: {idle: QUIET}
"""

const _ONE = """
values: values.yaml
workloads:
  - workload: trace.yaml
    activities:
      COMPUTE: {idle: QUIET}
"""

"""A study of `_CHIP`, `_FLOORPLAN` and the scenario `scenario`, with a no-leakage core."""
function _setup_study(scenario=_BOTH)
    return _study(
        "chip.yaml" => _CHIP,
        "floorplan.yaml" => _FLOORPLAN,
        "models/core.yaml" => "dynamic: {type: cmos_dynamic}\nstatic: {type: no_static}\n",
        "scenarios/run.yaml" => replace(
            scenario,
            "values.yaml" => "../w/values.yaml",
            "trace.yaml" => "../w/trace.yaml",
        ),
        "w/values.yaml" => "values: {BUSY: {ceq: 1.0e-9}, QUIET: {ceq: 1.0e-10}}\n",
        "w/trace.yaml" => "type: trace\ndata: trace.csv\n",
        "w/trace.csv" => "seconds,label\n0.002,BUSY\n0.001,QUIET\n",
    )
end

"""The three files of the study in `folder`."""
_files(folder) = joinpath.(folder, ["chip.yaml", "floorplan.yaml", "scenarios/run.yaml"])

"""Step `wl_manager` and `chip_power` at 2 GHz and 0.8 V, returning the dynamic power each step."""
function _run(wl_manager, chip_power; steps=4)
    F, V = [2e9], [0.8]
    return map(1:steps) do _
        next_input!(wl_manager, F, V, 1, 1e-3)
        return copy(dynamic_power!(chip_power, V, F, activity_values(wl_manager)))
    end
end

@testset "load_setup" begin
    @testset "sets up what the stages, called one by one, set up" begin
        folder = _setup_study()
        chip_file, floorplan_file, scenario_file = _files(folder)
        setup = load_setup(chip_file, floorplan_file, scenario_file)

        description = load_config(chip_file)
        (; chip, catalog) = compile_chip(description, load_floorplan(floorplan_file))
        library = merge(power_model_library(), load_power_models(description, folder))
        models = align(catalog, PowerModelType, library)
        scenario = load_scenario(scenario_file, catalog, models)
        wl_manager = build_workload(
            chip,
            models,
            resolve_workload_streams(catalog, scenario.workloads);
            scenario.settings...,
        )
        chip_power = build_power(chip, models)

        @test keys(setup) == (
            :description,
            :floorplan,
            :chip,
            :catalog,
            :models,
            :chip_power,
            :wl_manager,
            :settings,
            :simulation,
        )
        @test collect(setup.models) == collect(models)
        @test setup.settings == scenario.settings == (until=:first, seed=3)
        @test setup.simulation === scenario.simulation === nothing   # no simulation: block
        @test _run(setup.wl_manager, setup.chip_power) == _run(wl_manager, chip_power)
        @test isequal(history(setup.wl_manager), history(wl_manager))
    end

    @testset "a power model's file is read from the chip document's folder" begin
        folder = _setup_study()
        # Run from another folder, and from the study's own with bare file names: both read
        # `models/core.yaml` beside the chip document.
        @test load_setup(_files(folder)...).models[1].static isa NoStatic
        cd(folder) do
            setup = load_setup("chip.yaml", "floorplan.yaml", "scenarios/run.yaml")
            @test setup.models[1].static isa NoStatic
        end
    end

    @testset "a model in `library` replaces the file's, and the shipped ones stay" begin
        folder = _setup_study()
        leakage = ExponentialStaticLaw(;
            icc=2e4,
            vexp=1.0,
            vbase=2.0,
            vnom=0.8,
            vstep=0.1,
            tbase=2.0,
            tnom=318.0,
            tstep=20.0,
        )
        code = PowerModel(CMOSDynamic(), leakage)
        setup = load_setup(_files(folder)...; library=Dict(:core => code))
        # The core's model is the one from code, and `default`, which no file and no
        # `library` gives, is still the engine's.
        @test setup.models[1] === code
        @test setup.models[2] === power_model_library()[:default]
        # A model in `library` replaces a shipped one too.
        setup = load_setup(_files(folder)...; library=Dict(:default => code))
        @test setup.models[2] === code
        # Every file the chip binds is read, so a missing one is refused even where `library`
        # gives that model.
        rm(joinpath(folder, "models", "core.yaml"))
        @test_throws "does not exist" load_setup(
            _files(folder)...; library=Dict(:core => code)
        )
    end

    @testset "a `library` not of power models by name is refused at the call" begin
        folder = _setup_study()
        @test_throws TypeError load_setup(
            _files(folder)...; library=Dict("core" => power_model_library()[:default])
        )
        @test_throws TypeError load_setup(_files(folder)...; library=Dict(:core => 1.0))
    end

    @testset "a power model's file replaces the shipped model of the same name" begin
        folder = _setup_study()
        chip = replace(
            _CHIP,
            "power_models: {core: {file: models/core.yaml}}" => "power_models: {core: {file: models/core.yaml}, default: {file: models/core.yaml}}",
        )
        write(joinpath(folder, "chip.yaml"), chip)
        setup = load_setup(_files(folder)...)
        @test setup.models[2].static isa NoStatic
    end

    @testset "workloads from code run beside the scenario's, and none may feed its Activity" begin
        folder = _setup_study(_ONE)
        busy = CMOSActivity(1e-9, 0.0, 0.0)
        memory = TraceData([[0.003 => busy]]; idle=CMOSActivity(1e-10, 0.0, 0.0))
        # The scenario feeds COMPUTE only; MEMORY drives power, so it needs a workload.
        @test_throws ArgumentError load_setup(_files(folder)...)
        # The error names the Activity: a setup made from files has the catalog.
        @test_throws "the Streams of MEMORY (Activity 2) are run by no workload" load_setup(
            _files(folder)...
        )
        # A `catalog` among the settings does not replace the compiled one.
        @test_throws "the Streams of MEMORY (Activity 2) are run by no workload" load_setup(
            _files(folder)...; catalog=nothing
        )
        setup = load_setup(_files(folder)...; workloads=[memory => [:MEMORY]])
        @test startswith(sprint(show, setup.wl_manager), "ChipWorkload: 2 workloads")
        @test_throws "listed more than once" load_setup(
            _files(folder)...; workloads=[memory => [:MEMORY, :COMPUTE]]
        )
    end

    @testset "a setting given in code replaces the scenario's, the others kept" begin
        folder = _setup_study()
        setup = load_setup(_files(folder)...; seed=7, record=false)
        @test setup.settings == (until=:first, seed=7, record=false)
        @test_throws "until" load_setup(_files(folder)...; until=:never)
        @test_throws MethodError load_setup(_files(folder)...; untill=:last)
    end
end

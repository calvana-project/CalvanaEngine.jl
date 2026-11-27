# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The calls a script is written with, each built on the stages' own calls, which stay the exact
# form: a caller who needs to change something between two stages calls them one by one.

"""
    load_setup(chip_file, floorplan_file, scenario_file; library, workloads, settings...)
        -> NamedTuple

Set up a run from its three files: the *Chip document*, the *Floorplan* and the *Scenario*.
Return the chip as each stage gives it, and the `ChipWorkload` that runs its workloads:

```julia
(; description, floorplan, chip, catalog, models, chip_power, wl_manager, settings,
   run_settings)
```

- **`models`** holds the [`PowerModel`](@ref CalvanaEngine.Power.PowerModel) of each power
  model the chip names, by code, from three layers, each replacing a model of the same name
  in the one before: the engine's own,
  [`power_model_library`](@ref CalvanaEngine.Power.power_model_library)`()`; those read from the files the
  chip document binds to its power models, relative to the chip document's folder; and
  `library`, a `Dict` of power models built in code, by name. Every bound file is read, so
  a missing one is refused even where `library` gives that model.
- **`wl_manager`** runs the scenario's workloads and those built in code, given as
  `workloads`: a list of workloads each paired with its *Streams* by *Activity* name, as
  [`load_scenario`](@ref CalvanaEngine.Workload.load_scenario) returns them. An *Activity*
  fed by both is refused.
- **`settings`** holds the run's settings given: the scenario's, each replaced by a keyword
  of the same name given here. They are [`build_workload`](@ref CalvanaEngine.Workload.build_workload)'s
  keywords, `until`, `record`, `seed`, `at_end` and `multiclock`, and one given by neither
  takes `build_workload`'s default.
- **`run_settings`** holds the scenario's `run:` block, plain, as the scenario's reader
  gives it, or `nothing`: the settings [`load_run`](@ref) builds a run at.

Left out, `library` and `workloads` add nothing to the files.

It is the same as calling the stages one by one, which is the way to change anything else
between them, such as the tree before it is compiled:

```julia
using CalvanaEngine: load_floorplan
using CalvanaEngine.Compile: compile_chip
using CalvanaEngine.Catalog: align_power_models, resolve_workload_streams
using CalvanaEngine.Power: load_power_models, build_power, power_model_library
using CalvanaEngine.Workload: load_scenario, build_workload

description = load_config(chip_file)
floorplan = load_floorplan(floorplan_file)
(; chip, catalog) = compile_chip(description, floorplan)
library = merge(power_model_library(), load_power_models(description, dirname(chip_file)), library)
models = align_power_models(catalog, library)
chip_power = build_power(chip, models)
scenario = load_scenario(scenario_file, catalog, models)
settings = merge(scenario.settings, settings)
wl_manager = build_workload(chip, models,
    resolve_workload_streams(catalog, [scenario.workloads; workloads]); settings..., catalog)
```

Passes on what each of those calls throws and warns about.

# Examples
A core whose one *Activity* replays a trace, its power model's parameters in a file the chip
names, and the scenario's seed replaced in code:
```jldoctest
julia> study = mktempdir();

julia> mkpath(joinpath(study, "power_models"));

julia> write(joinpath(study, "power_models", "core.yaml"), \"\"\"
       dynamic: {type: cmos_dynamic}
       static: {type: no_static}
       \"\"\");

julia> write(joinpath(study, "chip.yaml"), \"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [core]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       power_models: {core: {file: power_models/core.yaml}}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: core, activity: COMPUTE}
       \"\"\");

julia> write(joinpath(study, "floorplan.yaml"), \"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> write(joinpath(study, "values.yaml"), "values: {BUSY: {ceq: 1.0e-9}, QUIET: {ceq: 0}}");

julia> write(joinpath(study, "trace.csv"), "seconds,label\\n0.002,BUSY\\n");

julia> write(joinpath(study, "trace.yaml"), "type: trace\\ndata: trace.csv\\n");

julia> write(joinpath(study, "burst.yaml"), \"\"\"
       seed: 1
       values: values.yaml
       workloads:
         - workload: trace.yaml
           activities:
             COMPUTE: {idle: QUIET}
       \"\"\");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "burst.yaml"]);

julia> setup = load_setup(files...; seed=7);

julia> setup.chip_power    # the core's model from its file: no static Channel
ChipPower: 1 dynamic and 0 static Channels, 1 power model

julia> setup.wl_manager
ChipWorkload: 1 workload, 1 Stream, 1 Entry

julia> setup.settings
(seed = 7,)
```
"""
function load_setup(
    chip_file::AbstractString,
    floorplan_file::AbstractString,
    scenario_file::AbstractString;
    library::AbstractDict{Symbol,<:PowerModel}=Dict{Symbol,PowerModel}(),
    workloads::AbstractVector{<:Pair}=Pair[],
    settings...,
)
    description = load_config(chip_file)
    floorplan = load_floorplan(floorplan_file)
    (; chip, catalog) = compile_chip(description, floorplan)
    named = merge(
        power_model_library(), load_power_models(description, dirname(chip_file)), library
    )
    models = align(catalog, PowerModelType, named)
    chip_power = build_power(chip, models)
    scenario = load_scenario(scenario_file, catalog, models)
    applied = merge(scenario.settings, values(settings))
    streams = resolve_workload_streams(catalog, Pair[scenario.workloads; workloads])
    # After the splat, so that a `catalog` among the settings cannot replace the one compiled.
    wl_manager = build_workload(chip, models, streams; applied..., catalog)
    return (;
        description,
        floorplan,
        chip,
        catalog,
        models,
        chip_power,
        wl_manager,
        settings=applied,
        run_settings=scenario.run_settings,
    )
end

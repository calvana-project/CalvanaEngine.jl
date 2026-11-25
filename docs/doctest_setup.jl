# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# `CalvanaEngine` exports only the chip document's and the run's entry names, so the examples
# import the rest the way a user does. Keep this list in step with what the docstrings actually use, and
# with `docs/src/index.md` §Running the examples, which shows the same lines to a reader: change
# the two together.
#
# This lives in its own file because `doctest(CalvanaEngine)` on a bare REPL applies no setup
# at all: without it every example that uses an unexported name fails with `UndefVarError`,
# which looks like a broken docstring rather than a missing import. `make.jl` and
# `doctests.jl` both include this, so the two cannot drift.

using CalvanaEngine
using Documenter

const DOCTEST_USING = quote
    using CalvanaEngine
    using CalvanaEngine.Vocabulary:
        ChipVocabulary, Class, ClockDomain, PowerModelType, VoltageDomain, declare!
    using CalvanaEngine.Paths: NodePath
    using CalvanaEngine.Tree:
        NodeKind,
        Selection,
        add_node!,
        resolved_attribute,
        clock_domain,
        define_domain!,
        resolve_node,
        select,
        set_attribute!,
        voltage_domain
    using CalvanaEngine: Floorplan, Geometry
    using CalvanaEngine.Geometry:
        AARect,
        AARegion,
        CENTRE,
        EAST,
        HANDLES,
        Handle,
        MX,
        MXR90,
        MY,
        MYR90,
        NORTH,
        NORTH_EAST,
        NORTH_WEST,
        ORIENTATIONS,
        Orientation,
        Point,
        R0,
        R90,
        R180,
        R270,
        SOUTH,
        SOUTH_EAST,
        SOUTH_WEST,
        Super,
        WEST,
        area,
        boundingbox,
        distance,
        find_adjacency,
        find_overlap,
        grid,
        handle_origin,
        handle_point,
        height,
        isreflection,
        opposite,
        scale,
        shapes,
        transform,
        translate,
        width
    using CalvanaEngine.Floorplan:
        ChipFloorplan,
        FlatFloorplan,
        FlatSite,
        Site,
        Subdivision,
        bind!,
        claims,
        cut,
        extent,
        footprint,
        geometry,
        haspath,
        orient!,
        scale!,
        template,
        tolerance,
        transform!,
        translate!,
        validate_floorplan
    using CalvanaEngine.Compile:
        CompiledChip,
        TileGraph,
        compile_chip,
        edges,
        lateral,
        neighbors,
        nstates,
        ntiles,
        power_weight,
        power_weights,
        region,
        regions,
        validate_chip,
        vertical
    using CalvanaEngine.Catalog:
        CompiledCatalog,
        align,
        describe,
        layername,
        leafpath,
        resolve_workload_streams,
        tiles
    using CalvanaEngine.Stack:
        ChipStack, Interface, Layer, Material, contacts, elevation, validate_stack
    using CalvanaEngine.Description: ChipDescription
    using CalvanaEngine.Format:
        emit_config, emit_floorplan, load_floorplan, parse_config, parse_floorplan
end

DocMeta.setdocmeta!(CalvanaEngine, :DocTestSetup, DOCTEST_USING; recursive=true)

# The record's readers each show the `record` built here, before every example of
# `Simulation`. These are the lines of `SimulationRecord`'s example, in
# `src/simulation/record.jl`, which shows a reader how `record` is made: change the two
# together, since nothing compares them.
DocMeta.setdocmeta!(
    CalvanaEngine.Simulation,
    :DocTestSetup,
    quote
        $DOCTEST_USING
        using CalvanaEngine.Power: CMOSActivity
        using CalvanaEngine.Workload: TraceData
        using CalvanaEngine.Compile: ntiles
        using CalvanaEngine.Simulation:
            SimulationRecord, build_simulator, discretize, simulate!
        description = parse_config("""
        vocabulary:
          voltage_domains: [VDD]
          clock_domains: [CLK]
          power_models: [default]
          activities: [COMPUTE]
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        stack:
          - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
          - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
        clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
        tree:
          - {block: CORE, voltage_domain: VDD, power_model: default, activity: COMPUTE}
        """)
        floorplan = parse_floorplan("""
        floorplan:
          - {layer: AMBIENT, extent: [0, 0, 10, 10]}
          - layer: DIE
            extent: [0, 0, 10, 10]
            contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
        """)
        (; chip, catalog) = compile_chip(description, floorplan)
        models = align_power_models(catalog, power_model_library())
        busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
        trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet)
        streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]])
        chip_power = build_power(chip, models)
        discrete = discretize(build_thermal(chip), chip_power, 5e-4)
        sim = build_simulator(discrete, chip_power, build_workload(chip, models, streams))
        T = fill(318.15, ntiles(chip))
        record = SimulationRecord(sim, 10)
        simulate!(record, T, sim, [2e9], [0.8], 10)
    end;
    warn=false,
)

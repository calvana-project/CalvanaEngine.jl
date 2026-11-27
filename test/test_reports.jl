# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine: TilePower, component_power, domain_power, node_power, power_density
using CalvanaEngine: records, tile_power
using CalvanaEngine.Catalog: align_power_models, tiles
using CalvanaEngine.Compile: compile_chip, ntiles
using CalvanaEngine.Power: CMOSActivity, dynamic_map, static_map
using CalvanaEngine.Simulation: build_simulator, discretize, simulate!
using CalvanaEngine.Vocabulary: Class, ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Workload: TraceData
using Test

# Two cores in a socket and a cache, each core on a voltage domain of its own, declared out
# of sorted order so that a code is not a domain's place in the declaration: VBIG is code 1,
# VLITTLE 2, VSPARE 3 and on no Tile; the cache shares VLITTLE, and only the air, a Layer
# without Footprints, is in none. The cores are of the Class `core`; the cache has none.
const _REPORT_CHIP = """
    vocabulary:
      voltage_domains: [VLITTLE, VBIG, VSPARE]
      clock_domains: [CLK]
      power_models: [default]
      activities: [COMPUTE]
      classes: [core]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
    voltage_domains: {VBIG: {nominal: 0.9, matching: /S0/BIG}, VLITTLE: {nominal: 0.7, matching: /S0/LITTLE}}
    clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
    power_models: {default: "**"}
    tree:
      - socket: S0
        contains:
          - {block: BIG, activity: COMPUTE, class: core}
          - {block: LITTLE, activity: COMPUTE, class: core}
      - {block: CACHE, activity: COMPUTE, voltage_domain: VLITTLE}
    """

const _REPORT_FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 30, 10]}
      - layer: DIE
        extent: [0, 0, 30, 10]
        contains:
          - {path: /S0/BIG, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
          - {path: /S0/LITTLE, footprint: [10, 0, 20, 10], subdivision: grid_2x2}
          - {path: /CACHE, footprint: [20, 0, 30, 10]}
    """

"""
The setup of the report chip, as `load_setup` returns it, its blocks replaying a busy 0.3 ms
and a quiet 0.2 ms over and over.
"""
function _report_setup()
    (; chip, catalog) = compile_chip(
        parse_config(_REPORT_CHIP), parse_floorplan(_REPORT_FLOORPLAN)
    )
    models = align_power_models(catalog, power_model_library())
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    trace = TraceData([[3e-4 => busy, 2e-4 => quiet]]; idle=quiet)
    streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]])
    wl_manager = build_workload(chip, models, streams; until=:limit, at_end=:restart)
    return (; chip, catalog, models, chip_power=build_power(chip, models), wl_manager)
end

"""A run of the report chip at 1e-4 s, every Tile at 318.15 K, after two calls."""
function _report_run()
    run = build_run(_report_setup(), 1e-4; initial_temperature=318.15)
    simulate!(run; steps=7)
    simulate!(run; steps=5)
    return run
end

@testset "the power reports" begin
    run = _report_run()
    sim, catalog, chip = run.simulator, run.catalog, run.catalog.chip
    first_record, second_record = records(run)
    D, S = dynamic_map(sim.chip_power), static_map(sim.chip_power)
    p_dynamic, p_static = first_record.dynamic_power[:, 1], first_record.static_power[:, 1]

    @testset "tile_power carries each Channel's power to its Tiles through the maps" begin
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        @test tp isa TilePower
        @test tp.chip === chip
        @test tp.dynamic ≈ D * p_dynamic
        @test tp.static ≈ S * p_static
        @test tp.total ≈ tp.dynamic + tp.static
        # every Tile has a row, the air's warmed by nothing
        @test length(tp.total) == ntiles(chip)
        @test tp.total[end] == 0
        # A Channel's power is one Leaf's, which each Tile takes its share of: a core's
        # quarter a fourth, the cache, a Tile alone, all of it. LITTLE and the cache share a
        # Drive, so one dynamic Channel, which both draw in full.
        big, little, cache = (
            tiles(catalog, p) for p in ("/S0/BIG", "/S0/LITTLE", "/CACHE")
        )
        @test tp.dynamic[big] ≈ fill(p_dynamic[1] / 4, 4)
        @test tp.dynamic[little] ≈ fill(p_dynamic[2] / 4, 4)
        @test tp.dynamic[cache] ≈ [p_dynamic[2]]
        @test tp.static[cache] ≈ [p_static[end]]
        @test sprint(show, tp) == "TilePower: $(ntiles(chip)) Tiles"
    end

    @testset "tile_power of matrices is a column a Step" begin
        P_dynamic, P_static = [p_dynamic 2p_dynamic], [p_static 3p_static]
        tp = tile_power(sim.chip_power, P_dynamic, P_static)
        @test size(tp.total) == (ntiles(chip), 2)
        @test tp.total[:, 2] ≈ D * (2p_dynamic) + S * (3p_static)
        @test sprint(show, tp) == "TilePower: $(ntiles(chip)) Tiles, 2 Steps"
    end

    @testset "tile_power refuses power of the wrong shape" begin
        @test_throws DimensionMismatch tile_power(
            sim.chip_power, [p_dynamic; 1.0], p_static
        )
        @test_throws DimensionMismatch tile_power(
            sim.chip_power, p_dynamic, p_static[1:(end - 1)]
        )
        # a vector beside a matrix, and matrices of different Steps
        @test_throws DimensionMismatch tile_power(
            sim.chip_power, p_dynamic, [p_static p_static]
        )
        @test_throws DimensionMismatch tile_power(
            sim.chip_power, [p_dynamic p_dynamic], [p_static p_static p_static]
        )
        # the refusals are the reports' own, which name what was expected
        @test_throws "static Channels" tile_power(
            sim.chip_power, p_dynamic, p_static[1:(end - 1)]
        )
        @test_throws "dynamic Channels" tile_power(
            sim.chip_power, [p_dynamic; 1.0], p_static
        )
        @test_throws "give both for the same Steps" tile_power(
            sim.chip_power, [p_dynamic p_dynamic], [p_static p_static p_static]
        )
    end

    @testset "tile_power of a record is its Channels' power at every Step" begin
        tp = tile_power(first_record, sim)
        # the dynamic part is read per Step through each Event's column, not copied
        @test !(tp.dynamic isa DenseArray)
        @test size(tp.total) == (ntiles(chip), first_record.steps)
        for j in 1:(first_record.steps)
            event = CalvanaEngine.Simulation.event_per_step(first_record)[j]
            bare = tile_power(
                sim.chip_power,
                first_record.dynamic_power[:, event],
                first_record.static_power[:, j],
            )
            @test tp.dynamic[:, j] ≈ bare.dynamic
            @test tp.static[:, j] ≈ bare.static
            @test tp.total[:, j] ≈ bare.total
        end
    end

    @testset "tile_power of a run joins its calls in order" begin
        tp = tile_power(run)
        @test size(tp.total) == (ntiles(chip), 12)
        @test tp.total[:, 1:7] ≈ tile_power(first_record, sim).total
        @test tp.total[:, 8:12] ≈ tile_power(second_record, sim).total
        @test tp.dynamic[:, 8:12] ≈ tile_power(second_record, sim).dynamic
        # a run with no call yet has every Tile and no Step
        empty = tile_power(build_run(_report_setup(), 1e-4; initial_temperature=318.15))
        @test size(empty.total) == (ntiles(empty.chip), 0)
    end

    @testset "a record of another model is refused" begin
        other = build_simulator(
            discretize(build_thermal(chip), sim.chip_power, 2e-4),
            sim.chip_power,
            sim.workload,
        )
        @test_throws ArgumentError tile_power(first_record, other)
        @test_throws ArgumentError domain_power(first_record, other, catalog, VoltageDomain)
        @test_throws ArgumentError node_power(first_record, other, catalog)
        @test_throws ArgumentError node_power(first_record, other, catalog, "/S0")
    end

    @testset "power_density divides by each Tile's Area in m²" begin
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        density = power_density(chip, tp)
        # a core's quarter is 5 mm × 5 mm, the cache 10 mm × 10 mm
        @test density.total[tiles(catalog, "/S0/BIG")] ≈
            tp.total[tiles(catalog, "/S0/BIG")] ./ 25e-6
        @test density.total[tiles(catalog, "/CACHE")] ≈
            tp.total[tiles(catalog, "/CACHE")] ./ 100e-6
        @test density.dynamic ≈ power_density(chip, tp.dynamic)
        @test density.static ≈ power_density(chip, tp.static)
        @test keys(density) == (:dynamic, :static, :total)
        # a matrix keeps its shape
        @test size(power_density(chip, [tp.total tp.total])) == (ntiles(chip), 2)
        @test_throws DimensionMismatch power_density(chip, tp.total[1:(end - 1)])
        # one row would broadcast over every Tile
        @test_throws DimensionMismatch power_density(chip, [1.0])
        @test_throws DimensionMismatch power_density(chip, ones(1, 3))
    end

    @testset "a TilePower of another chip is refused" begin
        other = _report_setup()
        tp = tile_power(other.chip_power, p_dynamic, p_static)
        @test_throws ArgumentError power_density(chip, tp)
        @test_throws ArgumentError domain_power(catalog, VoltageDomain, tp)
        @test_throws ArgumentError node_power(catalog, tp)
        @test_throws ArgumentError node_power(catalog, "/S0", tp)
        # a catalog of another chip than the simulator's
        @test_throws ArgumentError domain_power(
            first_record, sim, other.catalog, VoltageDomain
        )
        @test_throws ArgumentError node_power(first_record, sim, other.catalog)
        @test_throws ArgumentError node_power(first_record, sim, other.catalog, "/S0")
    end

    @testset "domain_power has a row per declared name by code, and one for none" begin
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        r = domain_power(catalog, VoltageDomain, tp)
        @test keys(r) == (:domain, :dynamic, :static, :total)
        # by code, the names sorted, whatever order the chip declares them in
        @test r.domain == [:VBIG, :VLITTLE, :VSPARE, nothing]
        @test r.total[1] ≈ sum(tp.total[tiles(catalog, "/S0/BIG")])
        @test r.total[2] ≈
            sum(tp.total[[tiles(catalog, "/S0/LITTLE"); tiles(catalog, "/CACHE")]])
        # a domain on no Tile is a row of zeros
        @test r.total[3] == 0
        # the air is in no voltage domain, and draws nothing
        @test r.total[4] == 0
        # the rows sum to the whole chip
        @test sum(r.total) ≈ sum(tp.total)
        @test sum(r.dynamic) ≈ sum(tp.dynamic)
        @test sum(r.static) ≈ sum(tp.static)
        # every kind a Tile has one name of
        @test domain_power(catalog, ClockDomain, tp).domain == [:CLK, nothing]
        @test domain_power(catalog, PowerModelType, tp).domain == [:default, nothing]
        # the cache has no Class and draws power, so the row of none holds it
        big, little, cache = (
            tiles(catalog, p) for p in ("/S0/BIG", "/S0/LITTLE", "/CACHE")
        )
        by_class = domain_power(catalog, Class, tp)
        @test by_class.domain == [:core, nothing]
        @test by_class.total[1] ≈ sum(tp.total[[big; little]])
        @test by_class.total[2] ≈ sum(tp.total[[cache; ntiles(chip)]])
        @test by_class.total[2] > 0
        # every Tile but the air has a clock domain and a power model
        for T in (ClockDomain, PowerModelType)
            by_kind = domain_power(catalog, T, tp)
            @test by_kind.total[1] ≈ sum(tp.total[1:(end - 1)])
            @test by_kind.total[2] == tp.total[end]
        end
    end

    @testset "domain_power of bare power has one column" begin
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        r = domain_power(catalog, VoltageDomain, tp.total)
        @test keys(r) == (:domain, :power)
        @test r.power ≈ domain_power(catalog, VoltageDomain, tp).total
        # every Step a row of its own vector
        m = domain_power(catalog, VoltageDomain, [tp.total 2tp.total])
        @test m.power[1] ≈ [r.power[1], 2r.power[1]]
        @test_throws DimensionMismatch domain_power(catalog, VoltageDomain, tp.total[1:3])
        @test_throws "Tiles, one row each" domain_power(
            catalog, VoltageDomain, tp.total[1:3]
        )
    end

    @testset "a density is not summed into domains" begin
        density = power_density(chip, tile_power(sim.chip_power, p_dynamic, p_static))
        @test_throws MethodError domain_power(catalog, VoltageDomain, density)
    end

    @testset "domain_power of a record or a run agrees with the power on the Tiles" begin
        by_record = domain_power(first_record, sim, catalog, VoltageDomain)
        through_tiles = domain_power(catalog, VoltageDomain, tile_power(first_record, sim))
        for part in (:dynamic, :static, :total)
            @test getfield(by_record, part) ≈ getfield(through_tiles, part)
        end
        @test length(by_record.total[1]) == first_record.steps
        by_run = domain_power(run, VoltageDomain)
        through_run = domain_power(catalog, VoltageDomain, tile_power(run))
        for part in (:dynamic, :static, :total)
            @test getfield(by_run, part) ≈ getfield(through_run, part)
        end
        @test length(by_run.total[1]) == 12
    end

    @testset "domain_power over a record builds no Tiles × Steps matrix" begin
        long = build_run(_report_setup(), 1e-4; initial_temperature=318.15)
        record = simulate!(long; steps=2000)
        # after a first call of each, so that compiling is not counted
        domain_power(record, long.simulator, long.catalog, ClockDomain)
        tile_power(record, long.simulator)
        # two groups, CLK and none, against the Tiles × Steps parts of tile_power
        @test (@allocated domain_power(record, long.simulator, long.catalog, ClockDomain)) <
            (@allocated tile_power(record, long.simulator))
    end

    @testset "component_power is domain_power by Class" begin
        @test component_power(run) == domain_power(run, Class)
        @test component_power(first_record, sim, catalog) ==
            domain_power(first_record, sim, catalog, Class)
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        @test component_power(catalog, tp) == domain_power(catalog, Class, tp)
        @test component_power(catalog, tp.total) == domain_power(catalog, Class, tp.total)
    end

    @testset "node_power sums a Node's Leaves, and every Node by sorted Path" begin
        tp = tile_power(sim.chip_power, p_dynamic, p_static)
        r = node_power(catalog, tp)
        @test keys(r) == (:node, :dynamic, :static, :total)
        @test r.node == ["/CACHE", "/S0", "/S0/BIG", "/S0/LITTLE"]
        @test r.total[2] ≈ r.total[3] + r.total[4]
        # one Node, by a String or a NodePath
        core = node_power(catalog, "/S0/BIG", tp)
        @test core.total ≈ r.total[3]
        @test keys(core) == (:dynamic, :static, :total)
        @test node_power(catalog, CalvanaEngine.Paths.NodePath("/S0"), tp).total ≈
            r.total[2]
        # of bare power, the one power
        @test node_power(catalog, "/S0/BIG", tp.total) ≈ r.total[3]
        @test node_power(catalog, tp.total).power ≈ r.total
        @test_throws ArgumentError node_power(catalog, "/S0/MEDIUM", tp)
        # the root is no Node: the chip's whole power is the Tiles' sum
        @test_throws "`/` is the root, which is no node" node_power(catalog, "/", tp)
        @test "/" ∉ r.node
        @test_throws DimensionMismatch node_power(catalog, "/S0", tp.total[1:3])
    end

    @testset "node_power of a record or a run is over every Step" begin
        by_run = node_power(run)
        @test by_run.node == ["/CACHE", "/S0", "/S0/BIG", "/S0/LITTLE"]
        @test by_run.total ≈ node_power(catalog, tile_power(run)).total
        @test node_power(run, "/S0").total ≈ by_run.total[2]
        @test node_power(first_record, sim, catalog, "/S0/BIG").total ≈
            node_power(first_record, sim, catalog).total[3]
        @test length(node_power(run, "/S0").total) == 12
    end
end

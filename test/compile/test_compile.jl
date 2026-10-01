# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: CompiledChip, compile, nstates, ntiles, region, regions
using CalvanaEngine.Catalog: CompiledCatalog, tiles
using CalvanaEngine.Floorplan: translate!
using CalvanaEngine.Geometry: AARect, AARegion, Point
using CalvanaEngine.Tree: resolve_node, set_attribute!
using Test

# A die with two cores, one cut in four, and a memory stack; a copper heatsink on it through
# a paste, cut in four; an ambient above that holds it at a fixed temperature.
const _CHIP_DOCUMENT = """
    vocabulary:
      voltage_domains: [VC_CORE, VC_IO]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      copper: {conductivity: 400, density: 8960, specific_heat: 385}
      paste: {conductivity: 5, density: 2600, specific_heat: 800}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
      - layer: SINK
        material: copper
        thickness: 5
        on: DIE
        interface: [{face: bottom, material: paste, thickness: 0.1}]
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
    voltage_domains:
      VC_CORE:
        - path: "S0/C0/*"
          kind: block
    tree:
      - socket: S0
        contains:
          - chiplet: C0
            contains: [{block: CORE_0}, {block: CORE_1}]
          - block: HBM_0
            voltage_domain: VC_IO
    """

const _FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 20, 10]}
      - {layer: SINK, extent: [0, 0, 20, 10], subdivision: grid_2x2}
      - layer: DIE
        extent: [0, 0, 20, 10]
        contains:
          - {path: /S0/C0/CORE_0, footprint: [1, 1, 5, 7]}
          - {path: /S0/C0/CORE_1, footprint: [6, 1, 10, 7], subdivision: grid_2x2}
          - {path: /S0/HBM_0, footprint: [12, 1, 19, 9]}
    """

@testset "compile" begin
    description = parse_config(_CHIP_DOCUMENT)
    floorplan = parse_floorplan(_FLOORPLAN)
    result = compile(description, floorplan)
    (; chip, catalog) = result

    @testset "returns the chip and its catalog, by name" begin
        @test result isa NamedTuple{(:chip, :catalog)}
        @test chip isa CompiledChip
        @test catalog isa CompiledCatalog
        @test catalog.chip === chip
    end

    @testset "the leaves, then the heatsink, then the ambient held fixed" begin
        @test ntiles(chip) == 11
        @test nstates(chip) == 10
        @test tiles(catalog, "/S0/C0/CORE_1") == 2:5
        @test tiles(catalog, :SINK) == 7:10
        @test tiles(catalog, :AMBIENT) == [11]
        @test region(chip, 1) == AARegion(AARect(1, 1, 5, 7))
        @test region(chip, 3) == AARegion(AARect(8, 1, 10, 4))
        @test region(chip, 11) == AARegion(AARect(0, 0, 20, 10))
        @test length(regions(chip)) == 11
    end

    @testset "the chip holds numbers only: layers by code, lowest first" begin
        @test chip.tiles.layers == Int32[fill(1, 6); fill(2, 4); 3]
        @test chip.layers.thickness == [0.7, 5, 1]
        @test chip.layers.conductivity == [150, 400, 1000]
        @test isinf(chip.layers.density[3])
        @test chip.tiles.voltage_domains == Int32[1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0]
    end

    @testset "prints one line" begin
        @test sprint(show, chip) == "CompiledChip: 11 Tiles (10 states), 3 Layers"
        @test sprint(show, catalog) == "CompiledCatalog: 11 Tiles, 5 Nodes"
    end

    @testset "the same documents give the same numbers" begin
        again = compile(description, floorplan).chip
        @test regions(again) == regions(chip)
        @test again.tiles.layers == chip.tiles.layers
        @test again.tiles.voltage_domains == chip.tiles.voltage_domains
    end

    @testset "editing the documents afterwards changes nothing compiled" begin
        edited_description = parse_config(_CHIP_DOCUMENT)
        edited_floorplan = parse_floorplan(_FLOORPLAN)
        (; chip, catalog) = compile(edited_description, edited_floorplan)
        hbm = resolve_node(edited_description.tree, "/S0/HBM_0")
        set_attribute!(
            edited_description.tree, hbm, :voltage_domain, VoltageDomain(:VC_CORE)
        )
        translate!(edited_floorplan.layers[:DIE], Point(1, 0))
        @test tiles(catalog, VoltageDomain(:VC_IO)) == [6]
        @test region(chip, 1) == AARegion(AARect(1, 1, 5, 7))
    end

    @testset "refuses what validate_chip refuses" begin
        misspelt = replace(_FLOORPLAN, "/S0/C0/CORE_0" => "/S0/C0/CORE_9")
        @test_throws "the chip document and the floorplan disagree" compile(
            description, parse_floorplan(misspelt)
        )
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile:
    CompiledChip,
    activity_map,
    codes,
    compile_chip,
    drive_map,
    drives,
    edges,
    interface,
    lateral,
    layer,
    layer_properties,
    metres_per_unit,
    nlayers,
    nominal,
    nstates,
    ntiles,
    power_weight,
    power_weights,
    region,
    regions,
    vertical,
    vertical_coupling
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Geometry: Coincident, Distant, Partial, Sub, Super, X_AXIS, Y_AXIS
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
      clock_domains: [CLK]
      power_models: [default]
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
        clock_domain: CLK
        power_model: default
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
    result = compile_chip(description, floorplan)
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

    @testset "each Tile takes its Leaf's power by Area; a Tile with no Leaf takes none" begin
        # CORE_0 whole, CORE_1 cut in four, HBM_0 whole; then the heatsink and the ambient.
        @test power_weights(chip) == [1.0; fill(0.25, 4); 1.0; zeros(5)]
        @test power_weight(chip, 3) == 0.25
        @test power_weight(chip, 11) == 0.0
        @test_throws BoundsError power_weight(chip, 12)
        for leaf in ("/S0/C0/CORE_0", "/S0/C0/CORE_1", "/S0/HBM_0")
            @test sum(power_weights(chip)[tiles(catalog, leaf)]) ≈ 1 rtol = 1e-14
        end
    end

    @testset "a chip that declares no Activity runs none and has no Drive" begin
        @test size(activity_map(chip)) == (ntiles(chip), 0)
        @test isempty(drives(chip).activity)
        @test size(drive_map(chip)) == (ntiles(chip), 0)
    end

    @testset "a domain given no nominal value has NaN" begin
        @test all(isnan, nominal(chip, VoltageDomain))
        @test length(nominal(chip, VoltageDomain)) == 2
        @test all(isnan, nominal(chip, ClockDomain))
    end

    @testset "prints one line" begin
        @test sprint(show, chip) == "CompiledChip: 11 Tiles (10 states), 3 Layers"
        @test sprint(show, catalog) == "CompiledCatalog: 11 Tiles, 5 Nodes"
    end

    @testset "the same documents give the same numbers" begin
        again = compile_chip(description, floorplan).chip
        @test regions(again) == regions(chip)
        @test again.tiles.layers == chip.tiles.layers
        @test again.tiles.voltage_domains == chip.tiles.voltage_domains
    end

    @testset "editing the documents afterwards changes nothing compiled" begin
        edited_description = parse_config(_CHIP_DOCUMENT)
        edited_floorplan = parse_floorplan(_FLOORPLAN)
        (; chip, catalog) = compile_chip(edited_description, edited_floorplan)
        hbm = resolve_node(edited_description.tree, "/S0/HBM_0")
        set_attribute!(
            edited_description.tree, hbm, :voltage_domain, VoltageDomain(:VC_CORE)
        )
        translate!(edited_floorplan.layers[:DIE], Point(1, 0))
        @test tiles(catalog, VoltageDomain(:VC_IO)) == [6]
        @test region(chip, 1) == AARegion(AARect(1, 1, 5, 7))
    end

    # The tables of where the Tiles meet: Tile 1 is CORE_0, 2 to 5 the quarters of CORE_1
    # from the south-west, 6 HBM_0, 7 to 10 the heatsink's quarters, 11 the ambient.
    @testset "lateral: the tiles of one layer that face each other" begin
        rows = [(row.a, row.b, row.span, row.gap) for row in edges(lateral(chip))]
        # CORE_1 hides HBM_0 from CORE_0 over the whole span they face: no row 1–6.
        @test sort(rows) == [
            (1, 2, 3, 1),
            (1, 4, 3, 1),
            (2, 3, 3, 0),
            (2, 4, 2, 0),
            (3, 5, 2, 0),
            (3, 6, 3, 2),
            (4, 5, 3, 0),
            (5, 6, 3, 2),
            (7, 8, 5, 0),
            (7, 9, 10, 0),
            (8, 10, 10, 0),
            (9, 10, 5, 0),
        ]
        first_row = edges(lateral(chip))[1]
        @test (first_row.axis, first_row.at, first_row.label) == (X_AXIS, 5, Super)
    end

    @testset "vertical: the tiles of layers in contact that share area" begin
        rows = [(row.a, row.b, row.shared) for row in edges(vertical(chip))]
        @test rows == [
            (1, 7, 16),
            (1, 9, 8),
            (2, 7, 6),
            (3, 7, 6),
            (4, 7, 2),
            (4, 9, 4),
            (5, 7, 2),
            (5, 9, 4),
            (6, 8, 28),
            (6, 10, 28),
            (7, 11, 50),
            (8, 11, 50),
            (9, 11, 50),
            (10, 11, 50),
        ]
    end

    @testset "the paste covers the die's contact with the heatsink, and nothing else" begin
        # Layers are coded lowest first: DIE 1, SINK 2, AMBIENT 3.
        between = chip.interfaces.between
        @test between[1, 2] == 1
        @test count(!iszero, between) == 1
        @test chip.interfaces.thickness == [0.1]
        @test chip.interfaces.conductivity == [5]
    end

    @testset "the accessors read what the chip holds, by Tile and by Layer code" begin
        # HBM_0 is on VC_IO, the cores on VC_CORE, every Leaf on CLK and the power model
        # `default`. The heatsink's and the ambient's Tiles have no Leaf, and code 0.
        @test codes(chip, VoltageDomain) == Int32[1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0]
        @test codes(chip, ClockDomain) == Int32[1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
        @test codes(chip, PowerModelType) == Int32[1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
        @test layer.(Ref(chip), 1:11) == Int32[fill(1, 6); fill(2, 4); 3]
        # the heatsink sits on the die, its paste adding no Elevation
        @test layer_properties(chip, 2) == (;
            elevation=0.7,
            thickness=5.0,
            conductivity=400.0,
            density=8960.0,
            specific_heat=385.0,
        )
        @test isinf(layer_properties(chip, 3).density)
        @test [layer_properties(chip, k).elevation for k in 1:3] == [0.0, 0.7, 5.7]
        @test nlayers(chip) == 3
        @test interface(chip, 1, 2) == (; thickness=0.1, conductivity=5.0)
        @test interface(chip, 2, 3) === nothing    # in contact, with no interface
        @test interface(chip, 1, 3) === nothing    # not in contact
        @test vertical_coupling(chip, 7) == 1.0
        @test metres_per_unit(chip) == 1e-3
    end

    @testset "every tile's coupling is 1 where none is written" begin
        @test chip.tiles.vertical_coupling == ones(11)
    end

    @testset "a tile's coupling is the mean of its layer's coupling over it, by area" begin
        die = "  - layer: DIE\n    extent: [0, 0, 20, 10]\n"
        sink = "  - {layer: SINK, extent: [0, 0, 20, 10], subdivision: grid_2x2}\n"
        coupled = replace(
            _FLOORPLAN,
            die =>
                die *
                "    vertical_coupling:\n" *
                "      - {region: [1, 1, 3, 7], value: 3}\n" *
                "      - {region: [6, 1, 8, 4], value: 0.5}\n",
            sink =>
                "  - layer: SINK\n    extent: [0, 0, 20, 10]\n    subdivision: grid_2x2\n" *
                "    vertical_coupling: [{region: [0, 0, 10, 10], value: 4}]\n",
        )
        @test count("vertical_coupling", coupled) == 2
        (; chip) = compile_chip(description, parse_floorplan(coupled))
        coupling = chip.tiles.vertical_coupling
        # Half of CORE_0 is coupled by 3, the other half by 1.
        @test coupling[1] == 2
        # One cell of CORE_1 is the region coupled by a half; the rest keep 1.
        cell = only(t for t in 2:5 if region(chip, t) == AARegion(AARect(6, 1, 8, 4)))
        @test coupling[cell] == 0.5
        @test all(coupling[t] == 1 for t in 2:5 if t != cell)
        @test coupling[6] == 1
        # The heatsink has no footprints: its cells take the map all the same.
        @test sort(coupling[7:10]) == [1, 1, 4, 4]
        @test coupling[11] == 1
    end

    @testset "a coupling's regions that overlap, or reach past the outline, are refused" begin
        die = "  - layer: DIE\n    extent: [0, 0, 20, 10]\n"
        crossed = replace(
            _FLOORPLAN,
            die =>
                die *
                "    vertical_coupling:\n" *
                "      - {region: [0, 0, 5, 5], value: 2}\n" *
                "      - {region: [4, 4, 8, 8], value: 3}\n" *
                "      - {region: [15, 5, 25, 10], value: 2}\n",
        )
        @test count("vertical_coupling", crossed) == 1
        message = try
            compile_chip(description, parse_floorplan(crossed))
            ""
        catch error
            sprint(showerror, error)
        end
        @test occursin("have 2 problems", message)
        @test occursin(
            "regions 1 and 2 of the vertical coupling of layer `DIE` overlap over an area " *
            "of 1.0",
            message,
        )
        @test occursin(
            "region 3 of the vertical coupling of layer `DIE` reaches outside the layer's " *
            "outline",
            message,
        )
    end

    @testset "a gap wider than the adjacency distance makes no row" begin
        capped = "vocabulary:\n  adjacency_distance: 1.5\n" * _FLOORPLAN
        (; chip) = compile_chip(description, parse_floorplan(capped))
        pairs = [(row.a, row.b) for row in edges(lateral(chip))]
        @test (1, 2) in pairs
        @test (3, 6) ∉ pairs
    end

    # The heatsink and the ambient cut back to the west half: HBM_0, at [12, 1, 19, 9], has
    # nothing above it, and only CORE_1, two units west, beside it.
    narrow = replace(
        _FLOORPLAN,
        "AMBIENT, extent: [0, 0, 20, 10]" => "AMBIENT, extent: [0, 0, 10, 10]",
        "SINK, extent: [0, 0, 20, 10]" => "SINK, extent: [0, 0, 10, 10]",
    )

    @testset "a tile with nothing above it reaches the ambient through its neighbours" begin
        @test count("[0, 0, 10, 10]", narrow) == 2
        (; chip) = compile_chip(description, parse_floorplan(narrow))
        @test (5, 6) in [(row.a, row.b) for row in edges(lateral(chip))]
        @test all(row.a != 6 for row in edges(vertical(chip)))
    end

    @testset "tiles that reach no tile held at a fixed temperature are refused" begin
        capped = "vocabulary:\n  adjacency_distance: 1.5\n" * narrow
        message = try
            compile_chip(description, parse_floorplan(capped))
            ""
        catch error
            sprint(showerror, error)
        end
        @test occursin("have 1 problem:", message)
        @test occursin(
            "on layer `DIE`, the tiles of `/S0/HBM_0` reach no tile held at a fixed " *
            "temperature, so their temperatures have no steady state",
            message,
        )
        @test occursin("no tile they face within the adjacency distance of 1.5,", message)
    end

    @testset "two groups that reach no fixed temperature are two problems" begin
        # The heatsink and the ambient over CORE_1 alone: CORE_0, one unit west of it, and
        # HBM_0, two units east, each face it across a gap wider than the cap.
        over_one = replace(
            _FLOORPLAN,
            "AMBIENT, extent: [0, 0, 20, 10]" => "AMBIENT, extent: [6, 0, 10, 10]",
            "SINK, extent: [0, 0, 20, 10]" => "SINK, extent: [6, 0, 10, 10]",
        )
        @test count("[6, 0, 10, 10]", over_one) == 2
        capped = "vocabulary:\n  adjacency_distance: 0.5\n" * over_one
        message = try
            compile_chip(description, parse_floorplan(capped))
            ""
        catch error
            sprint(showerror, error)
        end
        @test occursin("have 2 problems:", message)
        @test occursin("the tiles of `/S0/C0/CORE_0` reach no tile", message)
        @test occursin("the tiles of `/S0/HBM_0` reach no tile", message)
    end

    @testset "a stranded tile of a layer without footprints is named by its layer" begin
        # Tiles 7 and 8 are two quarters of the heatsink, which has no footprints.
        message = CalvanaEngine.Compile._stranded_problem(catalog.indices, [7, 8], Inf)[3]
        @test occursin("on layer `SINK`, the tiles of layer `SINK` reach no tile", message)
        @test occursin("no tile they face, and none", message)
    end

    @testset "a list of names is cut after four where it holds more than five" begin
        short_list(n) = CalvanaEngine.Compile._short_list(["`N$(i)`" for i in 1:n])
        @test short_list(1) == "`N1`"
        @test short_list(5) == "`N1`, `N2`, `N3`, `N4` and `N5`"
        @test short_list(6) == "`N1`, `N2`, `N3`, `N4` and 2 more"
    end

    @testset "a stranded leaf cut in four is one problem" begin
        cut = replace(
            narrow,
            "footprint: [12, 1, 19, 9]}" => "footprint: [12, 1, 19, 9], subdivision: grid_2x2}",
        )
        @test occursin("grid_2x2}\n", cut)
        capped = "vocabulary:\n  adjacency_distance: 1.5\n" * cut
        @test_throws "have 1 problem:" compile_chip(description, parse_floorplan(capped))
    end

    @testset "a chip with no tile held at a fixed temperature compiles, with a warning" begin
        finite = replace(
            _CHIP_DOCUMENT,
            "density: .inf, specific_heat: .inf" => "density: 1.2, specific_heat: 1000",
        )
        @test !occursin(".inf", finite)
        (; chip) = @test_logs (:warn, r"no tile held at a fixed temperature") compile_chip(
            parse_config(finite), floorplan
        )
        @test nstates(chip) == ntiles(chip)
    end

    @testset "refuses what validate_chip refuses" begin
        misspelt = replace(_FLOORPLAN, "/S0/C0/CORE_0" => "/S0/C0/CORE_9")
        @test_throws "the chip document and the floorplan have" compile_chip(
            description, parse_floorplan(misspelt)
        )
    end
end

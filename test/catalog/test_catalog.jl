# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: compile_chip, layer, layer_properties, nlayers, ntiles
using CalvanaEngine.Stack: Layer, Material
using CalvanaEngine.Catalog: align, align_power_models, describe, layername, leafpath, tiles
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Tree:
    Selection, activities, clock_domain, domain_of, power_model, select, voltage_domain
using CalvanaEngine.Vocabulary:
    ActivityName, Class, ClockDomain, PowerModelType, VoltageDomain, declared_symbols
using Test

@testset "catalog" begin
    # Two cores on a die, one cut in four, of class core, running COMPUTE, the second IO as
    # well; a memory stack on its own rail and model, running IO; a heatsink, under an ambient
    # held at a fixed temperature. VC_SPARE and SPARE are declared and on no tile.
    description = parse_config("""
        vocabulary:
          voltage_domains: [VC_CORE, VC_IO, VC_SPARE]
          clock_domains: [CLK]
          classes: [core]
          power_models: [cmos, dram]
          activities: [COMPUTE, IO, SPARE]
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        stack:
          - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
          - {layer: SINK, material: copper, thickness: 5, on: DIE}
          - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
        activities: {IO: "/S0/C0/CORE_1"}
        tree:
          - socket: S0
            voltage_domain: VC_CORE
            clock_domain: CLK
            power_model: cmos
            activity: COMPUTE
            contains:
              - chiplet: C0
                contains: [{block: CORE_0, class: core}, {block: CORE_1, class: core}]
              - {block: HBM_0, voltage_domain: VC_IO, power_model: dram, activity: [IO]}
        """)
    floorplan = parse_floorplan("""
        floorplan:
          - {layer: AMBIENT, extent: [0, 0, 20, 10]}
          - {layer: SINK, extent: [0, 0, 20, 10]}
          - layer: DIE
            extent: [0, 0, 20, 10]
            contains:
              - {path: /S0/C0/CORE_0, footprint: [1, 1, 5, 7]}
              - {path: /S0/C0/CORE_1, footprint: [6, 1, 10, 7], subdivision: grid_2x2}
              - {path: /S0/HBM_0, footprint: [12, 1, 19, 9]}
        """)
    (; chip, catalog) = @test_logs (:warn, r"`:SPARE`") compile_chip(description, floorplan)

    @testset "the names a compiled chip declares, sorted, as its codes number them" begin
        @test declared_symbols(catalog, ActivityName) == [:COMPUTE, :IO, :SPARE]
        @test declared_symbols(catalog, VoltageDomain) == [:VC_CORE, :VC_IO, :VC_SPARE]
    end

    @testset "the Layers a compiled chip declares, by code, lowest Elevation first" begin
        # not sorted by name, which would put AMBIENT first: entry k is the Layer of code k
        names = declared_symbols(catalog, Layer)
        @test names == [:DIE, :SINK, :AMBIENT]
        @test all(names[layer(chip, t)] == layername(catalog, t) for t in 1:ntiles(chip))
        @test length(names) == nlayers(chip)
    end

    @testset "a Layer hung below the datum is coded first, its Elevation negative" begin
        below = parse_config(
            """
vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  air: {conductivity: 1000, density: .inf, specific_heat: .inf}
stack:
  - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
  - {layer: BASE, material: silicon, thickness: 1.5, below: DIE}
  - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
voltage_domains: {VDD: "**"}
clock_domains: {CLK: "**"}
power_models: {default: "**"}
tree: [{block: CORE}]
"""
        )
        plan = parse_floorplan("""
            floorplan:
              - {layer: AMBIENT, extent: [0, 0, 10, 10]}
              - {layer: BASE, extent: [0, 0, 10, 10]}
              - layer: DIE
                extent: [0, 0, 10, 10]
                contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
            """)
        compiled = compile_chip(below, plan)
        @test declared_symbols(compiled.catalog, Layer) == [:BASE, :DIE, :AMBIENT]
        @test [layer_properties(compiled.chip, k).elevation for k in 1:3] ≈ [-1.5, 0.0, 0.7]
    end

    @testset "the names a Stack and a description declare, sorted" begin
        @test declared_symbols(description.stack, Layer) == [:AMBIENT, :DIE, :SINK]
        @test declared_symbols(description.stack, Material) == [:air, :copper, :silicon]
        @test declared_symbols(description, Layer) == [:AMBIENT, :DIE, :SINK]
        @test declared_symbols(description, Material) == [:air, :copper, :silicon]
        @test declared_symbols(description, VoltageDomain) == [:VC_CORE, :VC_IO, :VC_SPARE]
    end

    @testset "describe writes a code as its name, its kind and the code, for a message" begin
        @test describe(catalog, ActivityName, 2) == "IO (Activity 2)"
        @test describe(catalog, VoltageDomain, 1) == "VC_CORE (voltage domain 1)"
        @test describe(catalog, ClockDomain, 1) == "CLK (clock domain 1)"
        @test describe(catalog, PowerModelType, 2) == "dram (power model 2)"
        @test describe(catalog, Class, 1) == "core (class 1)"
        # A bare number is a Tile: its Leaf and Layer, or its Layer alone where it has no Leaf.
        @test describe(catalog, 1) == "$(string(leafpath(catalog, 1))) on DIE (Tile 1)"
        leafless = findfirst(isnothing, [leafpath(catalog, t) for t in 1:ntiles(chip)])
        @test describe(catalog, leafless) ==
            "$(layername(catalog, leafless)) (Tile $(leafless))"
        @test describe(nothing, 5) == "Tile 5"
        @test describe(catalog, ntiles(chip) + 1) == "Tile $(ntiles(chip) + 1)"
        # With no catalog, or a code the chip does not declare, only the kind and the code.
        @test describe(nothing, ActivityName, 2) == "Activity 2"
        @test describe(catalog, ActivityName, 4) == "Activity 4"
        @test describe(catalog, ActivityName, 0) == "Activity 0"
    end

    @testset "tiles by path, read from the root with or without its slash" begin
        @test tiles(catalog, "/S0/C0/CORE_1") == [2, 3, 4, 5]
        @test tiles(catalog, "S0/C0") == [1, 2, 3, 4, 5]
        @test tiles(catalog, NodePath("/S0")) == [1, 2, 3, 4, 5, 6]
        @test tiles(catalog, "/S0") isa AbstractVector{Int}
    end

    @testset "tiles by node, and by a selection's nodes together" begin
        @test tiles(catalog, select(description.tree, "S0/C0/*")) == [1, 2, 3, 4, 5]
        cores_and_memory = select(description.tree, Selection("S0/**"; kind=:block))
        @test tiles(catalog, cores_and_memory) == [1, 2, 3, 4, 5, 6]
        @test tiles(catalog, cores_and_memory[1]) == [1]
    end

    @testset "tiles by any layer, with footprints or without" begin
        @test tiles(catalog, :DIE) == [1, 2, 3, 4, 5, 6]
        @test tiles(catalog, :SINK) == [7]
    end

    @testset "tiles by domain, power model or class" begin
        @test tiles(catalog, VoltageDomain(:VC_CORE)) == [1, 2, 3, 4, 5]
        @test tiles(catalog, VoltageDomain(:VC_IO)) == [6]
        @test tiles(catalog, ClockDomain(:CLK)) == [1, 2, 3, 4, 5, 6]
        @test tiles(catalog, PowerModelType(:dram)) == [6]
        @test tiles(catalog, Class(:core)) == [1, 2, 3, 4, 5]
        @test isempty(tiles(catalog, VoltageDomain(:VC_SPARE)))
    end

    @testset "tiles by Activity, by attribute and by membership" begin
        @test tiles(catalog, ActivityName(:COMPUTE)) == [1, 2, 3, 4, 5]
        @test tiles(catalog, ActivityName(:IO)) == [2, 3, 4, 5, 6]
        @test isempty(tiles(catalog, ActivityName(:SPARE)))
    end

    @testset "an unknown name is refused, naming what exists" begin
        @test_throws "`/S0/C0/CORE_9` names no node of the compiled chip; `/S0/C0` holds " *
            "`CORE_0`, `CORE_1`" tiles(catalog, "/S0/C0/CORE_9")
        @test_throws "the root holds `S0`" tiles(catalog, "/S1/C0")
        # the root is no node, and its message once ended on an empty list
        @test_throws "`/` is the root, which is no node; it holds `S0`" tiles(catalog, "/")
        @test_throws "no layer `LID`; it has `AMBIENT`, `DIE`, `SINK`" tiles(catalog, :LID)
        @test_throws "declares no VoltageDomain `:VC_X`" tiles(
            catalog, VoltageDomain(:VC_X)
        )
        @test_throws "declares no ActivityName `:NPU`; it declares `COMPUTE`, `IO`, " *
            "`SPARE`" tiles(catalog, ActivityName(:NPU))
    end

    @testset "what a tile is, by name" begin
        @test leafpath(catalog, 3) == NodePath("/S0/C0/CORE_1")
        @test leafpath(catalog, 7) === nothing
        @test layername(catalog, 7) == :SINK
        @test layername(catalog, 8) == :AMBIENT
        @test voltage_domain(catalog, 6) == VoltageDomain(:VC_IO)
        @test clock_domain(catalog, 1) == ClockDomain(:CLK)
        @test domain_of(catalog, VoltageDomain, 7) === nothing
        @test_throws BoundsError leafpath(catalog, 9)
        @test power_model(catalog, 1) == domain_of(catalog, PowerModelType, 1)
        @test_throws "`Class` is not a domain type" domain_of(catalog, Class, 1)
    end

    @testset "the Activities a tile runs, sorted; none for a tile with no leaf" begin
        @test activities(catalog, 1) == [ActivityName(:COMPUTE)]
        @test activities(catalog, 3) == ActivityName.([:COMPUTE, :IO])
        @test activities(catalog, 6) == [ActivityName(:IO)]
        @test isempty(activities(catalog, 7))
        @test_throws BoundsError activities(catalog, 9)
    end

    @testset "align puts values by name in the order of the codes" begin
        by_code = align(
            catalog, PowerModelType, Dict(:dram => "D", :cmos => "C", :other => "X")
        )
        @test collect(by_code) == ["C", "D"]
        @test by_code[1] == "C"
        @test by_code.chip === chip
        rails = align(catalog, VoltageDomain, Dict(:VC_CORE => 0.9, :VC_IO => 1.2))
        @test collect(rails) == [0.9, 1.2, nothing]
    end

    @testset "align_power_models is align of the power models, with the kind given" begin
        library = Dict(:dram => "D", :cmos => "C", :other => "X")
        models = align_power_models(catalog, library)
        @test collect(models) == collect(align(catalog, PowerModelType, library))
        @test models.chip === chip
        @test_throws "no value for the PowerModelType `:dram`" align_power_models(
            catalog, Dict(:cmos => "C")
        )
    end

    @testset "align refuses a name some tile has and the values lack" begin
        @test_throws "no value for the PowerModelType `:dram`, which tiles of this chip have" align(
            catalog, PowerModelType, Dict(:cmos => "C")
        )
    end

    @testset "a recompiled chip has its own catalog" begin
        again = @test_logs (:warn, r"`:SPARE`") compile_chip(description, floorplan)
        @test again.catalog.chip === again.chip
        @test again.catalog.chip !== chip
    end
end

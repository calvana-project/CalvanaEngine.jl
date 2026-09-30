# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Floorplan: FlatFloorplan
using CalvanaEngine.Geometry: AARect, AARegion
using CalvanaEngine.Paths: NodePath
using Test

@testset "tile indices" begin
    region(west, south, east, north) = AARegion(AARect(west, south, east, north))
    index_of(chip, plan; kwargs...) = CalvanaEngine.Compile._index_tiles(
        CalvanaEngine.Compile._split(FlatFloorplan(parse_floorplan(plan))),
        chip.tree,
        chip.stack;
        kwargs...,
    )
    materials = """
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        """

    # A die with two cores, one cut in four; a heatsink on it, cut in four; an ambient on
    # top holding the memory stack's footprint, so the memory is held at a fixed temperature.
    chip = parse_config(materials * """
                        stack:
                          - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
                          - {layer: SINK, material: copper, thickness: 5, on: DIE}
                          - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
                        tree:
                          - socket: S0
                            contains:
                              - chiplet: C0
                                contains:
                                  - block: CORE_0
                                  - block: CORE_1
                              - block: HBM_0
                        """)
    plan = """
        floorplan:
          - layer: AMBIENT
            extent: [0, 0, 20, 10]
            contains:
              - path: /S0/HBM_0
                footprint: [12, 1, 19, 9]
          - layer: SINK
            extent: [0, 0, 20, 10]
            subdivision: grid_2x2
          - layer: DIE
            extent: [0, 0, 20, 10]
            contains:
              - path: /S0/C0/CORE_1
                footprint: [6, 1, 10, 7]
                subdivision: grid_2x2
              - path: /S0/C0/CORE_0
                footprint: [1, 1, 5, 7]
        """
    index = index_of(chip, plan)

    @testset "leaves in tree order, then layers without footprints, then fixed tiles" begin
        @test index.layers == [fill(:DIE, 5); fill(:SINK, 4); :AMBIENT]
        core_0, core_1, hbm = NodePath.(["/S0/C0/CORE_0", "/S0/C0/CORE_1", "/S0/HBM_0"])
        @test index.leaves == [core_0; fill(core_1, 4); fill(nothing, 4); hbm]
        @test index.regions[1] == region(1, 1, 5, 7)
        @test index.regions[2:5] == [
            region(6, 1, 8, 4), region(8, 1, 10, 4), region(6, 4, 8, 7), region(8, 4, 10, 7)
        ]
        @test index.regions[10] == region(12, 1, 19, 9)
        @test index.nstates == 9
    end

    @testset "every node's tiles are one range in each block, either possibly empty" begin
        tiles(path) = index.node_tiles[NodePath(path)]
        @test tiles("/S0") == (1:5, 10:10)
        @test tiles("/S0/C0") == (1:5, 10:9)
        @test tiles("/S0/C0/CORE_1") == (2:5, 10:9)
        @test tiles("/S0/HBM_0") == (6:5, 10:10)
        @test isempty(last(tiles("/S0/C0"))) && isempty(first(tiles("/S0/HBM_0")))
        @test index.layer_tiles == Dict(:SINK => 6:9)
    end

    @testset "layers go lowest elevation first, a leaf's tiles and layers alike" begin
        stacked = parse_config(
            materials * """
            stack:
              - {layer: DIE_0, material: silicon, thickness: 0.7, datum: true}
              - {layer: LID, material: copper, thickness: 1, on: DIE_1}
              - {layer: DIE_1, material: silicon, thickness: 0.7, on: DIE_0}
              - {layer: SINK, material: copper, thickness: 5, on: LID}
            tree:
              - block: CORE
            """
        )
        three_d = index_of(
            stacked,
            """
            floorplan:
              - layer: SINK
                extent: [0, 0, 10, 10]
              - layer: LID
                extent: [0, 0, 10, 10]
              - layer: DIE_1
                extent: [0, 0, 10, 10]
                contains:
                  - path: /CORE
                    footprint: [0, 0, 4, 4]
              - layer: DIE_0
                extent: [0, 0, 10, 10]
                contains:
                  - path: /CORE
                    footprint: [0, 0, 4, 4]
                    subdivision: grid_2x2
            """,
        )
        @test three_d.layers == [fill(:DIE_0, 4); :DIE_1; :LID; :SINK]
        @test three_d.node_tiles[NodePath("/CORE")] == (1:5, 8:7)
        @test three_d.layer_tiles == Dict(:LID => 6:6, :SINK => 7:7)
        @test three_d.nstates == 7
    end

    @testset "a layer of infinite capacity without footprints comes last" begin
        ambient = index_of(
            chip,
            """
            floorplan:
              - layer: AMBIENT
                extent: [0, 0, 20, 10]
              - layer: SINK
                extent: [0, 0, 20, 10]
                subdivision: grid_2x2
              - layer: DIE
                extent: [0, 0, 20, 10]
                contains:
                  - path: /S0/C0/CORE_0
                    footprint: [1, 1, 5, 7]
                  - path: /S0/C0/CORE_1
                    footprint: [6, 1, 10, 7]
                    subdivision: grid_2x2
                  - path: /S0/HBM_0
                    footprint: [12, 1, 19, 9]
            """,
        )
        @test ambient.layers == [fill(:DIE, 6); fill(:SINK, 4); :AMBIENT]
        @test ambient.nstates == 10
        @test ambient.layer_tiles == Dict(:SINK => 7:10, :AMBIENT => 11:11)
        @test ambient.node_tiles[NodePath("/S0")] == (1:6, 11:10)
    end

    @testset "another order gives other numbers and the same answers by name" begin
        reversed = index_of(
            chip,
            plan;
            leaf_order=tree -> reverse(CalvanaEngine.Compile._tree_order(tree)),
            layer_order=(stack, layers) ->
                reverse(CalvanaEngine.Compile._elevation_order(stack, layers)),
        )
        @test reversed.leaves != index.leaves
        regions_of(index, tiles) = Set(index.regions[tiles])
        for (path, (states, fixed)) in index.node_tiles
            other_states, other_fixed = reversed.node_tiles[path]
            @test regions_of(index, states) == regions_of(reversed, other_states)
            @test regions_of(index, fixed) == regions_of(reversed, other_fixed)
        end
        @test regions_of(index, index.layer_tiles[:SINK]) ==
            regions_of(reversed, reversed.layer_tiles[:SINK])
        @test reversed.nstates == index.nstates
    end

    @testset "an order that separates a node's leaves is refused" begin
        apart(tree) = NodePath.(["/S0/C0/CORE_0", "/S0/HBM_0", "/S0/C0/CORE_1"])
        @test_throws "the leaf order separates the leaves of `/S0/C0`" index_of(
            chip, plan; leaf_order=apart
        )
    end
end

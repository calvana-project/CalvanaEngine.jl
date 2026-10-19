# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_floorplan
using CalvanaEngine.Floorplan: FlatFloorplan
using CalvanaEngine.Geometry: AARect, AARegion, area
using CalvanaEngine.Paths: NodePath
using Test

@testset "split" begin
    split(text) = CalvanaEngine.Compile._split(FlatFloorplan(parse_floorplan(text)))
    region(west, south, east, north) = AARegion(AARect(west, south, east, north))

    # A die with three leaves, one of them subdivided; a heatsink cut in four; an ambient.
    example = split("""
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
        """)

    @testset "a layer with footprints gives each leaf's cells, in the order of its sites" begin
        die = example.leaves[:DIE]
        @test first.(die) == NodePath.(["/S0/C0/CORE_0", "/S0/C0/CORE_1", "/S0/HBM_0"])
        @test die[1].second == [region(1, 1, 5, 7)]
        @test die[2].second == [
            region(6, 1, 8, 4), region(8, 1, 10, 4), region(6, 4, 8, 7), region(8, 4, 10, 7)
        ]
        @test die[3].second == [region(12, 1, 19, 9)]
    end

    @testset "a layer without footprints gives its outline's cells" begin
        @test example.layers[:SINK] == [
            region(0, 0, 10, 5),
            region(10, 0, 20, 5),
            region(0, 5, 10, 10),
            region(10, 5, 20, 10),
        ]
        @test example.layers[:AMBIENT] == [region(0, 0, 20, 10)]
    end

    @testset "each layer is in one of the two, never both" begin
        @test sort!(collect(keys(example.leaves))) == [:DIE]
        @test sort!(collect(keys(example.layers))) == [:AMBIENT, :SINK]
    end

    @testset "a footprint is cut by its own site's subdivision alone" begin
        cut_own = split("""
            floorplan:
              - layer: DIE
                extent: [0, 0, 20, 10]
                contains:
                  - path: /S0/CORE_0
                    footprint: [0, 0, 4, 4]
                    subdivision: grid_2x2
                  - path: /S0/CORE_1
                    footprint: [10, 0, 16, 6]
            """)
        cells = Dict(cut_own.leaves[:DIE])
        @test length(cells[NodePath("/S0/CORE_0")]) == 4
        @test length(cells[NodePath("/S0/CORE_1")]) == 1
    end

    @testset "a layer whose sites only claim area makes its tiles from their remainders" begin
        claimed = split("""
            floorplan:
              - layer: BASE_DIE
                extent: [0, 0, 20, 10]
                contains:
                  - path: /S0/C0
                    extent: [0, 0, 10, 10]
            """)
        @test isempty(claimed.leaves)
        # The layer's outline less the site, then the site: together, the whole outline.
        @test claimed.layers[:BASE_DIE] == [region(10, 0, 20, 10), region(0, 0, 10, 10)]
    end

    @testset "a site drawn on a layer without footprints is cut by its own subdivision" begin
        # The layer's subdivision cuts its outline less the site; the site's cuts the site.
        sink = split("""
            floorplan:
              - layer: SINK
                extent: [0, 0, 20, 10]
                subdivision: grid_2x2
                contains:
                  - extent: [0, 0, 10, 5]
                    subdivision: grid_3x3
            """)
        # The grid cell the site takes is empty in the layer's remainder, and is dropped.
        cells = sink.layers[:SINK]
        @test length(cells) == 3 + 9
        @test sum(area, cells) ≈ 200
        @test all(cell -> issubset(cell, region(0, 0, 10, 5); tolerance=0), cells[4:end])
        @test all(cell -> isempty(cell ∩ region(0, 0, 10, 5)), cells[1:3])
    end

    @testset "on a layer with footprints a remainder makes no tiles" begin
        die = split("""
            floorplan:
              - layer: DIE
                extent: [0, 0, 20, 10]
                subdivision: grid_2x2
                contains:
                  - extent: [10, 0, 20, 10]
                    subdivision: grid_2x2
                  - path: /S0/CORE_0
                    footprint: [0, 0, 4, 4]
            """)
        @test isempty(die.layers)
        @test only(only(die.leaves[:DIE]).second) == region(0, 0, 4, 4)
    end

    @testset "a footprint of two separate shapes is cut whole" begin
        apart = split("""
            floorplan:
              - layer: DIE
                extent: [0, 0, 20, 10]
                contains:
                  - path: /S0/CORE_0
                    footprint: [[0, 0, 2, 2], [8, 0, 10, 2]]
            """)
        @test only(apart.leaves[:DIE]).second ==
            [AARegion(AARect(0, 0, 2, 2), AARect(8, 0, 10, 2))]
    end
end

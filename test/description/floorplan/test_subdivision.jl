# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: emit_floorplan, parse_floorplan
using CalvanaEngine.Floorplan: Subdivision
using Test

@testset "a subdivision is one of the engine's schemes" begin
    @testset "each scheme the engine defines can be built" begin
        @test Subdivision(:grid_2x2).name === :grid_2x2
        @test Subdivision(:grid_3x3) == Subdivision(:grid_3x3)
        @test Subdivision(:grid_2x2) != Subdivision(:grid_3x3)
    end

    @testset "any other name is refused, naming the schemes there are" begin
        @test_throws "the engine cannot cut by the subdivision `:grid_2x3`; it can cut by " *
            "`:grid_2x2`, `:grid_3x3`" Subdivision(:grid_2x3)
    end

    @testset "a floorplan names a scheme, and writes it back" begin
        text = """
        floorplan:
          - layer: SINK
            extent: [0, 0, 10, 10]
            subdivision: grid_3x3
        """
        floorplan = parse_floorplan(text)
        @test floorplan.layers[:SINK].subdivision == Subdivision(:grid_3x3)
        @test emit_floorplan(floorplan) == text
    end

    @testset "an unknown name in a floorplan is refused where it is written" begin
        @test_throws "the `subdivision:` of layer `SINK`: the engine cannot cut by the " *
            "subdivision `:quarters`" parse_floorplan("""
floorplan:
  - layer: SINK
    extent: [0, 0, 10, 10]
    subdivision: quarters
""")
    end

    @testset "a count is not a scheme" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: SINK
            extent: [0, 0, 10, 10]
            subdivision: 4
        """)
    end
end

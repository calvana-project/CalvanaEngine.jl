# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, MX, NORTH_WEST, SOUTH_WEST
using CalvanaEngine.Floorplan: ChipFloorplan, Site, scale!
using CalvanaEngine.Format: emit_floorplan, parse_floorplan
using CalvanaEngine.Floorplan: Subdivision
using Test

@testset "writing a floorplan" begin
    @testset "a bound leaf writes its path and its region" begin
        die = Site(; extent=AARect(0, 0, 8, 8))
        push!(die, Site(; path="/S0/CORE_0", footprint=AARect(0, 0, 3, 5)))
        @test emit_floorplan(ChipFloorplan(; layers=Dict(:DIE_0 => die))) == """
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
            contains:
              - path: /S0/CORE_0
                footprint: [0, 0, 3, 5]
        """
    end

    @testset "a default is left out, so a document says what was set" begin
        die = _plane()
        push!(die, Site(; path="A", footprint=AARect(0, 0, 3, 5)))
        written = emit_floorplan(_one_layer(die))
        @test !occursin("origin:", written)
        @test !occursin("orientation:", written)
        @test !occursin("vertical_coupling:", written)
        @test !occursin("vocabulary:", written)
    end

    @testset "an unbound site is written without a path" begin
        die = _plane()
        outline = Site(; extent=AARect(30, 0, 50, 30))
        push!(outline, Site(; path="/S1/HBM_0", footprint=AARect(0, 0, 8, 10)))
        push!(die, outline)
        written = emit_floorplan(_one_layer(die))
        @test occursin("      - extent: [30, 0, 50, 30]\n        contains:\n", written)
        @test emit_floorplan(parse_floorplan(written)) == written
    end

    @testset "an extent is written as declared, boundingbox included" begin
        die = _plane()
        group = Site(; extent=:boundingbox)
        push!(group, Site(; path="/S0/A", footprint=AARect(0, 0, 1, 1)))
        push!(die, group)
        written = emit_floorplan(_one_layer(die))
        @test occursin("extent: boundingbox", written)
        @test emit_floorplan(parse_floorplan(written)) == written
    end

    @testset "a whole number loses the trailing zero its storage carries" begin
        die = _plane()
        push!(die, Site(; path="A", footprint=AARect(0, 0, 3, 5), origin=(6, 1.5)))
        @test occursin("origin: [6, 1.5]", emit_floorplan(_one_layer(die)))
    end

    @testset "a region of several rectangles is written as a list" begin
        die = _plane()
        notched = setdiff(_box(0, 0, 8, 8), _box(0, 6, 2, 8))
        push!(die, Site(; path="A", footprint=notched))
        @test occursin(
            "footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]", emit_floorplan(_one_layer(die))
        )
    end

    @testset "layers are written in the order of their names" begin
        floorplan = ChipFloorplan()
        for name in (:TIM, :DIE, :LID)
            floorplan.layers[name] = Site(; extent=AARect(0, 0, 1, 1))
        end
        written = emit_floorplan(floorplan)
        @test findfirst("DIE", written) <
            findfirst("LID", written) <
            findfirst("TIM", written)
    end

    @testset "the floorplan's settings are written where declared" begin
        floorplan = ChipFloorplan(; adjacency_distance=0.5, tolerance=1e-6)
        written = emit_floorplan(floorplan)
        @test startswith(
            written, "vocabulary:\n  adjacency_distance: 0.5\n  tolerance: 1.0e-6\n"
        )
        again = parse_floorplan(written)
        @test again.adjacency_distance == 0.5
        @test again.tolerance == 1e-6
    end

    @testset "a placement is written as a reference, and its template once" begin
        unit = Site(; name=:ccd, extent=AARect(0, 0, 14, 13.5))
        push!(unit, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5), origin=(0.2, 2.5)))
        die = _plane()
        first = Site(; from=unit, path="/S0/CCD_0", origin=(6, 1.5))
        push!(die, first)
        second = Site(; from=unit, path="/S0/CCD_1", orientation=MX)
        push!(die, second; handle=SOUTH_WEST, of=first, at=NORTH_WEST)
        written = emit_floorplan(_one_layer(die))
        @test count("from: ccd", written) == 2
        @test count("extent: [0, 0, 14, 13.5]", written) == 1
        # A mirrored placement writes the origin its frame sits at.
        @test occursin("origin: [6, 28.5]", written)
        @test occursin("orientation: MX", written)
    end

    @testset "a scaled placement is written out, because it is no longer the template" begin
        unit = Site(; name=:ccd, extent=AARect(0, 0, 10, 10))
        push!(unit, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5), origin=(1, 1)))
        die = _plane()
        push!(die, Site(; from=unit, path="/S0/A"))
        changed = Site(; from=unit, path="/S0/B", origin=(20, 0))
        push!(die, changed)
        scale!(changed, 2; about=SOUTH_WEST)
        written = emit_floorplan(_one_layer(die))
        @test count("from: ccd", written) == 1
        @test occursin("extent: [0, 0, 20, 20]", written)
    end
end

@testset "what writing a floorplan refuses" begin
    @testset "whatever the walk over a layer refuses" begin
        die = _plane()
        push!(die, Site(; footprint=AARect(0, 0, 3, 5)))
        @test_throws "has a footprint" emit_floorplan(_one_layer(die))
        die = _plane()
        push!(die, Site(; path="/A/B", footprint=AARect(0, 0, 3, 5)))
        push!(die, Site(; path="/A/B", footprint=AARect(4, 4, 6, 6)))
        @test_throws "two sites name the node `/A/B`" emit_floorplan(_one_layer(die))
        die = _plane()
        push!(die, Site(; path="/A"))
        @test_throws "states nothing" emit_floorplan(_one_layer(die))
    end

    @testset "a template with no name" begin
        unit = Site(; extent=AARect(0, 0, 10, 10))
        die = _plane()
        push!(die, Site(; from=unit, path="/S0/A"))
        @test_throws "a template has no name" emit_floorplan(_one_layer(die))
    end

    @testset "a template with a frame of its own" begin
        unit = Site(; name=:ccd, extent=AARect(0, 0, 10, 10), origin=(1, 1))
        die = _plane()
        push!(die, Site(; from=unit, path="/S0/A"))
        @test_throws "which its placements carry" emit_floorplan(_one_layer(die))
    end

    @testset "a root with what a layer does not write" begin
        root = Site(; from=Site(; name=:t, extent=AARect(0, 0, 1, 1)))
        @test_throws "which a layer does not write" emit_floorplan(_one_layer(root))
    end

    @testset "a layer's vertical coupling is written in the order held" begin
        floorplan = _one_layer(_plane())
        floorplan.vertical_coupling[:DIE] = [
            AARegion(AARect(10, 0, 20, 10)) => 2, AARegion(AARect(0, 0, 10, 10)) => 0.5
        ]
        @test occursin(
            "    vertical_coupling:\n" *
            "      - region: [10, 0, 20, 10]\n        value: 2\n" *
            "      - region: [0, 0, 10, 10]\n        value: 0.5\n",
            emit_floorplan(floorplan),
        )
    end

    @testset "a vertical coupling the floorplan would not read back is refused" begin
        floorplan = _one_layer(_plane())
        floorplan.vertical_coupling[:TOP] = [AARegion(AARect(0, 0, 1, 1)) => 2]
        @test_throws "names layer `TOP`, which the floorplan does not draw" emit_floorplan(
            floorplan
        )
    end
end

# Tests below are named for the defect they pin.

@testset "two templates with one name were both written, and read back as one" begin
    first = Site(; name=:dup, footprint=AARect(0, 0, 1, 1))
    second = Site(; name=:dup, footprint=AARect(0, 0, 2, 2))
    die = _plane()
    push!(die, Site(; from=first, path="/S/A"))
    push!(die, Site(; from=second, path="/S/B"))
    @test_throws "2 different templates are named `dup`" emit_floorplan(_one_layer(die))
end

@testset "a body layer's subdivision is written on its layer entry" begin
    root = Site(; extent=AARect(-10, -10, 30, 30), subdivision=Subdivision(:grid_2x2))
    written = emit_floorplan(ChipFloorplan(; layers=Dict(:HEATSINK => root)))
    @test written == """
    floorplan:
      - layer: HEATSINK
        extent: [-10, -10, 30, 30]
        subdivision: grid_2x2
    """
    @test emit_floorplan(parse_floorplan(written)) == written
end

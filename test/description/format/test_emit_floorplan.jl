# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    AARect, Footprint, Layer, MX, NORTH_WEST, SOUTH_WEST, Site, WEST, bind!, scale!
using CalvanaEngine.Format: emit_floorplan
using Test

"""A region of one rectangle."""
_box(west, south, east, north) = Footprint(AARect(west, south, east, north))

@testset "emit floorplan" begin
    @testset "a bound leaf writes its path and its region" begin
        plane = Layer(:DIE_0; extent=_box(0, 0, 8, 8))
        push!(plane, _box(0, 0, 3, 5); path="S0/CORE_0")
        @test emit_floorplan(plane) == """
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
            contains:
              - path: S0/CORE_0
                footprint: [0, 0, 3, 5]
        """
    end

    @testset "a default is left out, so a document says what was set" begin
        plane = Layer(:D; extent=_box(0, 0, 8, 8))
        push!(plane, _box(0, 0, 3, 5); path="A")
        written = emit_floorplan(plane)
        @test !occursin("origin:", written)
        @test !occursin("orientation:", written)
        @test !occursin("vertical_coupling:", written)
    end

    @testset "a whole number loses the trailing zero its storage carries" begin
        plane = Layer(:D; extent=_box(0, 0, 8, 8))
        push!(plane, _box(0, 0, 3, 5); path="A", origin=(6, 1.5))
        @test occursin("origin: [6, 1.5]", emit_floorplan(plane))
    end

    @testset "a region of several rectangles writes them as a list" begin
        # The rectangles are the region's normal form, so which appear is a property of the
        # region rather than of how the author drew it.
        plane = Layer(:D; extent=_box(0, 0, 20, 20))
        notched = setdiff(_box(0, 0, 8, 8), _box(0, 6, 2, 8))
        push!(plane, notched; path="A")
        @test occursin("footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]", emit_floorplan(plane))
    end

    @testset "structure survives: a placement writes a reference, not a copy" begin
        unit = Site(; name=:ccd, extent=_box(0, 0, 14, 13.5))
        push!(unit, _box(0, 0, 3, 5); path="CORE_0", origin=(0.2, 2.5))
        plane = Layer(:D; extent=_box(0, 0, 50, 30))
        first = push!(plane, unit; path="SOCKET_0/CCD_0", origin=(6, 1.5))
        push!(
            plane,
            unit;
            path="SOCKET_0/CCD_1",
            orientation=MX,
            handle=SOUTH_WEST,
            of=first,
            at=NORTH_WEST,
        )
        written = emit_floorplan(plane)
        @test occursin("from: ccd", written)
        @test occursin("templates:", written)
        # The unit is written once however many times it is placed.
        @test count("from: ccd", written) == 2
        @test count("extent: [0, 0, 14, 13.5]", written) == 1
        # A mirrored placement writes the origin its frame sits at.
        @test occursin("origin: [6, 28.5]", written)
        @test occursin("orientation: MX", written)
    end

    @testset "a scaled use is written out, because it is no longer that unit" begin
        unit = Site(; name=:ccd, extent=_box(0, 0, 10, 10))
        push!(unit, _box(0, 0, 3, 5); path="CORE_0", origin=(1, 1))
        plane = Layer(:D; extent=_box(0, 0, 50, 30))
        kept = push!(plane, unit; path="A", origin=(0, 0))
        changed = push!(plane, unit; path="B", origin=(20, 0))
        scale!(changed, 2; about=SOUTH_WEST)
        written = emit_floorplan(plane)
        @test count("from: ccd", written) == 1
        @test occursin("extent: [0, 0, 20, 20]", written)
    end

    @testset "an unbound site is refused rather than written as nothing" begin
        plane = Layer(:D; extent=_box(0, 0, 8, 8))
        push!(plane, _box(0, 0, 3, 5))
        @test_throws ArgumentError emit_floorplan(plane)
    end

    @testset "two sites on one path are refused" begin
        # The compiled map holds one site per path, so the second would silently replace the
        # first and the model would be missing a leaf.
        plane = Layer(:D; extent=_box(0, 0, 8, 8))
        push!(plane, _box(0, 0, 3, 5); path="A/B")
        push!(plane, _box(4, 4, 6, 6); path="A/B")
        @test_throws ArgumentError emit_floorplan(plane)
    end

    @testset "a relative path under a placement is distinct per placement" begin
        # The same unit placed twice gives its children two different absolute paths, which
        # is the whole reason a unit carries relative paths.
        unit = Site(; name=:ccd, extent=_box(0, 0, 10, 10))
        push!(unit, _box(0, 0, 3, 5); path="CORE_0", origin=(1, 1))
        plane = Layer(:D; extent=_box(0, 0, 50, 30))
        push!(plane, unit; path="SOCKET_0/CCD_0", origin=(0, 0))
        push!(plane, unit; path="SOCKET_0/CCD_1", origin=(20, 0))
        @test emit_floorplan(plane) isa String
    end

    @testset "a placed unit with no name is refused" begin
        # The author names the unit; the emitter does not invent a name, because a name it
        # derived would change when a placement is deleted.
        unit = Site(; extent=_box(0, 0, 10, 10))
        push!(unit, _box(0, 0, 3, 5); path="CORE_0")
        plane = Layer(:D; extent=_box(0, 0, 50, 30))
        push!(plane, unit; path="A")
        @test_throws ArgumentError emit_floorplan(plane)
    end
end

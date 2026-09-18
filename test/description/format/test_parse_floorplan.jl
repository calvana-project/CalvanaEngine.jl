# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan: AARect, Footprint, MX, MY, Point, R0, template
using CalvanaEngine.Format: parse_floorplan
using CalvanaEngine.Layout: NodePath
using CalvanaEngine.Vocabulary: Subdivision
using Test

"""A region of one rectangle."""
_box(west, south, east, north) = Footprint(AARect(west, south, east, north))

"""The single layer of the floorplan document `text`."""
_layer(text) = only(parse_floorplan(text))

@testset "parse floorplan" begin
    @testset "the empty document is a floorplan with no layers" begin
        @test isempty(parse_floorplan(""))
    end

    @testset "a layer carries its name, its extent and its roots" begin
        plane = _layer("""
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
            contains:
              - path: S0/CORE_0
                footprint: [0, 0, 3, 5]
        """)
        @test plane.name === :DIE_0
        @test plane.extent == _box(0, 0, 8, 8)
        site = only(plane.contains)
        @test site.path == NodePath("S0/CORE_0")
        @test site.footprint == _box(0, 0, 3, 5)
    end

    @testset "a default the writer left out is supplied by the reader" begin
        site = only(_layer("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
        """).contains)
        @test site.origin == Point(0, 0)
        @test site.orientation === R0
        @test site.vertical_coupling == 1
        @test site.extent === nothing
        @test site.subdivision === nothing
    end

    @testset "a path left out names the parent's own node" begin
        # The empty relative path, which is what an entry stating only geometry means.
        site = only(_layer("""
        floorplan:
          - layer: D
            contains:
              - footprint: [0, 0, 3, 5]
        """).contains)
        @test site.path == NodePath("")
    end

    @testset "a whole number is accepted with or without its trailing zero" begin
        # The writer drops the zero and a hand-authored document will have either.
        written = only(_layer("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: [6.0, 1.5]
                footprint: [0, 0, 3.0, 5]
        """).contains)
        @test written.origin == Point(6, 1.5)
        @test written.footprint == _box(0, 0, 3, 5)
    end

    @testset "a region of several rectangles is a list of the four-number form" begin
        site = only(_layer("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]
        """).contains)
        @test site.footprint == Footprint(AARect(0, 0, 2, 6), AARect(2, 0, 8, 8))
    end

    @testset "the pass-through fields reach the site" begin
        site = only(_layer("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
                subdivision: uniform
                vertical_coupling: 0.5
        """).contains)
        @test site.subdivision == Subdivision(:uniform)
        @test site.vertical_coupling == 0.5
    end

    @testset "nesting and a relative path survive the read" begin
        plane = _layer("""
        floorplan:
          - layer: D
            contains:
              - path: S0/IOD
                origin: [21, 1.5]
                extent: [0, 0, 8, 27]
                contains:
                  - path: PHY_SOUTH
                    footprint: [0, 0, 8, 6]
        """)
        die = only(plane.contains)
        @test die.origin == Point(21, 1.5)
        @test die.footprint === nothing
        child = only(die.contains)
        @test child.path == NodePath("PHY_SOUTH")
        @test !child.path.absolute
    end

    @testset "a `from:` records the unit, so two placements are two uses of one site" begin
        plane = _layer("""
        floorplan:
          - layer: D
            contains:
              - path: S0/CCD_0
                origin: [6, 1.5]
                from: ccd
              - path: S0/CCD_1
                origin: [6, 28.5]
                orientation: MX
                from: ccd
        templates:
          ccd:
            extent: [0, 0, 14, 13.5]
            contains:
              - path: CORE_0
                footprint: [0, 0, 3, 5]
        """)
        first_use, second_use = plane.contains
        @test template(first_use) !== nothing
        @test template(first_use) === template(second_use)
        @test second_use.orientation === MX
        # The placement carries the frame; the numbers inside the unit are untouched by it.
        @test template(first_use).extent == _box(0, 0, 14, 13.5)
    end

    @testset "a handle origin resolves to the point it names" begin
        # The same sentence a script writes: my south-west corner on their south-east corner,
        # one clear.
        plane = _layer("""
        floorplan:
          - layer: D
            extent: [0, 0, 50, 30]
            contains:
              - path: A
                origin: [6, 1.5]
                footprint: [0, 0, 14, 13.5]
              - path: B
                origin:
                  handle: SOUTH_WEST
                  of: A
                  at: SOUTH_EAST
                footprint: [0, 0, 8, 27]
        """)
        @test plane.contains[2].origin == Point(20, 1.5)
    end

    @testset "a handle with no `of:` is read on the parent" begin
        plane = _layer("""
        floorplan:
          - layer: D
            extent: [0, 0, 50, 30]
            contains:
              - path: A
                origin:
                  handle: WEST
                  at: WEST
                  offset: [1, 0]
                footprint: [0, 0, 4, 22]
        """)
        @test only(plane.contains).origin == Point(1, 4)
    end

    @testset "a handle origin is read after the site's own orientation" begin
        # A mirrored part turns in place: its named corner still lands where the sentence
        # says, rather than the part dropping by its own width.
        plane = _layer("""
        floorplan:
          - layer: D
            extent: [0, 0, 50, 30]
            contains:
              - path: A
                orientation: MY
                origin:
                  handle: SOUTH_WEST
                  at: SOUTH_WEST
                footprint: [0, 0, 4, 22]
        """)
        @test only(plane.contains).origin == Point(4, 0)
    end

    @testset "an `of:` naming a site written later is refused" begin
        # It has no position yet, so reading it would place against the origin and produce a
        # plausible wrong number rather than an error.
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            extent: [0, 0, 50, 30]
            contains:
              - path: A
                origin:
                  handle: SOUTH_WEST
                  of: B
                  at: SOUTH_EAST
                footprint: [0, 0, 4, 22]
              - path: B
                footprint: [0, 0, 4, 22]
        """)
    end

    @testset "a `from:` naming no unit is refused" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: ccd
        """)
    end

    @testset "units that place each other are refused rather than looped over" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: outer
        templates:
          outer:
            extent: [0, 0, 10, 10]
            contains:
              - path: X
                from: inner
          inner:
            extent: [0, 0, 4, 4]
            contains:
              - path: Y
                from: outer
        """)
    end

    @testset "a placement carrying geometry of its own is refused" begin
        # It would name a different shape from the one the reference says it is.
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: ccd
                footprint: [0, 0, 3, 5]
        templates:
          ccd:
            extent: [0, 0, 14, 13.5]
        """)
    end

    @testset "a site stating nothing is refused" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
        """)
    end

    @testset "a unit writing a path is refused, because the placement carries it" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: ccd
        templates:
          ccd:
            path: CCD
            extent: [0, 0, 14, 13.5]
        """)
    end

    @testset "an unknown section and an unknown key are both refused" begin
        @test_throws ArgumentError parse_floorplan("tree:\n  - socket: S0\n")
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
                gap: 1
        """)
    end

    @testset "a layer entry with no name is refused" begin
        @test_throws ArgumentError parse_floorplan("floorplan:\n  - extent: [0, 0, 8, 8]\n")
    end

    @testset "a malformed region is refused" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3]
        """)
    end

    @testset "a boolean where a number belongs is refused" begin
        # YAML reads `yes` and `True` as booleans, and `true` reaching a coordinate as a 1 is
        # a number the document never wrote.
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
                vertical_coupling: yes
        """)
    end

    @testset "an orientation that is not one of the eight is refused" begin
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                orientation: NORTH
                footprint: [0, 0, 3, 5]
        """)
    end

    @testset "several layers are read as several" begin
        layers = parse_floorplan("""
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
          - layer: TIM_0
            extent: [0, 0, 8, 8]
        """)
        @test [layer.name for layer in layers] == [:DIE_0, :TIM_0]
    end
end

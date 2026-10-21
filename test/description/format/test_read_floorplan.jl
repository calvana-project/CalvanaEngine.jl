# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, MX, MY, Point, R0
using CalvanaEngine.Floorplan: ChipFloorplan, extent, haspath, template
using CalvanaEngine.Format: load_floorplan, parse_floorplan
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Floorplan: Subdivision
using Test

"""The root of the one layer of the floorplan document `text`."""
_root(text) = only(values(parse_floorplan(text).layers))

@testset "reading a floorplan" begin
    @testset "the empty document is a floorplan with no layers" begin
        floorplan = parse_floorplan("")
        @test floorplan isa ChipFloorplan
        @test isempty(floorplan.layers)
    end

    @testset "a layer is a root site under the layer's name" begin
        floorplan = parse_floorplan("""
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
            contains:
              - path: /S0/CORE_0
                footprint: [0, 0, 3, 5]
        """)
        root = floorplan.layers[:DIE_0]
        @test !haspath(root)
        @test root.origin == Point(0, 0)
        @test root.extent == _box(0, 0, 8, 8)
        site = only(root.contains)
        @test site.path == NodePath("/S0/CORE_0")
        @test site.footprint == _box(0, 0, 3, 5)
    end

    @testset "several layers are read as several" begin
        floorplan = parse_floorplan("""
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
          - layer: TIM_0
            extent: [0, 0, 8, 8]
        """)
        @test sort!(collect(keys(floorplan.layers))) == [:DIE_0, :TIM_0]
    end

    @testset "a left-out field takes its default" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
        """).contains)
        @test site.origin == Point(0, 0)
        @test site.orientation === R0
        @test site.extent === nothing
        @test site.subdivision === nothing
    end

    @testset "a site with no path is unbound, and names no node" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - extent: [0, 0, 10, 10]
                contains:
                  - path: /S0/A
                    footprint: [0, 0, 3, 5]
        """).contains)
        @test !haspath(site)
        @test site.path === nothing
        @test haspath(only(site.contains))
    end

    @testset "an extent may be the word boundingbox" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - extent: boundingbox
                contains:
                  - path: /S0/A
                    origin: [2, 2]
                    footprint: [0, 0, 3, 5]
        """).contains)
        @test site.extent === :boundingbox
        @test extent(site) == _box(2, 2, 5, 7)
    end

    @testset "a whole number is accepted with or without its trailing zero" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: [6.0, 1.5]
                footprint: [0, 0, 3.0, 5]
        """).contains)
        @test site.origin == Point(6, 1.5)
        @test site.footprint == _box(0, 0, 3, 5)
    end

    @testset "a region of several rectangles is a list of the four-number form" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]
        """).contains)
        @test site.footprint == AARect(0, 0, 2, 6) ∪ AARect(2, 0, 8, 8)
    end

    @testset "the other fields reach the site" begin
        site = only(_root("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
                subdivision: grid_2x2
        """).contains)
        @test site.subdivision == Subdivision(:grid_2x2)
    end

    @testset "a layer's vertical coupling is read as its regions and their multipliers" begin
        floorplan = parse_floorplan("""
        floorplan:
          - layer: D
            extent: [0, 0, 10, 10]
            vertical_coupling:
              - region: [0, 0, 5, 5]
                value: 2
              - {region: [[5, 0, 6, 1], [6, 0, 7, 1]], value: 0.5}
          - layer: E
            extent: [0, 0, 10, 10]
        """)
        @test floorplan.vertical_coupling[:D] ==
            [AARegion(AARect(0, 0, 5, 5)) => 2.0, AARegion(AARect(5, 0, 7, 1)) => 0.5]
        @test !haskey(floorplan.vertical_coupling, :E)
    end

    @testset "nesting and a relative path survive the read" begin
        die = only(_root("""
        floorplan:
          - layer: D
            contains:
              - path: /S0/IOD
                origin: [21, 1.5]
                extent: [0, 0, 8, 27]
                contains:
                  - path: PHY_SOUTH
                    footprint: [0, 0, 8, 6]
        """).contains)
        @test die.origin == Point(21, 1.5)
        child = only(die.contains)
        @test child.path == NodePath("PHY_SOUTH")
        @test !child.path.absolute
    end

    @testset "a `from:` records the template, so two placements share one site" begin
        root = _root("""
        floorplan:
          - layer: D
            contains:
              - path: /S0/CCD_0
                origin: [6, 1.5]
                from: ccd
              - path: /S0/CCD_1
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
        first_use, second_use = root.contains
        @test template(first_use) !== nothing
        @test template(first_use) === template(second_use)
        @test template(first_use).name === :ccd
        @test second_use.orientation === MX
        @test template(first_use).extent == _box(0, 0, 14, 13.5)
    end

    @testset "a template may be a placement of another" begin
        root = _root("""
        floorplan:
          - layer: D
            contains:
              - path: /S0/A
                from: renamed
        templates:
          core:
            footprint: [0, 0, 1, 1]
          renamed:
            from: core
        """)
        placed = only(root.contains)
        @test template(template(placed)).name === :core
    end

    @testset "a handle origin resolves to the point it names" begin
        root = _root("""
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
        @test root.contains[2].origin == Point(20, 1.5)
    end

    @testset "a handle with no `of:` is read on the parent" begin
        root = _root("""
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
        @test only(root.contains).origin == Point(1, 4)
    end

    @testset "a number offset is a clearance along the handles' direction" begin
        root = _root("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: [6, 1.5]
                footprint: [0, 0, 4, 2]
              - path: B
                origin: {handle: SOUTH_WEST, of: A, at: SOUTH_EAST, offset: 1}
                footprint: [0, 0, 4, 2]
        """)
        @test root.contains[2].origin == Point(11, 1.5)
    end

    @testset "a handle origin is read after the site's own orientation" begin
        root = _root("""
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
        @test only(root.contains).origin == Point(4, 0)
    end

    @testset "a site may be placed against a sibling written after it" begin
        # Order among siblings carries nothing; the reader adds them in the order the `of:`
        # references require.
        root = _root("""
        floorplan:
          - layer: D
            contains:
              - path: B
                origin: {handle: SOUTH_WEST, of: A, at: SOUTH_EAST}
                footprint: [0, 0, 4, 2]
              - path: A
                origin: [6, 1.5]
                footprint: [0, 0, 4, 2]
        """)
        by_path = Dict(string(site.path) => site for site in root.contains)
        @test by_path["B"].origin == Point(10, 1.5)
    end

    @testset "the floorplan's own settings are read" begin
        floorplan = parse_floorplan("""
        vocabulary:
          adjacency_distance: 0.5
          tolerance: 1.0e-6
        floorplan: []
        """)
        @test floorplan.adjacency_distance == 0.5
        @test floorplan.tolerance == 1.0e-6
        undeclared = parse_floorplan("floorplan: []\n")
        @test undeclared.adjacency_distance == Inf
        @test undeclared.tolerance === nothing
    end

    @testset "a file is read as its text is" begin
        text = "floorplan:\n  - layer: D\n    extent: [0, 0, 1, 1]\n"
        file = joinpath(mktempdir(), "floorplan.yaml")
        write(file, text)
        @test load_floorplan(file).layers[:D].extent ==
            parse_floorplan(text).layers[:D].extent
    end
end

@testset "what reading a floorplan refuses" begin
    @testset "an `of:` naming no sibling" begin
        @test_throws "names no site beside it" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: {handle: SOUTH_WEST, of: B, at: SOUTH_EAST}
                footprint: [0, 0, 4, 22]
        """)
    end

    @testset "siblings placed against each other in a cycle" begin
        @test_throws "in a cycle: `A` → `B` → `A`" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: {handle: WEST, of: B, at: EAST}
                footprint: [0, 0, 1, 1]
              - path: B
                origin: {handle: WEST, of: A, at: EAST}
                footprint: [0, 0, 1, 1]
        """)
    end

    @testset "a `from:` naming no template" begin
        @test_throws "names no template" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: ccd
        """)
    end

    @testset "templates that place each other" begin
        @test_throws "placed inside itself" parse_floorplan("""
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

    @testset "a placement carrying geometry of its own" begin
        for field in ("footprint: [0, 0, 3, 5]", "extent: [0, 0, 3, 5]")
            @test_throws "cannot also carry" parse_floorplan("""
            floorplan:
              - layer: D
                contains:
                  - path: A
                    from: ccd
                    $(field)
            templates:
              ccd:
                extent: [0, 0, 14, 13.5]
            """)
        end
        @test_throws "writes both `from:` and `contains:`" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                from: ccd
                contains:
                  - path: B
                    footprint: [0, 0, 1, 1]
        templates:
          ccd:
            extent: [0, 0, 14, 13.5]
        """)
    end

    @testset "a site that states nothing" begin
        @test_throws "states nothing" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
        """)
    end

    @testset "an absolute path outside the node above it, when the document is read" begin
        @test_throws "`/S0/C1/CORE_1` does not start with `/S0/C0`" parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/C0
                extent: [0, 0, 20, 20]
                contains:
                  - path: /S0/C1/CORE_1
                    footprint: [0, 0, 4, 6]
        """)
    end

    @testset "two sites naming one node, when the document is read" begin
        @test_throws "two sites name the node `/S0/C0/CORE_0`" parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/C0
                contains:
                  - path: CORE_0
                    footprint: [0, 0, 4, 6]
              - path: /S0/C0/CORE_0
                footprint: [10, 10, 14, 16]
        """)
    end

    @testset "a footprint on an unbound site" begin
        @test_throws "has a footprint and no `path:`" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - footprint: [0, 0, 3, 5]
        """)
    end

    @testset "the empty path" begin
        @test_throws "the empty path names no node" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: ""
                footprint: [0, 0, 3, 5]
        """)
    end

    @testset "a template writing what its placements carry" begin
        for field in ("path: CCD", "origin: [1, 1]", "orientation: MX")
            @test_throws "which its placements carry" parse_floorplan("""
            floorplan:
              - layer: D
                contains:
                  - path: A
                    from: ccd
            templates:
              ccd:
                $(field)
                extent: [0, 0, 14, 13.5]
            """)
        end
    end

    @testset "an unknown section and an unknown key" begin
        @test_throws "unknown section: `tree`" parse_floorplan("tree:\n  - socket: S0\n")
        @test_throws "unknown key: `gap`" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3, 5]
                gap: 1
        """)
        @test_throws "unknown key: `spacing`" parse_floorplan("""
        vocabulary:
          spacing: 1
        """)
    end

    @testset "a layer entry with no name" begin
        @test_throws "names no layer" parse_floorplan(
            "floorplan:\n  - extent: [0, 0, 8, 8]\n"
        )
    end

    @testset "a malformed region" begin
        @test_throws "four numbers" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                footprint: [0, 0, 3]
        """)
    end

    @testset "a boolean where a number belongs" begin
        # `true` reaching a coordinate as a 1 would be a number the document never wrote.
        @test_throws "is the boolean `true`, not a number" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                origin: [0, True]
                footprint: [0, 0, 3, 5]
        """)
    end

    @testset "an orientation that is not one of the eight" begin
        @test_throws "`NORTH`" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - path: A
                orientation: NORTH
                footprint: [0, 0, 3, 5]
        """)
    end

    @testset "an extent word other than boundingbox" begin
        @test_throws "the one word it knows" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              - extent: bounds
        """)
    end

    @testset "a negative setting" begin
        @test_throws "cannot be negative" parse_floorplan("""
        vocabulary:
          adjacency_distance: -1
        """)
    end
end

# Tests below are named for the defect they pin.

@testset "a negative vertical coupling was accepted" begin
    @test_throws "must be finite and not negative" parse_floorplan("""
    floorplan:
      - layer: D
        extent: [0, 0, 3, 5]
        vertical_coupling: [{region: [0, 0, 3, 5], value: -5}]
    """)
end

@testset "a vertical coupling of 0 is read, with a warning" begin
    @test_logs (:warn, r"cancels vertical conduction") parse_floorplan("""
    floorplan:
      - layer: D
        extent: [0, 0, 3, 5]
        vertical_coupling: [{region: [0, 0, 3, 5], value: 0}]
    """)
end

@testset "a vertical coupling on an unbound site was read and then dropped" begin
    # A coupling belongs to an area of a layer, so a site may not write one, bound or not.
    for site in ("- {extent: [0, 0, 5, 5]", "- {path: /S0/C0, extent: [0, 0, 5, 5]")
        @test_throws "vertical_coupling" parse_floorplan("""
        floorplan:
          - layer: D
            contains:
              $(site), vertical_coupling: 3}
        """)
    end
end

@testset "an entry of a vertical coupling missing its region or value" begin
    for entry in
        ("{value: 2}", "{region: [0, 0, 1, 1]}", "{region: [0, 0, 1, 1], value: 2, x: 1}")
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: D
            vertical_coupling: [$(entry)]
        """)
    end
    @test_throws "entry 1 of the `vertical_coupling:` of layer `D` has no `region:`" parse_floorplan(
        """
        floorplan:
          - layer: D
            vertical_coupling: [{value: 2}]
        """
    )
end

@testset "a site holding only an outline and children could not be read publicly" begin
    # The reader now makes every entry with `Site` and adds it with `push!`, so an outline
    # holding children is an ordinary site.
    site = only(_root("""
    floorplan:
      - layer: D
        contains:
          - extent: [0, 0, 10, 10]
            contains:
              - path: /S0/A
                footprint: [0, 0, 1, 1]
    """).contains)
    @test site.extent == _box(0, 0, 10, 10)
    @test length(site.contains) == 1
end

@testset "an error in an `offset:` named the `origin:` instead" begin
    @test_throws "the `offset:` of the `origin:`" parse_floorplan("""
    floorplan:
      - layer: D
        contains:
          - path: A
            origin: {handle: WEST, at: WEST, offset: [true, 0]}
            footprint: [0, 0, 1, 1]
    """)
end

@testset "a layer written twice was read as the last one" begin
    @test_throws "writes the layer `D` twice" parse_floorplan("""
    floorplan:
      - layer: D
        extent: [0, 0, 1, 1]
      - layer: D
        extent: [0, 0, 2, 2]
    """)
end

@testset "a template written twice was read as the last one" begin
    @test_throws "`templates` writes the key `ccd` twice" parse_floorplan("""
    templates:
      ccd:
        extent: [0, 0, 1, 1]
      ccd:
        extent: [0, 0, 2, 2]
    """)
end

@testset "a body layer's subdivision is read from its layer entry" begin
    floorplan = parse_floorplan("""
    floorplan:
      - layer: HEATSINK
        extent: [-10, -10, 30, 30]
        subdivision: grid_2x2
    """)
    @test floorplan.layers[:HEATSINK].subdivision == Subdivision(:grid_2x2)
end

@testset "a layer's subdivision is read beside sites naming nodes" begin
    floorplan = parse_floorplan("""
    floorplan:
      - layer: DIE
        extent: [0, 0, 10, 10]
        subdivision: grid_2x2
        contains:
          - path: /S0/CORE_0
            footprint: [0, 0, 3, 5]
    """)
    @test floorplan.layers[:DIE].subdivision == Subdivision(:grid_2x2)
end

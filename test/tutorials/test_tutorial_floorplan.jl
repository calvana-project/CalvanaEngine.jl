# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test
using CalvanaEngine: ChipFloorplan, emit_floorplan, load_floorplan, parse_floorplan
using CalvanaEngine.Floorplan:
    Site, extent, footprint, geometry, haspath, template, translate!, validate_floorplan
using CalvanaEngine.Geometry:
    AARect,
    AARegion,
    Point,
    R0,
    R180,
    SOUTH_EAST,
    SOUTH_WEST,
    area,
    boundingbox,
    handle_point,
    transform,
    translate
using CalvanaEngine.Paths: NodePath

@testset "tutorial: a die laid out with a template, placed twice by handle" begin
    # A region of a site, carried into its parent's frame: origin + orientation(p).
    in_parent(region, site) = translate(transform(region, site.orientation), site.origin)
    # Two regions cover the same points, up to the rounding of their coordinates.
    same_region(a, b) = area(setdiff(a, b)) + area(setdiff(b, a)) < 1e-9
    # Every core footprint on a layer, in the global frame, keyed by placement and core.
    core_footprints(root) = Dict(
        (placement.path, core.path) =>
            in_parent(in_parent(footprint(core), core), placement) for
        placement in root.contains for core in geometry(placement).contains
    )

    # ------------------------------------------------------------------------------------
    # Build the floorplan in Julia.
    # ------------------------------------------------------------------------------------

    # The reusable unit: a chiplet outline with two cores, their paths relative.
    ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 13.5))
    push!(ccd, Site(; path="CORE_0", footprint=AARect(0.2, 2.5, 3.2, 7.5)))
    push!(ccd, Site(; path="CORE_1", footprint=AARect(3.6, 2.5, 6.6, 7.5)))

    # One layer, its outline declared.
    floorplan = ChipFloorplan(; adjacency_distance=0.5)
    die = floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 40, 20))

    # The first placement goes in the die's south-west corner, one unit in from each edge.
    ccd_0 = Site(; from=ccd, path="/S0/CCD_0")
    push!(die, ccd_0; handle=SOUTH_WEST, at=SOUTH_WEST, offset=(1, 1))

    # The second is turned half way round, its south-west corner two units east of the
    # first's south-east corner.
    ccd_1 = Site(; from=ccd, path="/S0/CCD_1", orientation=R180)
    push!(die, ccd_1; handle=SOUTH_WEST, of=ccd_0, at=SOUTH_EAST, offset=2)

    @testset "a template placed by handle gets the origin the handles name" begin
        @test ccd_0.origin == Point(1, 1)
        @test ccd_0.orientation == R0
    end

    @testset "a handle names the same side of a part whichever way it faces" begin
        # Turned R180, the unit's box runs from (-14, -13.5) to (0, 0); its south-west
        # corner goes on (15, 1) + (2, 0), so the origin is (17, 1) - (-14, -13.5).
        @test ccd_1.origin == Point(31, 14.5)
        @test ccd_1.orientation == R180
        claim = in_parent(extent(ccd_1), ccd_1)
        @test handle_point(claim, SOUTH_WEST) == Point(17, 1)
    end

    @testset "push! inserts the site itself, in the order added" begin
        @test die.contains[1] === ccd_0
        @test die.contains[2] === ccd_1
    end

    @testset "a placement shows its template's geometry in its own frame" begin
        @test template(ccd_0) === ccd
        @test template(ccd_1) === ccd
        @test geometry(ccd_1) === ccd
        @test extent(ccd_0) == AARegion(AARect(0, 0, 14, 13.5))
        @test extent(ccd_1) == extent(ccd)
        @test footprint(ccd_0) === nothing
    end

    @testset "the template itself stays where it was written" begin
        @test ccd.origin == Point(0, 0)
        @test ccd.orientation == R0
        @test !haspath(ccd)
    end

    @testset "paths inside a template stay relative; each placement carries its own" begin
        @test ccd_0.path == NodePath("/S0/CCD_0")
        @test ccd_1.path == NodePath("/S0/CCD_1")
        @test [site.path for site in ccd.contains] == [NodePath("CORE_0"), NodePath("CORE_1")]
        @test !any(site.path.absolute for site in ccd.contains)
    end

    @testset "a finished floorplan passes its checks" begin
        @test validate_floorplan(floorplan) === floorplan
        @test floorplan.adjacency_distance == 0.5
    end

    # ------------------------------------------------------------------------------------
    # Write it out, and read it back.
    # ------------------------------------------------------------------------------------

    text = emit_floorplan(floorplan)

    @testset "a handle placement is written as the origin it resolved to" begin
        @test occursin("origin: [1, 1]", text)
        @test occursin("origin: [31, 14.5]", text)
        @test !occursin("handle", text)
        @test !occursin("of:", text)
    end

    @testset "the template is written once, and each placement names it" begin
        @test occursin("templates:\n  ccd:\n", text)
        @test count("extent: [0, 0, 14, 13.5]", text) == 1
        @test count("from: ccd", text) == 2
        @test occursin("path: CORE_0\n", text)
        @test occursin("path: /S0/CCD_1\n", text)
    end

    @testset "defaults are left out, and what was set is written" begin
        @test occursin("orientation: R180", text)
        @test !occursin(r"\bR0\b", text)
        @test !occursin("vertical_coupling", text)
        @test !occursin("tolerance", text)
        @test occursin("adjacency_distance: 0.5", text)
        @test occursin("extent: [0, 0, 40, 20]", text)
    end

    read_back = parse_floorplan(text)

    @testset "what is written reads back with its settings" begin
        @test read_back.adjacency_distance == 0.5
    end

    @testset "a second round writes the same text" begin
        @test emit_floorplan(read_back) == text
    end

    @testset "the read-back placements share one template" begin
        placed_0, placed_1 = read_back.layers[:DIE].contains
        @test template(placed_0) !== nothing
        @test template(placed_0) === template(placed_1)
        @test placed_1.origin == Point(31, 14.5)
    end

    @testset "a file written with the text loads to the same floorplan" begin
        mktempdir() do dir
            path = joinpath(dir, "floorplan.yaml")
            write(path, text)
            @test emit_floorplan(load_floorplan(path)) == text
        end
    end

    @testset "the layout written by hand with handles reads to the same floorplan" begin
        # CCD_1 comes first here, though it is placed against CCD_0.
        by_hand = parse_floorplan("""
            vocabulary:
              adjacency_distance: 0.5
            templates:
              ccd:
                extent: [0, 0, 14, 13.5]
                contains:
                  - path: CORE_0
                    footprint: [0.2, 2.5, 3.2, 7.5]
                  - path: CORE_1
                    footprint: [3.6, 2.5, 6.6, 7.5]
            floorplan:
              - layer: DIE
                extent: [0, 0, 40, 20]
                contains:
                  - path: /S0/CCD_1
                    origin: {handle: SOUTH_WEST, of: /S0/CCD_0, at: SOUTH_EAST, offset: 2}
                    orientation: R180
                    from: ccd
                  - path: /S0/CCD_0
                    origin: {handle: SOUTH_WEST, at: SOUTH_WEST, offset: [1, 1]}
                    from: ccd
            """)
        @test emit_floorplan(by_hand) == text
    end

    @testset "moving a part afterwards does not move what was placed against it" begin
        placed_0, placed_1 = read_back.layers[:DIE].contains
        translate!(placed_0, (0, 3))
        @test placed_0.origin == Point(1, 4)
        @test placed_1.origin == Point(31, 14.5)
        # moving a placement changes only its frame, and it stays a placement
        @test template(placed_0) !== nothing
    end

    # ------------------------------------------------------------------------------------
    # Ask the layout questions about regions.
    # ------------------------------------------------------------------------------------

    @testset "the layer's outline is the extent it declares" begin
        @test extent(die) == AARegion(AARect(0, 0, 40, 20))
        @test area(extent(die)) == 800
    end

    @testset "each placement claims its template's extent where it was placed" begin
        claim_0 = in_parent(extent(ccd_0), ccd_0)
        claim_1 = in_parent(extent(ccd_1), ccd_1)
        @test same_region(claim_0, AARect(1, 1, 15, 14.5))
        @test same_region(claim_1, AARect(17, 1, 31, 14.5))
        @test isempty(claim_0 ∩ claim_1)
        @test area(claim_0 ∪ claim_1) ≈ 2 * 14 * 13.5
        @test boundingbox(claim_0 ∪ claim_1) == AARect(1, 1, 31, 14.5)
        @test isempty(setdiff(claim_0 ∪ claim_1, extent(die)))
    end

    @testset "the same core of each placement lands in a different place" begin
        cores = core_footprints(die)
        s0 = NodePath("/S0/CCD_0")
        s1 = NodePath("/S0/CCD_1")
        @test same_region(cores[(s0, NodePath("CORE_0"))], AARect(1.2, 3.5, 4.2, 8.5))
        @test same_region(cores[(s0, NodePath("CORE_1"))], AARect(4.6, 3.5, 7.6, 8.5))
        # turned R180 about the placement's origin (31, 14.5)
        @test same_region(cores[(s1, NodePath("CORE_0"))], AARect(27.8, 7, 30.8, 12))
        @test same_region(cores[(s1, NodePath("CORE_1"))], AARect(24.4, 7, 27.4, 12))
    end

    @testset "a region query finds the cores in the east half of the die" begin
        east = AARect(20, 0, 40, 20)
        cores = core_footprints(die)
        in_east = Set(key for (key, region) in cores if area(region ∩ east) > 0)
        @test in_east == Set([
            (NodePath("/S0/CCD_1"), NodePath("CORE_0")),
            (NodePath("/S0/CCD_1"), NodePath("CORE_1")),
        ])
        occupied = reduce(∪, values(cores))
        @test area(occupied) ≈ 4 * 3 * 5
        @test area(setdiff(extent(die), occupied)) ≈ 800 - 60
    end
end

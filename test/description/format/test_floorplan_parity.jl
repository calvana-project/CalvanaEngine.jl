# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect, EAST, MX, MY, NORTH_EAST, NORTH_WEST, Point, R180, SOUTH_EAST, SOUTH_WEST, WEST
using CalvanaEngine.Floorplan: ChipFloorplan, Site, template
using CalvanaEngine.Format: emit_floorplan, parse_floorplan
using Test

# What parity establishes is that the artifact re-reads, never that the script can be
# recovered. A loop, a variable pitch and a handle placement have no written form and are not
# meant to survive; templates, nesting and relative paths are, and are what this compares.

"""
Build the seven-die package: four placements of one compute die, two of them mirrored, an
I/O die with an L-shaped region, and two memory stacks placed against the ends of the
interposer.
"""
function _seven_die_package()
    pitch_x, pitch_y = 3.4, 5.4
    ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 13.5))
    for row in 0:1, col in 0:3
        core = Site(;
            path="CORE_$(col + 4row)",
            footprint=AARect(0, 0, 3.0, 5.0),
            origin=(0.2 + pitch_x * col, 2.5 + pitch_y * row),
        )
        push!(ccd, core)
    end
    for col in 0:3
        slice = Site(;
            path="L3_SLICE_$(col)",
            footprint=AARect(0, 0, 3.2, 2.0),
            origin=(0.2 + pitch_x * col, 0.2),
        )
        push!(ccd, slice)
    end

    iod = Site(; name=:iod, extent=AARect(0, 0, 8, 27))
    phy_north = _box(0, 21, 2, 27)
    push!(iod, Site(; path="PHY_SOUTH", footprint=AARect(0, 0, 8, 6)))
    push!(iod, Site(; path="PHY_NORTH", footprint=phy_north))
    push!(
        iod, Site(; path="UNCORE/FABRIC", footprint=setdiff(_box(0, 6, 8, 27), phy_north))
    )

    die = Site(; extent=AARect(0, 0, 50, 30))
    ccd0 = Site(; from=ccd, path="SOCKET_0/CCD_0", origin=(6, 1.5))
    push!(die, ccd0)
    ccd1 = Site(; from=ccd, path="SOCKET_0/CCD_1", orientation=MX)
    push!(die, ccd1; handle=SOUTH_WEST, of=ccd0, at=NORTH_WEST)
    iod0 = Site(; from=iod, path="SOCKET_0/IOD")
    push!(die, iod0; handle=SOUTH_WEST, of=ccd0, at=SOUTH_EAST, offset=1)
    ccd2 = Site(; from=ccd, path="SOCKET_0/CCD_2", orientation=MY)
    push!(die, ccd2; handle=SOUTH_WEST, of=iod0, at=SOUTH_EAST, offset=1)
    ccd3 = Site(; from=ccd, path="SOCKET_0/CCD_3", orientation=R180)
    push!(die, ccd3; handle=SOUTH_EAST, of=ccd2, at=NORTH_EAST)
    stack() = AARect(0, 0, 4.0, 22.0)
    push!(
        die,
        Site(; path="SOCKET_0/HBM_0", footprint=stack());
        handle=WEST,
        at=WEST,
        offset=(1, 0),
    )
    push!(
        die,
        Site(; path="SOCKET_0/HBM_1", footprint=stack());
        handle=EAST,
        at=EAST,
        offset=(-1, 0),
    )
    return ChipFloorplan(; layers=Dict(:DIE_PLANE_0 => die))
end

"""The root of the one layer of `floorplan`."""
_only_root(floorplan) = only(values(floorplan.layers))

@testset "floorplan parity" begin
    @testset "a built floorplan writes a document that reads back to the same document" begin
        written = emit_floorplan(_seven_die_package())
        @test emit_floorplan(parse_floorplan(written)) == written
    end

    @testset "the structure worth losing is what comes back" begin
        plane = _only_root(parse_floorplan(emit_floorplan(_seven_die_package())))
        paths = [string(site.path) for site in plane.contains]
        @test paths == [
            "SOCKET_0/CCD_0",
            "SOCKET_0/CCD_1",
            "SOCKET_0/IOD",
            "SOCKET_0/CCD_2",
            "SOCKET_0/CCD_3",
            "SOCKET_0/HBM_0",
            "SOCKET_0/HBM_1",
        ]
        # Four placements of one template come back as four uses of one site, not as copies.
        uses = [template(site) for site in plane.contains if template(site) !== nothing]
        @test length(uses) == 5
        @test length(unique(objectid, uses)) == 2
    end

    @testset "the coordinates a person worked out by hand come back unchanged" begin
        plane = _only_root(parse_floorplan(emit_floorplan(_seven_die_package())))
        by_path = Dict(string(site.path) => site for site in plane.contains)
        # Under `MX` a frame's origin is its north-west corner, which is the number the
        # declarative form had to work out by hand.
        @test by_path["SOCKET_0/CCD_1"].origin == Point(6, 28.5)
        @test by_path["SOCKET_0/CCD_1"].orientation === MX
        @test by_path["SOCKET_0/IOD"].origin == Point(21, 1.5)
        @test by_path["SOCKET_0/CCD_2"].origin == Point(44, 1.5)
        @test by_path["SOCKET_0/CCD_3"].origin == Point(44, 28.5)
        # `WEST` is an edge midpoint, so placing against the end of the interposer centres the
        # stack vertically and the `4` is nobody's arithmetic.
        @test by_path["SOCKET_0/HBM_0"].origin == Point(1, 4)
        @test by_path["SOCKET_0/HBM_1"].origin == Point(45, 4)
    end

    @testset "an L drawn as a difference comes back as the region, not the keystrokes" begin
        plane = _only_root(parse_floorplan(emit_floorplan(_seven_die_package())))
        iod = only(site for site in plane.contains if string(site.path) == "SOCKET_0/IOD")
        fabric = only(
            child for
            child in template(iod).contains if string(child.path) == "UNCORE/FABRIC"
        )
        @test fabric.footprint == setdiff(_box(0, 6, 8, 27), _box(0, 21, 2, 27))
    end

    @testset "a hand-authored document settles on its second writing" begin
        # The first pass is where a document says something the writer would not have said: a
        # default written out, a whole number carrying its zero, an origin that is the one
        # the writer omits.
        authored = """
        floorplan:
          - layer: DIE_0
            extent: [0.0, 0.0, 20.0, 20.0]
            contains:
              - path: S0/A
                origin: [0, 0]
                orientation: R0
                footprint: [0.0, 0.0, 3.0, 5.0]
              - path: S0/B
                origin:
                  handle: SOUTH_WEST
                  of: S0/A
                  at: SOUTH_EAST
                footprint: [0, 0, 4, 5]
        """
        once = emit_floorplan(parse_floorplan(authored))
        @test emit_floorplan(parse_floorplan(once)) == once
        # What the first pass normalised away, stated rather than assumed.
        @test !occursin("orientation:", once)
        @test occursin("extent: [0, 0, 20, 20]", once)
        @test occursin("origin: [3, 0]", once)
    end

    @testset "a document the writer would not write still reads back" begin
        # Two layers, a multi-rectangle region, a subdivision and a vertical coupling --
        # none of which the seven-die package exercises together.
        authored = """
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 20, 20]
            vertical_coupling:
              - {region: [0, 0, 10, 10], value: 0.5}
              - {region: [[10, 0, 12, 4], [12, 0, 20, 4]], value: 2}
            contains:
              - path: S0/A
                footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]
                subdivision: grid_2x2
          - layer: TIM_0
            extent: [0, 0, 20, 20]
            contains:
              - path: S0/A
                footprint: [0, 0, 8, 8]
        """
        once = emit_floorplan(parse_floorplan(authored))
        @test emit_floorplan(parse_floorplan(once)) == once
        @test occursin("subdivision: grid_2x2", once)
        @test occursin(
            "vertical_coupling:\n      - region: [0, 0, 10, 10]\n        value: 0.5", once
        )
        # Two rectangles sharing an edge are one rectangle, as any region is.
        @test occursin("- region: [10, 0, 20, 4]\n        value: 2", once)
    end
end

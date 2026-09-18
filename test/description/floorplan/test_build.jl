# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    AARect,
    CENTRE,
    EAST,
    Footprint,
    Layer,
    MX,
    MY,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Point,
    R0,
    R180,
    SOUTH_EAST,
    SOUTH_WEST,
    Site,
    WEST,
    area,
    bind!,
    bounds,
    extent,
    footprint,
    geometry,
    isbound,
    orient!,
    scale!,
    template,
    translate!
using Test

"""A region of one rectangle, for tests that do not care what shape it is."""
_box(west, south, east, north) = Footprint(AARect(west, south, east, north))

"""A layer big enough that nothing in these tests runs out of room."""
_plane() = Layer(:DIE_PLANE_0; extent=_box(0, 0, 50, 30))

"""A reusable compute unit: an extent larger than what its two parts occupy."""
function _unit(; name=:ccd)
    unit = Site(; name=name, extent=_box(0, 0, 14, 13.5))
    for col in 0:1
        push!(unit, _box(0, 0, 3, 5); path="CORE_$(col)", origin=(0.2 + 3.4col, 2.5))
    end
    return unit
end

@testset "build" begin
    @testset "push! returns the site the parent now holds" begin
        # `of =` and `bind!` both need it, and nothing else about the call is usable.
        plane = _plane()
        site = push!(plane, _box(0, 0, 3, 5); path="A")
        @test site isa Site
        @test plane.contains == [site]
        translate!(site, 1, 1)
        @test plane.contains[1].origin == Point(1, 1)
    end

    @testset "a site placed by handle lands where the handles meet" begin
        plane = _plane()
        hbm = push!(plane, _box(0, 0, 4, 22); handle=WEST, at=WEST, offset=(1, 0))
        # `WEST` is an edge midpoint, so one line also centres it vertically.
        @test hbm.origin == Point(1, 4)
    end

    @testset "`of` defaults to the parent" begin
        plane = _plane()
        against = push!(plane, _box(0, 0, 4, 22); handle=WEST, at=WEST, offset=(1, 0))
        named = push!(
            plane, _box(0, 0, 4, 22); handle=WEST, of=plane, at=WEST, offset=(1, 0)
        )
        @test named.origin == against.origin
    end

    @testset "a site is placed against a sibling where that sibling sits" begin
        plane = _plane()
        first = push!(plane, _box(0, 0, 4, 2); origin=(6, 1.5))
        second = push!(
            plane, _box(0, 0, 4, 2); handle=SOUTH_WEST, of=first, at=SOUTH_EAST, gap=1
        )
        @test second.origin == Point(11, 1.5)
    end

    @testset "a placement is written one way and not two" begin
        plane = _plane()
        @test_throws ArgumentError push!(
            plane, _box(0, 0, 1, 1); origin=(0, 0), handle=WEST, at=WEST
        )
        @test_throws ArgumentError push!(plane, _box(0, 0, 1, 1); handle=WEST)
        @test_throws ArgumentError push!(plane, _box(0, 0, 1, 1); at=WEST)
        @test_throws ArgumentError push!(plane, _box(0, 0, 1, 1); of=plane)
    end

    @testset "a handle target with no extent is an error, not a bounding box" begin
        # A site with children and no extent has a size that depends on where its children
        # are, and its bounding box differs from the extent by whatever it claims and nobody
        # occupies -- so a mirrored placement against it would be silently displaced.
        plane = Layer(:BARE)
        @test_throws ArgumentError push!(plane, _box(0, 0, 1, 1); handle=WEST, at=WEST)
    end

    @testset "placing a unit records a reference to it rather than a copy" begin
        plane = _plane()
        unit = _unit()
        one = push!(plane, unit; path="SOCKET_0/CCD_0", origin=(6, 1.5))
        two = push!(plane, unit; path="SOCKET_0/CCD_1", origin=(6, 16))
        @test template(one) === unit
        @test template(two) === unit
        @test geometry(one) === geometry(two) === unit
        @test length(geometry(one).contains) == 2
    end

    @testset "a mirrored placement is the sentence the unmirrored one uses" begin
        # The handle is read after the orientation, so `my south-west corner on your
        # north-west corner` is `directly above, west edges flush` either way.
        plane = _plane()
        unit = _unit()
        below = push!(plane, unit; path="A", origin=(6, 1.5))
        above = push!(
            plane,
            unit;
            path="B",
            orientation=MX,
            handle=SOUTH_WEST,
            of=below,
            at=NORTH_WEST,
        )
        @test above.origin == Point(6, 28.5)
    end

    @testset "a frame edit leaves a placement a placement" begin
        # The case that matters: a drag in a drawing interface only ever changes an origin,
        # so instances survive a round trip as instances.
        plane = _plane()
        unit = _unit()
        placed = push!(plane, unit; path="A", origin=(6, 1.5))
        translate!(placed, 1, 2)
        @test placed.origin == Point(7, 3.5)
        @test template(placed) === unit
        orient!(placed, R180)
        @test template(placed) === unit
        bind!(placed, "/SOCKET_0/CCD_9")
        @test template(placed) === unit
        @test isbound(placed)
    end

    @testset "an edit that reaches inside takes a copy and drops the reference" begin
        plane = _plane()
        unit = _unit()
        one = push!(plane, unit; path="A", origin=(0, 0))
        two = push!(plane, unit; path="B", origin=(20, 0))
        scale!(one, 2; about=SOUTH_WEST)
        @test template(one) === nothing
        @test template(two) === unit
        # The unit itself is untouched, so the other use of it is too.
        @test extent(unit) == _box(0, 0, 14, 13.5)
        @test geometry(two).contains[1].origin == Point(0.2, 2.5)
        @test geometry(one).contains[1].origin == Point(0.4, 5.0)
    end

    @testset "pushing into a use copies it first, so the child lands on that use alone" begin
        plane = _plane()
        unit = _unit()
        one = push!(plane, unit; path="A", origin=(0, 0))
        two = push!(plane, unit; path="B", origin=(20, 0))
        push!(one, _box(0, 0, 1, 1); path="EXTRA", origin=(12, 12))
        @test length(one.contains) == 3
        @test length(geometry(two).contains) == 2
        @test length(unit.contains) == 2
    end

    @testset "scaling holds its fixed point and moves what is inside" begin
        unit = Site(; extent=_box(0, 0, 10, 10))
        core = push!(unit, _box(0, 0, 2, 2); origin=(4, 4))
        scale!(unit, 2; about=SOUTH_WEST)
        @test extent(unit) == _box(0, 0, 20, 20)
        @test core.origin == Point(8, 8)
        @test footprint(core) == _box(0, 0, 4, 4)
    end

    @testset "scaling leaves the scaled site where it sits" begin
        # `about` is in the site's own frame, so what moves is what is inside it.
        plane = _plane()
        unit = Site(; extent=_box(0, 0, 10, 10))
        push!(unit, _box(0, 0, 2, 2); origin=(4, 4))
        placed = push!(plane, unit; path="A", origin=(6, 6))
        scale!(placed, 2; about=CENTRE)
        @test placed.origin == Point(6, 6)
    end

    @testset "scaling keeps abutting parts abutting" begin
        # What `instead of rewriting everything` means: parts and origins scale together.
        unit = Site(; extent=_box(0, 0, 10, 4))
        left = push!(unit, _box(0, 0, 3, 2); origin=(0, 0))
        right = push!(unit, _box(0, 0, 3, 2); handle=SOUTH_WEST, of=left, at=SOUTH_EAST)
        @test right.origin == Point(3, 0)
        scale!(unit, 2; about=SOUTH_WEST)
        @test right.origin == Point(6, 0)
        @test footprint(left) == _box(0, 0, 6, 4)
        # Left ends at 6 in the unit's frame, and right begins there.
        @test bounds(footprint(left)).east == right.origin.x
    end

    @testset "scaling rejects a factor that is not positive" begin
        unit = Site(; extent=_box(0, 0, 10, 10))
        @test_throws ArgumentError scale!(unit, 0)
        @test_throws ArgumentError scale!(unit, -1)
    end

    @testset "an orientation is replaced, not composed" begin
        # It is a field of the authored form rather than an instruction, so setting it twice
        # leaves what was set last.
        site = Site(; footprint=_box(0, 0, 3, 5))
        orient!(site, MX)
        orient!(site, MY)
        @test site.orientation === MY
        orient!(site, R0)
        @test site.orientation === R0
    end

    @testset "nesting is opted into, not imposed" begin
        # Flat and fully nested are two cases of one structure: a full path on a layer is
        # bound outright, and the same geometry nested under a unit is bound when it is
        # placed.
        plane = _plane()
        flat = push!(plane, _box(0, 0, 3, 5); path="/SOCKET_0/CCD_0/CORE_0")
        @test isbound(flat)
        unit = Site(; name=:u, extent=_box(0, 0, 14, 13.5))
        nested = push!(unit, _box(0, 0, 3, 5); path="CORE_0")
        @test !isbound(nested)
    end
end

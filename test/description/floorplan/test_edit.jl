# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect,
    CENTRE,
    EAST,
    MX,
    NORTH_EAST,
    NORTH_WEST,
    Point,
    R0,
    R90,
    R180,
    R270,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    boundingbox
using CalvanaEngine.Floorplan:
    Site,
    bind!,
    extent,
    footprint,
    geometry,
    haspath,
    orient!,
    scale!,
    template,
    transform!,
    translate!
using Test

"""A layer's root big enough that nothing in these tests runs out of room."""
_plane() = Site(; extent=AARect(0, 0, 50, 30))

"""A site holding `site` alone, so its extent is `site`'s as its parent sees it."""
_holding(site) = push!(Site(), site)

"""A reusable compute unit: an extent larger than what its two cores occupy."""
function _unit(; name=:ccd)
    unit = Site(; name=name, extent=AARect(0, 0, 14, 13.5))
    for col in 0:1
        core = Site(;
            path="CORE_$(col)", footprint=AARect(0, 0, 3, 5), origin=(0.2 + 3.4col, 2.5)
        )
        push!(unit, core)
    end
    return unit
end

@testset "edit" begin
    @testset "push! inserts the site itself and returns the parent" begin
        # Base's contract: the collection comes back, and what was pushed is what is held.
        plane = _plane()
        site = Site(; path="A", footprint=AARect(0, 0, 3, 5))
        @test push!(plane, site) === plane
        @test plane.contains == [site]
        @test plane.contains[1] === site
    end

    @testset "push! without a handle keeps the site's own origin" begin
        plane = _plane()
        site = Site(; footprint=AARect(0, 0, 1, 1), origin=(5, 7))
        push!(plane, site)
        @test site.origin == Point(5, 7)
    end

    @testset "an origin is the site's own, never a keyword of push!" begin
        @test_throws MethodError push!(_plane(), Site(); origin=(1, 1))
    end

    @testset "a site placed by handle lands where the handles meet" begin
        plane = _plane()
        hbm = Site(; footprint=AARect(0, 0, 4, 22))
        push!(plane, hbm; handle=WEST, at=WEST, offset=(1, 0))
        # `WEST` is an edge midpoint, so one line also centres it vertically.
        @test hbm.origin == Point(1, 4)
    end

    @testset "`of` defaults to the parent" begin
        plane = _plane()
        against = Site(; footprint=AARect(0, 0, 4, 22))
        push!(plane, against; handle=WEST, at=WEST, offset=(1, 0))
        named = Site(; footprint=AARect(0, 0, 4, 22))
        push!(plane, named; handle=WEST, of=plane, at=WEST, offset=(1, 0))
        @test named.origin == against.origin
    end

    @testset "a site is placed against a sibling where that sibling sits" begin
        plane = _plane()
        first = Site(; footprint=AARect(0, 0, 4, 2), origin=(6, 1.5))
        push!(plane, first)
        second = Site(; footprint=AARect(0, 0, 4, 2))
        push!(plane, second; handle=SOUTH_WEST, of=first, at=SOUTH_EAST, offset=1)
        @test second.origin == Point(11, 1.5)
    end

    @testset "a sibling turned by its orientation is read as it sits" begin
        plane = _plane()
        first = Site(; footprint=AARect(0, 0, 4, 2), origin=(10, 0), orientation=R90)
        push!(plane, first)
        second = Site(; footprint=AARect(0, 0, 1, 1))
        push!(plane, second; handle=SOUTH_WEST, of=first, at=SOUTH_EAST)
        # Turned, the sibling spans x from 8 to 10.
        @test second.origin == Point(10, 0)
    end

    @testset "a handle target is the parent or a sibling already held" begin
        plane = _plane()
        stranger = Site(; footprint=AARect(0, 0, 1, 1))
        site = Site(; footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError push!(plane, site; handle=WEST, of=stranger, at=EAST)
        @test isempty(plane.contains)
    end

    @testset "the handle form is written whole" begin
        plane = _plane()
        site() = Site(; footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError push!(plane, site(); handle=WEST)
        @test_throws ArgumentError push!(plane, site(); at=WEST)
        @test_throws ArgumentError push!(plane, site(); of=plane)
        @test_throws ArgumentError push!(plane, site(); offset=(1, 0))
        @test isempty(plane.contains)
    end

    @testset "a number offset is refused where the handles name no single direction" begin
        plane = _plane()
        site = Site(; footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError push!(plane, site; handle=CENTRE, at=CENTRE, offset=1)
    end

    @testset "handles are read on the declared extent, else the footprint" begin
        # The extent wins where both are given, since it is what the site claims.
        plane = _plane()
        site = Site(; extent=AARect(0, 0, 10, 10), footprint=AARect(2, 2, 4, 4))
        push!(plane, site; handle=SOUTH_WEST, at=SOUTH_WEST)
        @test site.origin == Point(0, 0)
        leaf = Site(; footprint=AARect(2, 2, 4, 4))
        push!(plane, leaf; handle=SOUTH_WEST, at=SOUTH_WEST)
        @test leaf.origin == Point(-2, -2)
    end

    @testset "handles are never read on what a site holds" begin
        # A box grown from the children would depend on how many were pushed so far.
        plane = _plane()
        group = Site()
        push!(group, Site(; footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError push!(plane, group; handle=WEST, at=WEST)
        boxed = Site(; extent=:boundingbox)
        push!(boxed, Site(; footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError push!(plane, boxed; handle=WEST, at=WEST)
        @test_throws ArgumentError push!(
            group, Site(; footprint=AARect(0, 0, 1, 1)); handle=WEST, at=EAST
        )
    end

    @testset "a placement is placed by its template's handles" begin
        plane = _plane()
        unit = _unit()
        placed = Site(; from=unit, path="SOCKET_0/CCD_0")
        push!(plane, placed; handle=NORTH_EAST, at=NORTH_EAST)
        @test placed.origin == Point(36, 16.5)
        @test template(placed) === unit
    end

    @testset "a mirrored placement is the sentence the unmirrored one uses" begin
        # The handle is read after the orientation, so `my south-west corner on your
        # north-west corner` is `directly above, west edges flush` either way.
        plane = _plane()
        unit = _unit()
        below = Site(; from=unit, path="A", origin=(6, 1.5))
        push!(plane, below)
        above = Site(; from=unit, path="B", orientation=MX)
        push!(plane, above; handle=SOUTH_WEST, of=below, at=NORTH_WEST)
        @test above.origin == Point(6, 28.5)
    end

    @testset "a frame edit leaves a placement a placement" begin
        # A drag in a drawing interface only ever changes an origin, so placements survive
        # a round trip as placements.
        plane = _plane()
        unit = _unit()
        placed = Site(; from=unit, path="A", origin=(6, 1.5))
        push!(plane, placed)
        translate!(placed, (1, 2))
        @test placed.origin == Point(7, 3.5)
        @test template(placed) === unit
        orient!(placed, R180)
        transform!(placed, R90)
        @test template(placed) === unit
        bind!(placed, "/SOCKET_0/CCD_9")
        @test template(placed) === unit
    end

    @testset "translate! takes a point or a pair, and returns the site" begin
        site = Site(; origin=(1, 1))
        @test translate!(site, Point(2, 3)) === site
        @test site.origin == Point(3, 4)
        translate!(site, (-3, -4))
        @test site.origin == Point(0, 0)
    end

    @testset "orient! replaces the orientation" begin
        # It sets what the document's `orientation:` states, so setting twice keeps the last.
        site = Site(; footprint=AARect(0, 0, 3, 5))
        orient!(site, MX)
        @test orient!(site, R90) === site
        @test site.orientation === R90
    end

    @testset "transform! composes with the orientation already there" begin
        site = Site(; footprint=AARect(0, 0, 3, 5), origin=(4, 0))
        @test transform!(site, R90) === site
        transform!(site, R90)
        @test site.orientation === R180
        # About the site's own origin by default, so the origin stays.
        @test site.origin == Point(4, 0)
        mirrored = Site(; orientation=R90)
        transform!(mirrored, MX)
        @test mirrored.orientation === MX * R90
    end

    @testset "transform! about a point moves the origin with the turn" begin
        site = Site(; footprint=AARect(0, 0, 1, 1), origin=(4, 0))
        transform!(site, R90; about=Point(0, 0))
        @test site.origin == Point(0, 4)
        @test site.orientation === R90
    end

    @testset "transform! about a handle turns the site where it sits" begin
        # The handle is read on the site as its parent sees it, so the box stays in place.
        site = Site(; footprint=AARect(0, 0, 4, 2), origin=(10, 10))
        before = boundingbox(extent(_holding(site)))
        transform!(site, R180; about=CENTRE)
        @test boundingbox(extent(_holding(site))) == before
    end

    @testset "an edit that reaches inside takes a copy and drops the reference" begin
        plane = _plane()
        unit = _unit()
        one = Site(; from=unit, path="A")
        two = Site(; from=unit, path="B", origin=(20, 0))
        push!(plane, one)
        push!(plane, two)
        scale!(one, 2; about=SOUTH_WEST)
        @test template(one) === nothing
        @test template(two) === unit
        # The unit itself is untouched, so the other use of it is too.
        @test extent(unit) == _box(0, 0, 14, 13.5)
        @test geometry(two).contains[1].origin == Point(0.2, 2.5)
        @test geometry(one).contains[1].origin == Point(0.4, 5.0)
    end

    @testset "a copy keeps a placement inside it a placement" begin
        # The reference is what makes it a placement, so copying the holder shares it.
        core = Site(; name=:core, footprint=AARect(0, 0, 1, 1))
        unit = Site(; name=:unit, extent=AARect(0, 0, 5, 5))
        push!(unit, Site(; from=core, path="CORE_0"))
        placed = Site(; from=unit)
        push!(placed, Site(; footprint=AARect(3, 3, 4, 4)))
        @test template(placed) === nothing
        @test placed.contains[1] !== unit.contains[1]
        @test template(placed.contains[1]) === core
    end

    @testset "pushing into a placement copies it first, so the child lands there alone" begin
        plane = _plane()
        unit = _unit()
        one = Site(; from=unit, path="A")
        two = Site(; from=unit, path="B", origin=(20, 0))
        push!(plane, one)
        push!(plane, two)
        push!(one, Site(; path="EXTRA", footprint=AARect(0, 0, 1, 1), origin=(12, 12)))
        @test length(one.contains) == 3
        @test length(geometry(two).contains) == 2
        @test length(unit.contains) == 2
    end

    @testset "a sibling inside a placement is a handle target before the copy" begin
        unit = _unit()
        placed = Site(; from=unit)
        core = first(unit.contains)
        extra = Site(; footprint=AARect(0, 0, 1, 1))
        push!(placed, extra; handle=SOUTH_WEST, of=core, at=SOUTH_EAST)
        @test extra.origin == Point(3.2, 2.5)
    end

    @testset "scaling holds its fixed point and moves what is inside" begin
        unit = Site(; extent=AARect(0, 0, 10, 10))
        core = Site(; footprint=AARect(0, 0, 2, 2), origin=(4, 4))
        push!(unit, core)
        @test scale!(unit, 2; about=SOUTH_WEST) === unit
        @test extent(unit) == _box(0, 0, 20, 20)
        @test core.origin == Point(8, 8)
        @test footprint(core) == _box(0, 0, 4, 4)
    end

    @testset "scaling leaves the scaled site where it sits" begin
        # `about` is in the site's own frame, so what moves is what is inside it.
        unit = Site(; extent=AARect(0, 0, 10, 10), origin=(6, 6))
        push!(unit, Site(; footprint=AARect(0, 0, 2, 2), origin=(4, 4)))
        scale!(unit, 2; about=CENTRE)
        @test unit.origin == Point(6, 6)
    end

    @testset "scaling keeps abutting parts abutting" begin
        unit = Site(; extent=AARect(0, 0, 10, 4))
        left = Site(; footprint=AARect(0, 0, 3, 2))
        push!(unit, left)
        right = Site(; footprint=AARect(0, 0, 3, 2))
        push!(unit, right; handle=SOUTH_WEST, of=left, at=SOUTH_EAST)
        @test right.origin == Point(3, 0)
        scale!(unit, 2; about=SOUTH_WEST)
        @test right.origin == Point(6, 0)
        @test boundingbox(footprint(left)).east == right.origin.x
    end

    @testset "scaling a site whose extent is computed rescales what it holds" begin
        group = Site(; extent=:boundingbox)
        push!(group, Site(; footprint=AARect(0, 0, 1, 1), origin=(1, 1)))
        scale!(group, 3; about=Point(0, 0))
        @test extent(group) == _box(3, 3, 6, 6)
    end

    @testset "scaling refuses a factor that is not positive" begin
        # A site's handedness lives in its orientation; a negative factor would mirror it
        # behind the orientation's back.
        unit = Site(; extent=AARect(0, 0, 10, 10))
        @test_throws ArgumentError scale!(unit, 0)
        @test_throws ArgumentError scale!(unit, -1)
    end

    @testset "scaling about a handle needs a handle box" begin
        @test_throws ArgumentError scale!(Site(), 2)
        @test scale!(Site(), 2; about=Point(0, 0)) isa Site
    end
end

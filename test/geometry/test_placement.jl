# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect,
    CENTRE,
    EAST,
    HANDLES,
    MX,
    MY,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Point,
    R0,
    R180,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    handle_origin,
    handle_point,
    opposite,
    transform,
    translate
using Test

"""Where `extent` ends up when placed at `origin`."""
_placed(extent, origin) = translate(extent, (origin.x, origin.y))

@testset "placement" begin
    @testset "a handle placement puts my handle exactly on theirs" begin
        part = AARect(0, 0, 4, 2)
        against = AARect(1, 3, 11, 13)
        for handle in HANDLES, at in HANDLES
            origin = handle_origin(part, handle, against, at)
            landed = _placed(part, origin)
            @test handle_point(landed, handle) == handle_point(against, at)
        end
    end

    @testset "turning a part leaves its named handle where it was" begin
        # The rule the whole placement form rests on: a handle is read in the frame the
        # result is expressed in, so one placement sentence means the same thing under every
        # orientation. Reading it before the orientation would drop this part by its own
        # height under `MX`, with the sentence unchanged.
        extent = AARect(0, 0, 14, 13.5)
        against = AARect(6, 1.5, 20, 15)
        for orientation in ORIENTATIONS
            placed = transform(extent, orientation)
            origin = handle_origin(placed, SOUTH_WEST, against, NORTH_WEST)
            landed = _placed(placed, origin)
            @test handle_point(landed, SOUTH_WEST) == handle_point(against, NORTH_WEST)
        end
    end

    @testset "turning a part without transposing its axes moves nothing at all" begin
        # The four symmetries that keep `x` as `x` leave a part's width and height alone, so
        # it occupies the identical box. A quarter turn genuinely changes its dimensions,
        # which is why the claim above it is about the handle rather than the box.
        extent = AARect(0, 0, 14, 13.5)
        against = AARect(6, 1.5, 20, 15)
        boxes = map((R0, R180, MX, MY)) do orientation
            placed = transform(extent, orientation)
            return _placed(placed, handle_origin(placed, SOUTH_WEST, against, NORTH_WEST))
        end
        @test all(box -> box == first(boxes), boxes)
        @test first(boxes) == AARect(6, 15, 20, 28.5)
    end

    @testset "a mirrored placement resolves to the origin its frame sits at" begin
        # Under `MX` a part extends south of its frame origin, so the origin is on its northern
        # edge. Without handles an author would work that number out from the orientation.
        extent = AARect(0, 0, 14, 13.5)
        against = AARect(6, 1.5, 20, 15)
        origin = handle_origin(transform(extent, MX), SOUTH_WEST, against, NORTH_WEST)
        @test origin == Point(6, 28.5)
    end

    @testset "an offset displaces the result in the frame's own axes" begin
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        plain = handle_origin(part, SOUTH_WEST, against, SOUTH_EAST)
        @test handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=(3, -1)) ==
            plain + Point(3, -1)
        @test handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=Point(3, -1)) ==
            plain + Point(3, -1)
    end

    @testset "a number offset is a clearance along the direction the handles name" begin
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        @test handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=1) == Point(11, 0)
        @test handle_origin(part, SOUTH_EAST, against, SOUTH_WEST; offset=1) == Point(-5, 0)
        @test handle_origin(part, SOUTH_WEST, against, NORTH_WEST; offset=1) == Point(0, 11)
        @test handle_origin(part, NORTH_WEST, against, SOUTH_WEST; offset=1) == Point(0, -3)
    end

    @testset "a clearance carries no sign, whichever side the part goes on" begin
        # Moving a part to the other side of its neighbour changes one word, not a sign.
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        east = _placed(part, handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=1))
        west = _placed(part, handle_origin(part, SOUTH_EAST, against, SOUTH_WEST; offset=1))
        @test east.west - against.east == 1
        @test against.west - west.east == 1
    end

    @testset "a negative clearance overlaps the two" begin
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        @test handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=-1) == Point(9, 0)
    end

    @testset "a clearance is the pair along its one axis" begin
        # The direction is always one axis, so a clearance and a displacement across it are
        # one pair, and the keyword that used to carry the clearance is gone.
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        @test handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=0.5) ==
            handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; offset=(0.5, 0))
        @test_throws MethodError handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; gap=1)
    end

    @testset "opposite edge midpoints separate, and opposite corners do not" begin
        # `opposite` is diametrically across the box, which for a corner reverses both axes
        # at once: two directions, not one. Only the four edge midpoints reverse exactly
        # one, so only they take a clearance.
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        for at in (WEST, EAST, SOUTH, NORTH)
            @test handle_origin(part, opposite(at), against, at; offset=1) isa Point
        end
        for at in (SOUTH_WEST, SOUTH_EAST, NORTH_WEST, NORTH_EAST)
            @test_throws ArgumentError handle_origin(
                part, opposite(at), against, at; offset=1
            )
        end
    end

    @testset "a clearance is refused between handles that name no single direction" begin
        # A centre on a centre names none; diagonally opposite corners name two; an inset,
        # my west edge against your west edge, names none either, because neither separates.
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        @test_throws ArgumentError handle_origin(part, CENTRE, against, CENTRE; offset=1)
        @test_throws ArgumentError handle_origin(
            part, SOUTH_WEST, against, NORTH_EAST; offset=1
        )
        @test_throws ArgumentError handle_origin(part, WEST, against, WEST; offset=1)
        @test_throws ArgumentError handle_origin(part, SOUTH, against, CENTRE; offset=1)
    end

    @testset "a zero clearance is never refused, because nothing was asked for" begin
        part = AARect(0, 0, 4, 2)
        against = AARect(0, 0, 10, 10)
        for handle in HANDLES, at in HANDLES
            @test handle_origin(part, handle, against, at; offset=0) ==
                handle_origin(part, handle, against, at)
        end
    end

    @testset "a pair converts to a point" begin
        @test Point((1, 2)) == Point(1, 2)
        @test convert(Point, (1.5, -2)) == Point(1.5, -2)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect,
    CENTRE,
    EAST,
    HANDLES,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Point,
    R0,
    R90,
    R180,
    R270,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    area,
    distance,
    handle_point,
    height,
    scale,
    transform,
    translate,
    width
using Test

@testset "rect" begin
    @testset "a rect is built from its four edges" begin
        rect = AARect(1, 2, 5, 8)
        @test rect.west == 1
        @test rect.south == 2
        @test rect.east == 5
        @test rect.north == 8
        @test width(rect) == 4
        @test height(rect) == 6
        @test area(rect) == 24
    end

    @testset "coordinates are floating point however they are written" begin
        # Measurements compared against a tolerance, so there is no exact-arithmetic case to
        # preserve and no second coordinate type to promote against.
        @test AARect(0, 0, 2, 1).east === 2.0
        @test AARect(0, 0, 1//2, 1).east === 0.5
        @test AARect(0, 0, 2.5, 1).east === 2.5
    end

    @testset "a rect with no extent is rejected" begin
        # Also what catches the corners passed in the wrong order, which is the likelier
        # mistake and would otherwise make a rect with negative width.
        @test_throws "west < east" AARect(5, 0, 1, 1)
        @test_throws "west < east" AARect(1, 0, 1, 1)
        @test_throws "south < north" AARect(0, 5, 1, 1)
        @test_throws "south < north" AARect(0, 1, 1, 1)
    end

    @testset "equal rects compare and hash alike" begin
        @test AARect(0, 0, 2, 1) == AARect(0.0, 0.0, 2.0, 1.0)
        @test hash(AARect(0, 0, 2, 1)) == hash(AARect(0.0, 0.0, 2.0, 1.0))
        @test AARect(0, 0, 2, 1) != AARect(0, 0, 2, 2)
        # A negative zero is stored as a positive one, so two rects written with the two
        # spellings of the same corner are one rect. Were they not, they would compare equal
        # and hash differently -- `-0.0 == 0.0` holds where `isequal(-0.0, 0.0)` does not.
        @test AARect(-0.0, 0, 2, 1) === AARect(0.0, 0, 2, 1)
        @test hash(AARect(-0.0, 0, 2, 1)) == hash(AARect(0.0, 0, 2, 1))
        @test AARect(-0.0, -0.0, 2, 1).west === 0.0
    end

    @testset "each handle names its own point on a rect" begin
        rect = AARect(0, 0, 4, 2)
        @test handle_point(rect, SOUTH_WEST) == Point(0, 0)
        @test handle_point(rect, SOUTH) == Point(2.0, 0)
        @test handle_point(rect, SOUTH_EAST) == Point(4, 0)
        @test handle_point(rect, WEST) == Point(0, 1.0)
        @test handle_point(rect, CENTRE) == Point(2.0, 1.0)
        @test handle_point(rect, EAST) == Point(4, 1.0)
        @test handle_point(rect, NORTH_WEST) == Point(0, 2)
        @test handle_point(rect, NORTH) == Point(2.0, 2)
        @test handle_point(rect, NORTH_EAST) == Point(4, 2)
        @test handle_point(rect, CENTRE) isa Point
        @test length(unique(handle_point(rect, handle) for handle in HANDLES)) == 9
    end

    @testset "a handle stays on the rect it names a point of" begin
        rect = AARect(-3, 7, 11, 19)
        for handle in HANDLES
            point = handle_point(rect, handle)
            @test rect.west <= point.x <= rect.east
            @test rect.south <= point.y <= rect.north
        end
    end

    @testset "placing a rect carries its handles with it" begin
        # Ties the two `transform` methods together: the image of a named point is the point
        # its image names. Were either table transposed, this is what would catch it.
        rect = AARect(1, 2, 5, 8)
        for orientation in ORIENTATIONS, handle in HANDLES
            @test transform(handle_point(rect, handle), orientation) ==
                handle_point(transform(rect, orientation), transform(handle, orientation))
        end
    end

    @testset "translation moves a rect and keeps its size" begin
        rect = AARect(0, 0, 4, 2)
        @test translate(rect, (3, -1)) == AARect(3, -1, 7, 1)
        @test area(translate(rect, (100, 100))) == area(rect)
        @test translate(rect, (0, 0)) == rect
        @test translate(translate(rect, (3, 5)), (-3, -5)) == rect
    end

    @testset "a placed rect is still axis-aligned" begin
        # The property that lets a region be stored as rectangles at all: were it false for
        # any of the eight, the result of placing one would not be a rect.
        rect = AARect(1, 2, 5, 8)
        for orientation in ORIENTATIONS
            placed = transform(rect, orientation)
            @test placed isa AARect
            @test area(placed) == area(rect)
        end
        @test transform(rect, R0) == rect
        @test transform(AARect(0, 0, 4, 2), R90) == AARect(-2, 0, 0, 4)
        @test transform(AARect(0, 0, 4, 2), R180) == AARect(-4, -2, 0, 0)
        @test transform(AARect(0, 0, 4, 2), R270) == AARect(0, -4, 2, 0)
    end

    @testset "placing a rect and placing it back returns it" begin
        rect = AARect(1, 2, 5, 8)
        for orientation in ORIENTATIONS
            @test transform(transform(rect, orientation), inv(orientation)) == rect
        end
    end

    @testset "a rect prints as the call that makes it" begin
        @test string(AARect(0, 0, 2, 1)) == "AARect(0.0, 0.0, 2.0, 1.0)"
        @test string(AARect(0.5, 0.0, 2.0, 1.0)) == "AARect(0.5, 0.0, 2.0, 1.0)"
    end

    @testset "the size-only form puts a rect's south-west corner on the origin" begin
        @test AARect(; width=3, height=5) == AARect(0, 0, 3, 5)
        @test AARect(; width=0.5, height=0.25) == AARect(0, 0, 0.5, 0.25)
    end

    @testset "the size-only form rejects a size that is not positive" begin
        # The message has to name the keyword the caller wrote, not the edges it became.
        @test_throws ArgumentError AARect(; width=0, height=5)
        @test_throws ArgumentError AARect(; width=3, height=-5)
    end

    @testset "scaling holds the handle it is given still" begin
        rect = AARect(0, 0, 4, 2)
        for handle in HANDLES
            placed = scale(rect, 3; about=handle)
            @test handle_point(placed, handle) == handle_point(rect, handle)
        end
    end

    @testset "scaling multiplies each extent by its own factor" begin
        rect = AARect(1, 2, 5, 8)
        placed = scale(rect, (3, 0.5))
        @test width(placed) == 3 * width(rect)
        @test height(placed) == 0.5 * height(rect)
        @test area(placed) == 1.5 * area(rect)
        @test scale(rect, 2) == scale(rect, (2, 2))
    end

    @testset "scaling about a point outside the rect moves it as well as resizing it" begin
        # The fixed point need not be on or in the shape: this is what lets a whole group of
        # parts be scaled about one common point and stay abutting.
        @test scale(AARect(0, 0, 4, 2), 2; about=Point(10, 10)) == AARect(-10, -10, -2, -6)
    end

    @testset "scaling by one is the identity" begin
        rect = AARect(1, 2, 5, 8)
        for handle in HANDLES
            @test scale(rect, 1; about=handle) == rect
        end
    end

    @testset "scaling rejects a factor of zero, which would collapse the rectangle" begin
        rect = AARect(0, 0, 4, 2)
        @test_throws "cannot be zero" scale(rect, 0)
        @test_throws "cannot be zero" scale(rect, (2, 0))
    end
end

@testset "a negative scale factor was refused, where a mirror is well defined" begin
    # A rectangle has no frame and no handedness to keep, so a negative factor is simply the
    # mirror image across the line through `about`.
    rect = AARect(0, 0, 4, 2)
    @test scale(rect, (-1, 1); about=Point(5, 0)) == AARect(6, 0, 10, 2)
    @test scale(rect, (1, -1); about=SOUTH_WEST) == AARect(0, -2, 4, 0)
    @test scale(rect, -1) == transform(rect, R180; about=CENTRE)
    @test scale(rect, (-2, 1); about=CENTRE) == AARect(-2, 0, 6, 2)
end

@testset "a shape turns about a handle or a point, not only the origin" begin
    rect = AARect(0, 0, 4, 2)
    @test transform(rect, R90; about=CENTRE) == AARect(1, -1, 3, 3)
    @test transform(rect, R90; about=SOUTH_WEST) == AARect(-2, 0, 0, 4)
    @test transform(rect, R180; about=Point(4, 2)) == AARect(4, 2, 8, 4)
    @test transform(rect, R90) == transform(rect, R90; about=Point(0, 0))
end

@testset "a rectangle is a region of one shape" begin
    rect = AARect(0, 0, 4, 2)
    @test CalvanaEngine.Geometry.shapes(rect) == (rect,)
    @test CalvanaEngine.Geometry.boundingbox(rect) === rect
    @test !isempty(rect)
    @test translate(rect, Point(1, 1)) == translate(rect, (1, 1))
end

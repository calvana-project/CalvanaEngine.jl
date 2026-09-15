# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    CENTRE,
    EAST,
    HANDLES,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    R0,
    R90,
    R180,
    R270,
    Rect,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    area,
    handle_point,
    height,
    transform,
    translate,
    width
using Test

@testset "rect" begin
    @testset "a rect is built from its four edges" begin
        rect = Rect(1, 2, 5, 8)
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
        @test Rect(0, 0, 2, 1).east === 2.0
        @test Rect(0, 0, 1//2, 1).east === 0.5
        @test Rect(0, 0, 2.5, 1).east === 2.5
    end

    @testset "a rect with no extent is rejected" begin
        # Also what catches the corners passed in the wrong order, which is the likelier
        # mistake and would otherwise make a rect with negative width.
        @test_throws "west < east" Rect(5, 0, 1, 1)
        @test_throws "west < east" Rect(1, 0, 1, 1)
        @test_throws "south < north" Rect(0, 5, 1, 1)
        @test_throws "south < north" Rect(0, 1, 1, 1)
    end

    @testset "equal rects compare and hash alike" begin
        @test Rect(0, 0, 2, 1) == Rect(0.0, 0.0, 2.0, 1.0)
        @test hash(Rect(0, 0, 2, 1)) == hash(Rect(0.0, 0.0, 2.0, 1.0))
        @test Rect(0, 0, 2, 1) != Rect(0, 0, 2, 2)
        # A negative zero is stored as a positive one, so two rects written with the two
        # spellings of the same corner are one rect. Were they not, they would compare equal
        # and hash differently -- `-0.0 == 0.0` holds where `isequal(-0.0, 0.0)` does not.
        @test Rect(-0.0, 0, 2, 1) === Rect(0.0, 0, 2, 1)
        @test hash(Rect(-0.0, 0, 2, 1)) == hash(Rect(0.0, 0, 2, 1))
        @test Rect(-0.0, -0.0, 2, 1).west === 0.0
    end

    @testset "each handle names its own point on a rect" begin
        rect = Rect(0, 0, 4, 2)
        @test handle_point(rect, SOUTH_WEST) == (0, 0)
        @test handle_point(rect, SOUTH) == (2.0, 0)
        @test handle_point(rect, SOUTH_EAST) == (4, 0)
        @test handle_point(rect, WEST) == (0, 1.0)
        @test handle_point(rect, CENTRE) == (2.0, 1.0)
        @test handle_point(rect, EAST) == (4, 1.0)
        @test handle_point(rect, NORTH_WEST) == (0, 2)
        @test handle_point(rect, NORTH) == (2.0, 2)
        @test handle_point(rect, NORTH_EAST) == (4, 2)
        @test length(unique(handle_point(rect, handle) for handle in HANDLES)) == 9
    end

    @testset "a handle stays on the rect it names a point of" begin
        rect = Rect(-3, 7, 11, 19)
        for handle in HANDLES
            x, y = handle_point(rect, handle)
            @test rect.west <= x <= rect.east
            @test rect.south <= y <= rect.north
        end
    end

    @testset "translation moves a rect and keeps its size" begin
        rect = Rect(0, 0, 4, 2)
        @test translate(rect, 3, -1) == Rect(3, -1, 7, 1)
        @test area(translate(rect, 100, 100)) == area(rect)
        @test translate(rect, 0, 0) == rect
        @test translate(translate(rect, 3, 5), -3, -5) == rect
    end

    @testset "a placed rect is still axis-aligned" begin
        # The property that lets a region be stored as rectangles at all: were it false for
        # any of the eight, the result of placing one would not be a rect.
        rect = Rect(1, 2, 5, 8)
        for orientation in ORIENTATIONS
            placed = transform(orientation, rect)
            @test placed isa Rect
            @test area(placed) == area(rect)
        end
        @test transform(R0, rect) == rect
        @test transform(R90, Rect(0, 0, 4, 2)) == Rect(-2, 0, 0, 4)
        @test transform(R180, Rect(0, 0, 4, 2)) == Rect(-4, -2, 0, 0)
        @test transform(R270, Rect(0, 0, 4, 2)) == Rect(0, -4, 2, 0)
    end

    @testset "placing a rect and placing it back returns it" begin
        rect = Rect(1, 2, 5, 8)
        for orientation in ORIENTATIONS
            @test transform(inv(orientation), transform(orientation, rect)) == rect
        end
    end

    @testset "a rect prints as the call that makes it" begin
        @test string(Rect(0, 0, 2, 1)) == "Rect(0.0, 0.0, 2.0, 1.0)"
        @test string(Rect(0.5, 0.0, 2.0, 1.0)) == "Rect(0.5, 0.0, 2.0, 1.0)"
    end
end

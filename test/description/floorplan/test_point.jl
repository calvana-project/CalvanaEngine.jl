# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    AbstractPoint,
    Coordinate,
    MX,
    ORIENTATIONS,
    Point,
    R0,
    R90,
    R180,
    R270,
    Segment,
    distance,
    transform,
    translate
using Test

@testset "point" begin
    @testset "a point is built from two coordinates" begin
        point = Point(1, 2)
        @test point.x == 1
        @test point.y == 2
        @test point isa AbstractPoint
        @test isconcretetype(Point)
    end

    @testset "coordinates are floating point however they are written" begin
        @test Point(1, 2).x === 1.0
        @test Point(1//2, 0).x === 0.5
        @test Point(2.5, 0).x === 2.5
        @test Point(0, 0).x isa Coordinate
    end

    @testset "equal points compare and hash alike" begin
        @test Point(1, 2) == Point(1.0, 2.0)
        @test hash(Point(1, 2)) == hash(Point(1.0, 2.0))
        @test Point(1, 2) != Point(2, 1)
        # A negative zero is stored as a positive one. Were it not, the two would compare
        # equal and hash apart -- `-0.0 == 0.0` holds where `isequal(-0.0, 0.0)` does not --
        # and a set of points would keep both.
        @test Point(-0.0, -0.0) === Point(0.0, 0.0)
        @test hash(Point(-0.0, 0.0)) == hash(Point(0.0, 0.0))
        @test length(unique([Point(-0.0, 0.0), Point(0.0, -0.0), Point(0.0, 0.0)])) == 1
    end

    @testset "reflecting a point through an axis does not produce a negative zero" begin
        # The defect this normalisation exists for: every orientation sends some point on an
        # axis to a coordinate written -0.0.
        for orientation in ORIENTATIONS
            @test transform(orientation, Point(0, 0)) === Point(0.0, 0.0)
        end
        @test transform(MX, Point(3, 0)).y === 0.0
        @test transform(R180, Point(0, 5)).x === 0.0
    end

    @testset "points add and subtract as displacements" begin
        @test Point(1, 2) + Point(3, 4) == Point(4, 6)
        @test Point(3, 4) - Point(1, 2) == Point(2, 2)
        @test -Point(1, -2) == Point(-1, 2)
        @test Point(1, 2) + Point(0, 0) == Point(1, 2)
        @test (Point(1, 2) + Point(3, 4)) - Point(3, 4) == Point(1, 2)
    end

    @testset "points scale by a number on either side" begin
        @test 2 * Point(1.5, -1) == Point(3, -2)
        @test Point(1.5, -1) * 2 == Point(3, -2)
        @test Point(3, -2) / 2 == Point(1.5, -1)
        @test Point(1, 2) * 1 == Point(1, 2)
    end

    @testset "two points are approximately equal within a tolerance" begin
        @test isapprox(Point(1, 2), Point(1.0001, 2.0); atol=0.001)
        @test !isapprox(Point(1, 2), Point(1.01, 2.0); atol=0.001)
        @test Point(1, 2) ≈ Point(1, 2)
    end

    @testset "distance is the straight line between two points" begin
        @test distance(Point(0, 0), Point(3, 4)) == 5
        @test distance(Point(0, 0), Point(0, 0)) == 0
        @test distance(Point(1, 1), Point(4, 5)) == distance(Point(4, 5), Point(1, 1))
        @test distance(Point(0, 0), Point(3, 4)) isa Coordinate
    end

    @testset "translation moves a point and keeps distances" begin
        @test translate(Point(1, 2), 3, -1) == Point(4, 1)
        @test translate(Point(1, 2), 0, 0) == Point(1, 2)
        @test distance(translate(Point(0, 0), 10, 10), translate(Point(3, 4), 10, 10)) == 5
    end

    @testset "placing a point turns it about the origin" begin
        @test transform(R0, Point(2, 1)) == Point(2, 1)
        @test transform(R90, Point(2, 1)) == Point(-1, 2)
        @test transform(R180, Point(2, 1)) == Point(-2, -1)
        @test transform(R270, Point(2, 1)) == Point(1, -2)
        @test transform(MX, Point(2, 1)) == Point(2, -1)
    end

    @testset "placing a point and placing it back returns it" begin
        point = Point(3, -7)
        for orientation in ORIENTATIONS
            @test transform(inv(orientation), transform(orientation, point)) == point
            # A rigid motion, so the distance from the origin is what it was.
            @test distance(Point(0, 0), transform(orientation, point)) ==
                distance(Point(0, 0), point)
        end
    end

    @testset "a point prints as the call that makes it" begin
        @test string(Point(0, 0)) == "Point(0.0, 0.0)"
        @test string(Point(0.5, -1.25)) == "Point(0.5, -1.25)"
    end
end

@testset "segment" begin
    @testset "a segment is built from its two endpoints" begin
        segment = Segment(Point(0, 0), Point(3, 4))
        @test segment.start == Point(0, 0)
        @test segment.stop == Point(3, 4)
        @test distance(segment) == 5
    end

    @testset "a segment's endpoints are ordered" begin
        # Unlike a rect, whose corners are sorted on construction: reversing a segment gives a
        # different segment covering the same ground.
        there = Segment(Point(0, 0), Point(1, 1))
        back = Segment(Point(1, 1), Point(0, 0))
        @test there != back
        @test distance(there) == distance(back)
    end

    @testset "equal segments compare and hash alike" begin
        @test Segment(Point(0, 0), Point(1, 1)) == Segment(Point(0.0, 0.0), Point(1.0, 1.0))
        @test hash(Segment(Point(0, 0), Point(1, 1))) ==
            hash(Segment(Point(0.0, 0.0), Point(1.0, 1.0)))
    end

    @testset "a segment between one point and itself has no length" begin
        @test distance(Segment(Point(2, 2), Point(2, 2))) == 0
    end

    @testset "a placed segment keeps its length and its direction of travel" begin
        segment = Segment(Point(1, 2), Point(5, 8))
        for orientation in ORIENTATIONS
            placed = transform(orientation, segment)
            @test placed isa Segment
            @test distance(placed) == distance(segment)
            # The image of the start is the start of the image.
            @test placed.start == transform(orientation, segment.start)
        end
    end

    @testset "translation moves a segment and keeps its length" begin
        segment = Segment(Point(1, 2), Point(5, 8))
        @test translate(segment, 3, -1) == Segment(Point(4, 1), Point(8, 7))
        @test distance(translate(segment, 100, 100)) == distance(segment)
    end

    @testset "a segment prints as the call that makes it" begin
        @test string(Segment(Point(0, 0), Point(1, 1))) ==
            "Segment(Point(0.0, 0.0), Point(1.0, 1.0))"
    end
end

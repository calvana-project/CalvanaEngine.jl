# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect, AARegion, Coordinate, Point, area, boundingbox, distance, shapes, width
using Test

@testset "precision" begin
    @testset "one precision, set in one place" begin
        @test Coordinate === Float64
        @test isconcretetype(Coordinate)
        @test Coordinate <: Real
        # Integer coordinates are excluded deliberately: they would offer an exactness that
        # measured coordinates immediately give away again.
        @test !(Coordinate <: Integer)
    end

    @testset "every coordinate is held at that precision" begin
        rect = AARect(0, 0, 2, 1)
        @test rect.west isa Coordinate
        @test rect.north isa Coordinate
        @test width(rect) isa Coordinate
        @test area(rect) isa Coordinate
        @test area(AARegion(rect)) isa Coordinate
        @test area(AARegion()) isa Coordinate
        @test boundingbox(AARegion(rect)).east isa Coordinate
        @test distance(Point(0, 0), Point(1, 1)) isa Coordinate
        # Written as a rational, stored at the module's precision like everything else.
        @test AARect(0, 0, 1//2, 1).east isa Coordinate
    end

    @testset "every type stores its coordinates at the module's precision" begin
        @test all(==(Coordinate), fieldtypes(Point))
        @test all(==(Coordinate), fieldtypes(AARect))
        @test fieldtypes(AARegion) == (Vector{AARect},)
    end

    @testset "types that do not iterate claimed an element type" begin
        # `eltype` is the type iteration yields, and none of these iterates.
        @test eltype(Point) === Any
        @test eltype(AARect) === Any
        @test eltype(AARegion) === Any
    end

    @testset "a region's shapes are its own vector" begin
        region = AARegion(AARect(0, 0, 2, 1))
        @test shapes(region) === region.rects
        @test isempty(shapes(AARegion()))
    end
end

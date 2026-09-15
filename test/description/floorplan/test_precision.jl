# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    AbstractFootprint,
    AbstractRect,
    Coordinate,
    Footprint,
    Rect,
    area,
    bounds,
    overlaps,
    pieces,
    width
import CalvanaEngine.Floorplan: rects
using Test

# A second region implementation, standing in for the ones that are foreseen -- a different
# coordinate precision, or a region held as polygons. It answers the one accessor and forwards
# the two set operations, and nothing else. Whatever it then gets for free is the measure of
# whether the supertype is load-bearing or decorative.
struct WrappedFootprint <: AbstractFootprint
    inner::Footprint
end

rects(wrapped::WrappedFootprint) = rects(wrapped.inner)
Base.intersect(a::WrappedFootprint, b::WrappedFootprint) = intersect(a.inner, b.inner)
Base.setdiff(a::WrappedFootprint, b::WrappedFootprint) = setdiff(a.inner, b.inner)

@testset "precision and the extension seam" begin
    @testset "one precision, set in one place" begin
        @test Coordinate === Float64
        @test isconcretetype(Coordinate)
        @test Coordinate <: Real
        # Integer coordinates are excluded deliberately: they would offer an exactness that
        # every tolerance comparison here immediately gives away again.
        @test !(Coordinate <: Integer)
    end

    @testset "every coordinate is held at that precision" begin
        rect = Rect(0, 0, 2, 1)
        @test rect.west isa Coordinate
        @test rect.north isa Coordinate
        @test width(rect) isa Coordinate
        @test area(rect) isa Coordinate
        @test area(Footprint(rect)) isa Coordinate
        @test area(Footprint()) isa Coordinate
        @test bounds(Footprint(rect)).east isa Coordinate
        # Written as a rational, stored at the module's precision like everything else.
        @test Rect(0, 0, 1//2, 1).east isa Coordinate
    end

    @testset "the shipped types are the first implementations, not the only possible ones" begin
        @test Rect <: AbstractRect
        @test Footprint <: AbstractFootprint
        @test isconcretetype(Rect)
        @test isconcretetype(Footprint)
    end

    @testset "rects hands back the region's own vector" begin
        footprint = Footprint(Rect(0, 0, 2, 1))
        @test rects(footprint) === footprint.rects
        @test length(rects(footprint)) == 1
        @test isempty(rects(Footprint()))
    end

    @testset "a second implementation gets the derived operations for free" begin
        # WrappedFootprint defines `rects`, `intersect` and `setdiff` and nothing else. If the
        # supertype were decorative, none of the following would have a method to reach.
        overlapping = WrappedFootprint(Footprint(Rect(0, 0, 2, 2)))
        crossing = WrappedFootprint(Footprint(Rect(1, 1, 3, 3)))
        touching = WrappedFootprint(Footprint(Rect(2, 0, 4, 2)))
        outer = WrappedFootprint(Footprint(Rect(0, 0, 3, 3)))
        inner = WrappedFootprint(Footprint(Rect(1, 1, 2, 2)))

        @test overlaps(overlapping, crossing)
        @test !overlaps(overlapping, touching)
        @test issubset(inner, outer)
        @test !issubset(outer, inner)
        @test inner ⊆ outer
    end

    @testset "a tolerance reaches a second implementation unchanged" begin
        a = WrappedFootprint(Footprint(Rect(0, 0, 2, 100)))
        b = WrappedFootprint(Footprint(Rect(1.99, 0, 4, 100)))
        @test overlaps(a, b)
        @test !overlaps(a, b; tolerance=0.1)
        @test issubset(
            WrappedFootprint(Footprint(Rect(0, 0, 3.01, 3))),
            WrappedFootprint(Footprint(Rect(0, 0, 3, 3)));
            tolerance=0.1,
        )
    end
end

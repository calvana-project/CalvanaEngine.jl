# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    AARect,
    AbstractFootprint,
    AbstractRect,
    Coordinate,
    Footprint,
    Handle,
    Point,
    Segment,
    area,
    bounds,
    overlaps,
    pieces,
    width
import CalvanaEngine.Floorplan: handle_point, rects
using Test

# A second region implementation, standing in for the ones that are foreseen -- a different
# coordinate precision, or a region held as polygons. It answers the one accessor and forwards
# the two set operations, and nothing else. Whatever it then gets for free is the measure of
# whether the supertype is load-bearing or decorative.
struct WrappedFootprint <: AbstractFootprint
    inner::Footprint
end

# A second rectangle implementation storing an origin and a size rather than four edges. It has
# no `west`, `south`, `east` or `north` field at all, so anything that converts it by reading
# one fails to compile rather than quietly working -- which is the point: `AbstractRect`
# promises `handle_point`, not a layout.
struct WrappedRect <: AbstractRect
    x::Float64
    y::Float64
    width::Float64
    height::Float64
end

function handle_point(rect::WrappedRect, handle::Handle)
    return handle_point(
        AARect(rect.x, rect.y, rect.x + rect.width, rect.y + rect.height), handle
    )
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
        rect = AARect(0, 0, 2, 1)
        @test rect.west isa Coordinate
        @test rect.north isa Coordinate
        @test width(rect) isa Coordinate
        @test area(rect) isa Coordinate
        @test area(Footprint(rect)) isa Coordinate
        @test area(Footprint()) isa Coordinate
        @test bounds(Footprint(rect)).east isa Coordinate
        # Written as a rational, stored at the module's precision like everything else.
        @test AARect(0, 0, 1//2, 1).east isa Coordinate
    end

    @testset "the shipped types are the first implementations, not the only possible ones" begin
        @test AARect <: AbstractRect
        @test Footprint <: AbstractFootprint
        @test isconcretetype(AARect)
        @test isconcretetype(Footprint)
    end

    @testset "rects hands back the region's own vector" begin
        footprint = Footprint(AARect(0, 0, 2, 1))
        @test rects(footprint) === footprint.rects
        @test length(rects(footprint)) == 1
        @test isempty(rects(Footprint()))
    end

    @testset "a second implementation gets the derived operations for free" begin
        # WrappedFootprint defines `rects`, `intersect` and `setdiff` and nothing else. If the
        # supertype were decorative, none of the following would have a method to reach.
        overlapping = WrappedFootprint(Footprint(AARect(0, 0, 2, 2)))
        crossing = WrappedFootprint(Footprint(AARect(1, 1, 3, 3)))
        touching = WrappedFootprint(Footprint(AARect(2, 0, 4, 2)))
        outer = WrappedFootprint(Footprint(AARect(0, 0, 3, 3)))
        inner = WrappedFootprint(Footprint(AARect(1, 1, 2, 2)))

        @test overlaps(overlapping, crossing)
        @test !overlaps(overlapping, touching)
        @test issubset(inner, outer)
        @test !issubset(outer, inner)
        @test inner ⊆ outer
    end

    @testset "every shipped type reports the precision it holds" begin
        @test eltype(AARect) === Coordinate
        @test eltype(Point) === Coordinate
        @test eltype(Segment) === Coordinate
        @test eltype(Footprint) === Coordinate
        # Deliberately not answered on the supertypes: that is where a second precision joins,
        # and a method there would answer for it.
        @test eltype(AbstractRect) === Any
        @test eltype(AbstractFootprint) === Any
    end

    @testset "a rect converts from any implementation without reading its fields" begin
        # WrappedRect stores an origin and a size. The conversion has to go through
        # `handle_point`, because there is no edge field to read.
        wrapped = WrappedRect(1.0, 2.0, 4.0, 6.0)
        @test !hasfield(WrappedRect, :west)
        @test AARect(wrapped) == AARect(1, 2, 5, 8)
        @test convert(AARect, wrapped) == AARect(1, 2, 5, 8)
        # Already the shipped type: handed back rather than rebuilt.
        rect = AARect(0, 0, 2, 1)
        @test AARect(rect) === rect
        @test convert(AARect, rect) === rect
    end

    @testset "a footprint converts from any implementation through its one accessor" begin
        wrapped = WrappedFootprint(Footprint(AARect(0, 0, 2, 1), AARect(2, 0, 4, 1)))
        converted = Footprint(wrapped)
        @test converted isa Footprint
        # Normalised on the way in: the two abutting rects it was built from are one.
        @test converted == Footprint(AARect(0, 0, 4, 1))
        @test length(rects(converted)) == 1
        @test convert(Footprint, wrapped) == converted
        footprint = Footprint(AARect(0, 0, 2, 1))
        @test Footprint(footprint) === footprint
    end

    @testset "a point converts from any implementation" begin
        point = Point(1, 2)
        @test Point(point) === point
        @test convert(Point, point) === point
    end

    @testset "a tolerance reaches a second implementation unchanged" begin
        a = WrappedFootprint(Footprint(AARect(0, 0, 2, 100)))
        b = WrappedFootprint(Footprint(AARect(1.99, 0, 4, 100)))
        @test overlaps(a, b)
        @test !overlaps(a, b; tolerance=0.1)
        @test issubset(
            WrappedFootprint(Footprint(AARect(0, 0, 3.01, 3))),
            WrappedFootprint(Footprint(AARect(0, 0, 3, 3)));
            tolerance=0.1,
        )
    end
end

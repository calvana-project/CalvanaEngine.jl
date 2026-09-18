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
    NORTH_WEST,
    Point,
    R0,
    R180,
    SOUTH_EAST,
    SOUTH_WEST,
    Site,
    WEST,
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
using CalvanaEngine.Layout: NodePath
using Test

"""A region of one rectangle, for tests that do not care what shape it is."""
_box(west, south, east, north) = Footprint(AARect(west, south, east, north))

@testset "site" begin
    @testset "a site states at least one thing about its node" begin
        # A site carrying nothing is a mistake rather than a default: it would resolve to a
        # node and say neither what it claims nor what it occupies.
        @test_throws ArgumentError Site()
        @test Site(; footprint=_box(0, 0, 3, 5)) isa Site
        @test Site(; extent=_box(0, 0, 3, 5)) isa Site
    end

    @testset "a region is a footprint, and a rectangle says how to become one" begin
        # `Footprint` is what every spatial primitive takes; a rectangle is how one is drawn.
        # The error names the keyword the caller wrote rather than a type they did not.
        @test_throws ArgumentError Site(; extent=AARect(0, 0, 3, 5))
        @test_throws ArgumentError Site(; footprint=AARect(0, 0, 3, 5))
        @test extent(Site(; extent=_box(0, 0, 3, 5))) == _box(0, 0, 3, 5)
    end

    @testset "a path may be written as a string, a symbol or a path" begin
        @test Site(; path="CORE_0", footprint=_box(0, 0, 1, 1)).path == NodePath("CORE_0")
        @test Site(; path=:CORE_0, footprint=_box(0, 0, 1, 1)).path == NodePath("CORE_0")
        @test Site(; path=NodePath("/A/B"), footprint=_box(0, 0, 1, 1)).path ==
            NodePath("/A/B")
    end

    @testset "binding is complete when a path is absolute" begin
        # The one rule covering all three ways a site gets bound.
        @test !isbound(Site(; footprint=_box(0, 0, 1, 1)))
        @test !isbound(Site(; path="CORE_0", footprint=_box(0, 0, 1, 1)))
        @test isbound(Site(; path="/SOCKET_0/CORE_0", footprint=_box(0, 0, 1, 1)))
    end

    @testset "binding an unbound site names it, and rebinding replaces the name" begin
        site = Site(; footprint=_box(0, 0, 1, 1))
        @test bind!(site, "/A/B") === site
        @test isbound(site)
        bind!(site, "/A/C")
        @test site.path == NodePath("/A/C")
    end

    @testset "a layer carries only its name and the region it covers" begin
        # What a layer is made of and where it sits vertically are the stack's business, so
        # nothing physical reaches here.
        plane = Layer(:DIE_PLANE_0; extent=_box(0, 0, 50, 30))
        @test plane.name === :DIE_PLANE_0
        @test extent(plane) == _box(0, 0, 50, 30)
        @test isempty(plane.contains)
        @test Layer("DIE_PLANE_0").name === :DIE_PLANE_0
    end

    @testset "a site with no geometry of its own reads its template's" begin
        unit = Site(; name=:unit, extent=_box(0, 0, 10, 10))
        plane = Layer(:D; extent=_box(0, 0, 50, 50))
        placed = push!(plane, unit; path="A", origin=(1, 1))
        @test template(placed) === unit
        @test geometry(placed) === unit
        @test extent(placed) == extent(unit)
        @test template(unit) === nothing
        @test geometry(unit) === unit
    end

    @testset "a site prints as what distinguishes it" begin
        @test occursin("path=", string(Site(; path="A", footprint=_box(0, 0, 1, 1))))
        @test occursin("DIE_0", string(Layer(:DIE_0)))
    end
end

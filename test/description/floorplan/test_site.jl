# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, MX, Point, R0, R90
using CalvanaEngine.Floorplan:
    Site, bind!, extent, footprint, geometry, haspath, template, _declared_extent
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Vocabulary: Subdivision
using Test

@testset "site" begin
    @testset "a site may state nothing while it is built" begin
        # Stating something is a property of a finished floorplan, checked when the whole is
        # walked; an outline whose children come later has to exist first.
        site = Site()
        @test site isa Site
        @test isempty(site.contains)
        @test !haspath(site)
        @test site.origin == Point(0, 0)
        @test site.orientation === R0
    end

    @testset "a site takes a rectangle or a region, and holds a region" begin
        @test footprint(Site(; footprint=AARect(0, 0, 3, 5))) == _box(0, 0, 3, 5)
        @test footprint(Site(; footprint=_box(0, 0, 3, 5))) == _box(0, 0, 3, 5)
        @test _declared_extent(Site(; extent=AARect(0, 0, 3, 5))) == _box(0, 0, 3, 5)
        @test_throws ArgumentError Site(; footprint=(0, 0, 3, 5))
    end

    @testset "an origin is a point or a pair" begin
        @test Site(; origin=(5, 2)).origin == Point(5, 2)
        @test Site(; origin=Point(5, 2)).origin == Point(5, 2)
    end

    @testset "the one word an extent takes is boundingbox" begin
        @test _declared_extent(Site(; extent=:boundingbox)) === :boundingbox
        @test_throws ArgumentError Site(; extent=:bounds)
        @test_throws ArgumentError Site(; extent=:BOUNDINGBOX)
    end

    @testset "a path may be written as a string, a symbol or a path" begin
        @test Site(; path="CORE_0").path == NodePath("CORE_0")
        @test Site(; path=:CORE_0).path == NodePath("CORE_0")
        @test Site(; path=NodePath("/A/B")).path == NodePath("/A/B")
        @test Site(; path="/").path == NodePath("/")
    end

    @testset "the empty path is refused, since leaving the path out means no node" begin
        @test_throws ArgumentError Site(; path="")
        @test_throws ArgumentError Site(; path=NodePath(Symbol[], false))
        @test_throws ArgumentError bind!(Site(), "")
    end

    @testset "a site with a path has one, and binding gives or removes it" begin
        site = Site()
        @test !haspath(site)
        @test bind!(site, "/A/B") === site
        @test haspath(site)
        @test site.path == NodePath("/A/B")
        # A relative path counts too: which node it names is settled by the sites above.
        bind!(site, "CORE_0")
        @test haspath(site)
        bind!(site, nothing)
        @test !haspath(site)
        @test site.path === nothing
    end

    @testset "a negative vertical coupling is refused" begin
        # It multiplies a conductance, and no conductance is negative.
        @test_throws ArgumentError Site(; vertical_coupling=-5)
        @test Site(; vertical_coupling=0).vertical_coupling == 0
        @test Site().vertical_coupling == 1
        @test Site(; vertical_coupling=2).vertical_coupling == 2
    end

    @testset "a placement carries a frame and a path, and nothing else" begin
        core = Site(; name=:core, footprint=AARect(0, 0, 3, 5))
        placed = Site(; from=core, path="CORE_1", origin=(4, 0), orientation=MX)
        @test template(placed) === core
        @test geometry(placed) === core
        @test footprint(placed) == footprint(core)
        @test placed.orientation === MX
        @test_throws ArgumentError Site(; from=core, footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError Site(; from=core, extent=AARect(0, 0, 1, 1))
        @test_throws ArgumentError Site(; from=core, extent=:boundingbox)
        @test_throws ArgumentError Site(; from=core, subdivision=Subdivision(:grid_2x2))
        @test_throws ArgumentError Site(; from=core, vertical_coupling=2)
    end

    @testset "a placement of a placement shows the geometry at the end of the chain" begin
        core = Site(; name=:core, footprint=AARect(0, 0, 3, 5))
        middle = Site(; name=:middle, from=core)
        placed = Site(; from=middle)
        @test template(placed) === middle
        @test geometry(placed) === core
        @test template(core) === nothing
        @test geometry(core) === core
    end

    @testset "an extent that is declared as a region is that region" begin
        site = Site(; extent=AARect(0, 0, 10, 10))
        push!(site, Site(; footprint=AARect(20, 20, 30, 30)))
        @test extent(site) == _box(0, 0, 10, 10)
    end

    @testset "an extent that is not declared is what the site holds" begin
        # Nothing is invented around the contents: an empty site claims the empty region.
        group = Site()
        @test extent(group) == AARegion()
        @test isempty(extent(group))
        push!(group, Site(; footprint=AARect(0, 0, 1, 1)))
        @test extent(group) == _box(0, 0, 1, 1)
        push!(group, Site(; footprint=AARect(0, 0, 1, 1), origin=(3, 0)))
        @test extent(group) == AARect(0, 0, 1, 1) ∪ AARect(3, 0, 4, 1)
        @test _declared_extent(group) === nothing
    end

    @testset "an extent declared as boundingbox is the box around the contents" begin
        group = Site(; extent=:boundingbox)
        @test extent(group) == AARegion()
        push!(group, Site(; footprint=AARect(0, 0, 1, 1)))
        push!(group, Site(; footprint=AARect(0, 0, 1, 1), origin=(3, 2)))
        @test extent(group) == _box(0, 0, 4, 3)
        @test _declared_extent(group) === :boundingbox
    end

    @testset "a site's own footprint is part of what it holds" begin
        site = Site(; footprint=AARect(0, 0, 2, 2))
        push!(site, Site(; footprint=AARect(0, 0, 1, 1), origin=(5, 0)))
        @test extent(site) == AARect(0, 0, 2, 2) ∪ AARect(5, 0, 6, 1)
    end

    @testset "a child's extent is carried into its parent's frame" begin
        # Turned by the child's orientation about the child's own origin, then moved there.
        child = Site(; footprint=AARect(0, 0, 4, 6), origin=(11, 0), orientation=R90)
        parent = Site()
        push!(parent, child)
        @test extent(parent) == _box(5, 0, 11, 4)
    end

    @testset "an extent follows every edit to what the site holds" begin
        group = Site()
        core = Site(; footprint=AARect(0, 0, 1, 1))
        push!(group, core)
        core.origin = Point(2, 0)
        @test extent(group) == _box(2, 0, 3, 1)
    end

    @testset "a placement's extent is its template's, in the placement's own frame" begin
        unit = Site(; name=:unit)
        push!(unit, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5)))
        placed = Site(; from=unit, origin=(10, 10))
        @test extent(placed) == _box(0, 0, 3, 5)
        holder = Site()
        push!(holder, placed)
        @test extent(holder) == _box(10, 10, 13, 15)
    end

    @testset "a site prints as what distinguishes it" begin
        @test occursin("path=", string(Site(; path="A")))
        @test occursin("name=:core", string(Site(; name=:core)))
        @test occursin("from=", string(Site(; from=Site(; name=:core))))
    end
end

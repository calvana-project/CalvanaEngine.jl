# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, Point, R90, R180, WEST, EAST
using CalvanaEngine.Floorplan: ChipFloorplan, Site, bind!, extent, validate_floorplan
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Floorplan: Subdivision
using Test

@testset "chip floorplan" begin
    @testset "a floorplan holds each layer's root by name" begin
        floorplan = ChipFloorplan()
        @test isempty(floorplan.layers)
        root = Site(; extent=AARect(0, 0, 10, 10))
        floorplan.layers[:DIE] = root
        @test floorplan.layers[:DIE] === root
    end

    @testset "undeclared, adjacency has no cap and the tolerance is not set" begin
        floorplan = ChipFloorplan()
        @test floorplan.adjacency_distance == Inf
        @test floorplan.tolerance === nothing
        declared = ChipFloorplan(; adjacency_distance=0.5, tolerance=1e-6)
        @test declared.adjacency_distance == 0.5
        @test declared.tolerance == 1e-6
    end

    @testset "a negative distance or tolerance is refused" begin
        @test_throws ArgumentError ChipFloorplan(; adjacency_distance=-1)
        @test_throws ArgumentError ChipFloorplan(; tolerance=-1e-9)
        @test_throws ArgumentError ChipFloorplan(; adjacency_distance=NaN)
        # The generated constructor must not be a way around the check.
        @test_throws ArgumentError ChipFloorplan(
            Dict{Symbol,Site}(),
            Dict{Symbol,Vector{Pair{AARegion,Float64}}}(),
            -1.0,
            nothing,
        )
    end

    @testset "the worked example's extents and claims" begin
        floorplan, s = _example()
        @test extent(s.b) == AARegion(AARect(0, 0, 4, 6))
        @test extent(s.c) == AARegion(AARect(0, 0, 4, 6))
        @test extent(s.a) == AARect(0, 0, 4, 6) ∪ AARect(5, 0, 11, 4)
        @test extent(s.e) == AARegion(AARect(30, 0, 50, 30))
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "a layer's root names nothing and sits at the global origin" begin
        root = Site(; extent=AARect(0, 0, 10, 10), path="/S0")
        @test_throws ArgumentError validate_floorplan(_one_layer(root))
        root = Site(; extent=AARect(0, 0, 10, 10), origin=(1, 0))
        @test_throws ArgumentError validate_floorplan(_one_layer(root))
        root = Site(; extent=AARect(0, 0, 10, 10), orientation=R90)
        @test_throws ArgumentError validate_floorplan(_one_layer(root))
    end

    @testset "a site that states nothing is refused" begin
        floorplan, s = _example()
        push!(s.a, Site(; path="CORE_2"))
        @test_throws ArgumentError validate_floorplan(floorplan)
        @test_throws ArgumentError validate_floorplan(_one_layer(Site()))
    end

    @testset "a footprint on an unbound site is refused" begin
        # A footprint is what a node occupies, so it needs the node named.
        floorplan, s = _example()
        push!(s.e, Site(; footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(floorplan)
    end

    @testset "an unbound placement of a template with a footprint is refused" begin
        core = Site(; name=:core, footprint=AARect(0, 0, 1, 1))
        floorplan, s = _example()
        push!(s.a, Site(; from=core))
        @test_throws ArgumentError validate_floorplan(floorplan)
        bind!(s.a.contains[end], "CORE_2")
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "an absolute path must start with its base" begin
        floorplan, s = _example()
        push!(s.a, Site(; path="/S0/C1/CORE_1", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(floorplan)
    end

    @testset "an unbound site passes its base through" begin
        floorplan, s = _example()
        push!(s.c, Site(; path="/S1/X", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(floorplan)
        floorplan, s = _example()
        push!(s.c, Site(; path="/S0/C0/CORE_9", footprint=AARect(0, 0, 1, 1)))
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "starts with compares whole segments, not text" begin
        floorplan, s = _example()
        bind!(s.a, "/S0/C")
        push!(s.a, Site(; path="/S0/C0/CORE_9", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(floorplan)
    end

    @testset "under no bound site any absolute path is accepted" begin
        floorplan, s = _example()
        push!(s.e, Site(; path="/ANYWHERE", footprint=AARect(0, 0, 1, 1)))
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "one node is named by at most one site on a layer" begin
        floorplan, s = _example()
        push!(s.die, Site(; path="/S0/C0", extent=AARect(40, 0, 41, 1)))
        @test_throws ArgumentError validate_floorplan(floorplan)
        # A relative path and an absolute one naming the same node collide too.
        floorplan, s = _example()
        push!(s.a, Site(; path="/S0/C0/CORE_0", footprint=AARect(10, 10, 11, 11)))
        @test_throws ArgumentError validate_floorplan(floorplan)
    end

    @testset "the same node on two layers is two statements, not a conflict" begin
        floorplan, s = _example()
        other = Site(; extent=AARect(0, 0, 50, 30))
        push!(other, Site(; path="/S0/C0", extent=AARect(0, 0, 1, 1)))
        floorplan.layers[:INTERPOSER] = other
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "a template with an absolute path, placed twice, names its node twice" begin
        unit = Site(; name=:unit)
        push!(unit, Site(; path="/S0/SHARED", footprint=AARect(0, 0, 1, 1)))
        root = Site(; extent=AARect(0, 0, 50, 30))
        push!(root, Site(; from=unit, path="/S0/C0"))
        push!(root, Site(; from=unit, path="/S0/C1", origin=(10, 0)))
        @test_throws ArgumentError validate_floorplan(_one_layer(root))
    end

    @testset "a template with relative paths names a node under each placement" begin
        unit = Site(; name=:unit)
        push!(unit, Site(; path="CORE_0", footprint=AARect(0, 0, 1, 1)))
        root = Site(; extent=AARect(0, 0, 50, 30))
        push!(root, Site(; from=unit, path="/S0/C0"))
        push!(root, Site(; from=unit, path="/S0/C1", origin=(10, 0)))
        floorplan = _one_layer(root)
        @test validate_floorplan(floorplan) === floorplan
    end

    @testset "one site object held in two places is refused" begin
        # Editing it would change both places at once, which no document can say.
        floorplan, s = _example()
        push!(s.e, s.b)
        @test_throws ArgumentError validate_floorplan(floorplan)
        floorplan, s = _example()
        floorplan.layers[:OTHER] = Site(; extent=AARect(0, 0, 1, 1))
        push!(floorplan.layers[:OTHER], s.a)
        @test_throws ArgumentError validate_floorplan(floorplan)
    end

    @testset "a site that holds itself is refused rather than walked forever" begin
        floorplan, s = _example()
        push!(s.b, s.a)
        @test_throws ArgumentError validate_floorplan(floorplan)
        unit = Site(; name=:unit)
        push!(unit, Site(; from=unit, path="INNER"))
        root = Site(; extent=AARect(0, 0, 50, 30))
        push!(root, Site(; from=unit, path="/S0"))
        @test_throws ArgumentError validate_floorplan(_one_layer(root))
    end

    @testset "the refusal names the layer and the site" begin
        floorplan, s = _example()
        push!(s.a, Site(; path="/S0/C1/CORE_1", footprint=AARect(0, 0, 1, 1)))
        message = try
            validate_floorplan(floorplan)
            ""
        catch error
            sprint(showerror, error)
        end
        @test occursin("DIE", message)
        @test occursin("/S0/C1/CORE_1", message)
        @test occursin("/S0/C0", message)
    end
end

@testset "a subdivision is refused where it would cut nothing" begin
    # A heatsink: the layer's subdivision cuts its outline, with or without sites inside.
    body = Site(; extent=AARect(0, 0, 50, 30), subdivision=Subdivision(:grid_2x2))
    push!(body, Site(; extent=AARect(0, 0, 10, 10)))
    @test validate_floorplan(_one_layer(body)) isa ChipFloorplan
    # A site with a subdivision and no footprint cuts nothing.
    inside = Site(; extent=AARect(0, 0, 10, 10), subdivision=Subdivision(:grid_2x2))
    plane = _plane()
    push!(plane, inside)
    @test_throws "on layer `DIE`, an unbound site has a subdivision and no footprint, so it " *
        "cuts nothing" validate_floorplan(_one_layer(plane))
    # Its own footprint is what it cuts.
    inside.footprint = AARegion(AARect(0, 0, 2, 2))
    inside.path = NodePath("/S0/CORE_0")
    @test validate_floorplan(_one_layer(plane)) isa ChipFloorplan
end

@testset "a vertical coupling the floorplan cannot apply is refused" begin
    function coupled(regions...)
        floorplan = _one_layer(_plane())
        floorplan.vertical_coupling[:DIE] = collect(Pair{AARegion,Float64}, regions)
        return floorplan
    end
    @test validate_floorplan(coupled(AARegion(AARect(0, 0, 5, 5)) => 0)) isa ChipFloorplan
    @test_throws "region 2 of the vertical coupling of layer `DIE` has no area" validate_floorplan(
        coupled(AARegion(AARect(0, 0, 5, 5)) => 2, AARegion() => 2)
    )
    for value in (-1, Inf, NaN)
        @test_throws "must be finite and not negative" validate_floorplan(
            coupled(AARegion(AARect(0, 0, 5, 5)) => value)
        )
    end
    floorplan = _one_layer(_plane())
    floorplan.vertical_coupling[:TOP] = [AARegion(AARect(0, 0, 5, 5)) => 2]
    @test_throws "names layer `TOP`, which the floorplan does not draw" validate_floorplan(
        floorplan
    )
end

@testset "a subdivision is not inherited by the sites below" begin
    # A footprint below the site does not make its subdivision cut anything.
    chiplet = Site(; path="/S0/C0", subdivision=Subdivision(:grid_2x2))
    push!(chiplet, Site(; path="CORE_0", footprint=AARect(0, 0, 2, 2)))
    plane = _plane()
    push!(plane, chiplet)
    @test_throws "`/S0/C0` has a subdivision and no footprint, so it cuts nothing; a " *
        "subdivision cuts only the footprint of the site it is written on" validate_floorplan(
        _one_layer(plane)
    )
    # Nor does a layer's: its subdivision cuts its outline, which makes no tiles here.
    floorplan, s = _example()
    s.die.subdivision = Subdivision(:grid_2x2)
    @test_throws "layer `DIE` has a subdivision and footprints" validate_floorplan(
        floorplan
    )
end

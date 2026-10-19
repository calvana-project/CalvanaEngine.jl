# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, R90, R180
using CalvanaEngine.Floorplan:
    ChipFloorplan,
    FlatFloorplan,
    FlatSite,
    Site,
    bind!,
    claims,
    tolerance,
    validate_floorplan
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Floorplan: Subdivision
using Test

"""
    _two_placements() -> ChipFloorplan

Return a floorplan whose one layer, `DIE`, places the template `ccd` twice: at `(1, 1)` as
`/S0/CCD_0`, and turned `R180` at `(31, 9)` as `/S0/CCD_1`. The template declares an extent
and holds one core, `CORE_0`, cut by its own subdivision.
"""
function _two_placements()
    ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 8))
    push!(
        ccd,
        Site(;
            path="CORE_0", footprint=AARect(0, 0, 3, 5), subdivision=Subdivision(:grid_2x2)
        ),
    )
    root = Site(; extent=AARect(0, 0, 40, 20))
    push!(root, Site(; from=ccd, path="/S0/CCD_0", origin=(1, 1)))
    push!(root, Site(; from=ccd, path="/S0/CCD_1", origin=(31, 9), orientation=R180))
    return _one_layer(root)
end

@testset "flat floorplan" begin
    @testset "each named site lands in the global frame, through unbound frames" begin
        floorplan, _ = _example()
        sites = FlatFloorplan(floorplan).sites[:DIE]
        core_1 = only(filter(site -> site.path == NodePath("/S0/C0/CORE_1"), sites))
        # CORE_1 sits in an unbound frame turned R90, inside /S0/C0 at (2, 2).
        @test core_1.footprint == AARegion(AARect(7, 2, 13, 6))
        @test core_1.claim == AARegion(AARect(7, 2, 13, 6))
        @test core_1.declared_extent === nothing
        @test core_1.subdivision === nothing
    end

    @testset "sites come depth first, in the order added; unbound sites give none" begin
        floorplan, _ = _example()
        @test [site.path for site in FlatFloorplan(floorplan).sites[:DIE]] == [
            NodePath("/S0/C0"),
            NodePath("/S0/C0/CORE_0"),
            NodePath("/S0/C0/CORE_1"),
            NodePath("/S1/HBM_0"),
        ]
    end

    @testset "a site naming a node with no footprint has none" begin
        floorplan, _ = _example()
        chiplet = first(FlatFloorplan(floorplan).sites[:DIE])
        @test chiplet.path == NodePath("/S0/C0")
        @test chiplet.footprint === nothing
        @test chiplet.claim == AARect(2, 2, 6, 8) ∪ AARect(7, 2, 13, 6)
    end

    @testset "a template placed twice gives each placement its own sites, with its fields" begin
        sites = FlatFloorplan(_two_placements()).sites[:DIE]
        @test [site.path for site in sites] == [
            NodePath("/S0/CCD_0"),
            NodePath("/S0/CCD_0/CORE_0"),
            NodePath("/S0/CCD_1"),
            NodePath("/S0/CCD_1/CORE_0"),
        ]
        ccd_1 = sites[3]
        @test ccd_1.declared_extent == AARegion(AARect(17, 1, 31, 9))
        @test ccd_1.claim == ccd_1.declared_extent
        @test ccd_1.subdivision === nothing
        @test sites[4].footprint == AARegion(AARect(28, 4, 31, 9))
    end

    @testset "an extent declared as boundingbox is not a declared region" begin
        root = Site(; extent=AARect(0, 0, 20, 20))
        group = Site(; path="/S0/C0", extent=:boundingbox)
        push!(group, Site(; path="CORE_0", footprint=AARect(1, 1, 2, 2)))
        push!(group, Site(; path="CORE_1", footprint=AARect(5, 5, 6, 6)))
        push!(root, group)
        chiplet = first(FlatFloorplan(_one_layer(root)).sites[:DIE])
        @test chiplet.declared_extent === nothing
        @test chiplet.claim == AARegion(AARect(1, 1, 6, 6))
    end

    @testset "each layer has its outline, and its remainders with their subdivisions" begin
        die = Site(; extent=AARect(0, 0, 20, 10))
        push!(die, Site(; path="/S0/CORE_0", footprint=AARect(1, 1, 5, 7)))
        sink = Site(; extent=AARect(0, 0, 20, 10), subdivision=Subdivision(:grid_2x2))
        # Undeclared, a layer's outline is what its root holds.
        lid = Site()
        push!(lid, Site(; extent=AARect(2, 2, 4, 4)))
        floorplan = ChipFloorplan(; layers=Dict(:DIE => die, :SINK => sink, :LID => lid))
        flat = FlatFloorplan(floorplan)
        @test flat.outlines[:DIE] == AARegion(AARect(0, 0, 20, 10))
        @test flat.outlines[:LID] == AARegion(AARect(2, 2, 4, 4))
        left(region, subdivision=nothing, path=nothing) = (; region, subdivision, path)
        @test flat.remainders[:SINK] ==
            [left(AARegion(AARect(0, 0, 20, 10)), Subdivision(:grid_2x2))]
        # A site with a footprint has none; the layer's is its outline less that footprint.
        @test flat.remainders[:DIE] ==
            [left(setdiff(AARegion(AARect(0, 0, 20, 10)), AARect(1, 1, 5, 7)))]
        # An outline computed from what the root holds leaves nothing of its own.
        @test flat.remainders[:LID] ==
            [left(AARegion()), left(AARegion(AARect(2, 2, 4, 4)))]
        @test isempty(flat.sites[:SINK])
    end

    @testset "a remainder is the extent less the sites held, in the global frame" begin
        group = Site(; origin=(10, 0), extent=AARect(0, 0, 6, 4))
        group.subdivision = Subdivision(:grid_2x2)
        push!(group, Site(; origin=(1, 0), extent=AARect(0, 0, 2, 4)))
        root = Site(; extent=AARect(0, 0, 20, 10))
        push!(root, group)
        remainders = FlatFloorplan(_one_layer(root)).remainders[:DIE]
        @test length(remainders) == 3
        @test remainders[2].region == AARect(10, 0, 11, 4) ∪ AARect(13, 0, 16, 4)
        @test remainders[2].subdivision == Subdivision(:grid_2x2)
        @test remainders[3].region == AARegion(AARect(11, 0, 13, 4))
        @test remainders[3].subdivision === nothing
        # A remainder knows the node its site names, and none for an unbound one.
        @test all(left -> left.path === nothing, remainders)
        named = Site(; path="/S0/C0", extent=AARect(0, 0, 5, 5))
        root = _one_layer(Site(; extent=AARect(0, 0, 20, 10)))
        push!(root.layers[:DIE], named)
        @test FlatFloorplan(root).remainders[:DIE][2].path == NodePath("/S0/C0")
    end

    @testset "each layer's vertical coupling is read once, as written" begin
        floorplan = _one_layer(_plane())
        floorplan.vertical_coupling[:DIE] = [AARegion(AARect(0, 0, 10, 10)) => 2]
        flat = FlatFloorplan(floorplan)
        @test flat.vertical_coupling ==
            Dict(:DIE => [AARegion(AARect(0, 0, 10, 10)) => 2.0])
        # An edit to the floorplan afterwards does not reach it.
        push!(floorplan.vertical_coupling[:DIE], AARegion(AARect(10, 0, 20, 10)) => 3)
        @test length(flat.vertical_coupling[:DIE]) == 1
        @test FlatFloorplan(_one_layer(_plane())).vertical_coupling == Dict()
    end

    @testset "each site carries its own subdivision, never one from above" begin
        root = Site(; extent=AARect(0, 0, 40, 20))
        chiplet = Site(; path="/S0/C0", extent=AARect(0, 0, 20, 20))
        push!(chiplet, Site(; path="CORE_0", footprint=AARect(0, 0, 4, 6)))
        own = Site(;
            path="CORE_1", footprint=AARect(5, 0, 9, 6), subdivision=Subdivision(:grid_2x2)
        )
        push!(chiplet, own)
        push!(root, chiplet)
        push!(root, Site(; path="/S0/HBM_0", footprint=AARect(30, 0, 35, 10)))
        cuts = Dict(
            site.path => site.subdivision for
            site in FlatFloorplan(_one_layer(root)).sites[:DIE]
        )
        @test cuts[NodePath("/S0/C0/CORE_0")] === nothing
        @test cuts[NodePath("/S0/HBM_0")] === nothing
        @test cuts[NodePath("/S0/C0/CORE_1")] == Subdivision(:grid_2x2)
    end

    @testset "a template's subdivision reaches its footprints at every placement" begin
        sites = FlatFloorplan(_two_placements()).sites[:DIE]
        cores = filter(site -> site.footprint !== nothing, sites)
        @test length(cores) == 2
        @test all(site -> site.subdivision == Subdivision(:grid_2x2), cores)
    end

    @testset "the floorplan's settings are carried over" begin
        floorplan = ChipFloorplan(; adjacency_distance=0.5, tolerance=1e-6)
        floorplan.layers[:DIE] = _plane()
        flat = FlatFloorplan(floorplan)
        @test flat.adjacency_distance == 0.5
        @test flat.tolerance == 1e-6
    end

    @testset "an edit made after flattening does not reach it" begin
        floorplan, s = _example()
        flat = FlatFloorplan(floorplan)
        before = deepcopy(flat)
        bind!(s.b, "CORE_9")
        s.die.extent = AARegion(AARect(0, 0, 60, 30))
        @test flat == before
        @test flat != FlatFloorplan(floorplan)
    end

    @testset "equal flat floorplans hash alike" begin
        a = FlatFloorplan(first(_example()))
        b = FlatFloorplan(first(_example()))
        @test a == b
        @test hash(a) == hash(b)
        @test hash(a.sites[:DIE][1]) == hash(b.sites[:DIE][1])
        @test length(Set([a.sites[:DIE]; b.sites[:DIE]])) == 4
    end

    @testset "the floorplan is validated first" begin
        floorplan, s = _example()
        push!(s.die, Site(; path="/S0/C0", extent=AARect(40, 0, 41, 1)))
        @test_throws "two sites name the node `/S0/C0`" FlatFloorplan(floorplan)
    end
end

@testset "claims" begin
    @testset "each named node's extent, carried into the global frame" begin
        floorplan, _ = _example()
        # CORE_1 sits in an unbound frame turned R90, which names no node itself.
        @test claims(floorplan, :DIE) == Dict(
            NodePath("/S0/C0") => AARect(2, 2, 6, 8) ∪ AARect(7, 2, 13, 6),
            NodePath("/S0/C0/CORE_0") => AARegion(AARect(2, 2, 6, 8)),
            NodePath("/S0/C0/CORE_1") => AARegion(AARect(7, 2, 13, 6)),
            NodePath("/S1/HBM_0") => AARegion(AARect(32, 2, 40, 12)),
        )
    end

    @testset "a template placed twice gives each placement's nodes their own claims" begin
        ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 8))
        push!(ccd, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5)))
        root = Site(; extent=AARect(0, 0, 40, 20))
        push!(root, Site(; from=ccd, path="/S0/CCD_0", origin=(1, 1)))
        push!(root, Site(; from=ccd, path="/S0/CCD_1", origin=(31, 9), orientation=R180))
        found = claims(_one_layer(root), :DIE)
        @test found[NodePath("/S0/CCD_0")] == AARegion(AARect(1, 1, 15, 9))
        @test found[NodePath("/S0/CCD_0/CORE_0")] == AARegion(AARect(1, 1, 4, 6))
        @test found[NodePath("/S0/CCD_1")] == AARegion(AARect(17, 1, 31, 9))
        @test found[NodePath("/S0/CCD_1/CORE_0")] == AARegion(AARect(28, 4, 31, 9))
    end

    @testset "a layer holding no named site claims nothing" begin
        @test isempty(claims(_one_layer(Site(; extent=AARect(0, 0, 5, 5))), :DIE))
    end

    @testset "a layer the floorplan does not have is refused, naming those it has" begin
        floorplan, _ = _example()
        @test_throws "no layer `LID`; its layers are `DIE`" claims(floorplan, :LID)
    end

    @testset "the floorplan is validated first" begin
        floorplan, s = _example()
        push!(s.die, Site(; path="/S0/C0", extent=AARect(40, 0, 41, 1)))
        @test_throws "two sites name the node `/S0/C0`" claims(floorplan, :DIE)
    end
end

@testset "tolerance" begin
    @testset "a declared tolerance is the one used" begin
        floorplan = ChipFloorplan(; layers=Dict(:DIE => _plane()), tolerance=1e-6)
        @test tolerance(FlatFloorplan(floorplan)) == 1e-6
    end

    @testset "a declared tolerance of zero is kept, not replaced by the default" begin
        floorplan = ChipFloorplan(; layers=Dict(:DIE => _plane()), tolerance=0)
        @test tolerance(FlatFloorplan(floorplan)) == 0
    end

    @testset "the default scales with the longest side of the drawing" begin
        # The plane is 50 wide and 30 high, so its longest side is 50.
        @test tolerance(FlatFloorplan(_one_layer(_plane()))) == sqrt(eps(Float64)) * 50
        large = Site(; extent=AARect(0, 0, 50e6, 30e6))
        @test tolerance(FlatFloorplan(_one_layer(large))) == sqrt(eps(Float64)) * 50e6
    end

    @testset "the default reaches every layer and every footprint" begin
        # The die is 50 by 30; a footprint drawn past it on a second layer widens the box.
        wide = Site()
        push!(wide, Site(; path="/S1/HBM_0", origin=(60, 0), footprint=AARect(0, 0, 20, 5)))
        floorplan = ChipFloorplan(; layers=Dict(:DIE => _plane(), :TOP => wide))
        @test tolerance(FlatFloorplan(floorplan)) == sqrt(eps(Float64)) * 80
    end

    @testset "a floorplan with nothing drawn has a tolerance of zero" begin
        @test tolerance(FlatFloorplan(ChipFloorplan())) == 0
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, Point, R90, R180, WEST, EAST
using CalvanaEngine.Floorplan:
    ChipFloorplan, Site, bind!, claims, extent, validate_floorplan
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Vocabulary: Subdivision
using Test

# The worked example: one layer, a chiplet holding one core directly and one inside an
# unbound frame, and a memory stack inside an unbound outline.
#
#   DIE, extent [0, 0, 50, 30]
#   ├── A  /S0/C0 at (2, 2)
#   │   ├── B  CORE_0, footprint [0, 0, 4, 6]
#   │   └── C  unbound, at (11, 0), turned R90
#   │       └── D  CORE_1, footprint [0, 0, 4, 6]
#   └── E  unbound, extent [30, 0, 50, 30]
#       └── F  /S1/HBM_0 at (32, 2), footprint [0, 0, 8, 10]
"""
    _example() -> (ChipFloorplan, NamedTuple)

Return the worked example's floorplan and its sites by letter.
"""
function _example()
    die = Site(; extent=AARect(0, 0, 50, 30))
    a = Site(; path="/S0/C0", origin=(2, 2))
    b = Site(; path="CORE_0", footprint=AARect(0, 0, 4, 6))
    c = Site(; origin=(11, 0), orientation=R90)
    d = Site(; path="CORE_1", footprint=AARect(0, 0, 4, 6))
    e = Site(; extent=AARect(30, 0, 50, 30))
    f = Site(; path="/S1/HBM_0", origin=(32, 2), footprint=AARect(0, 0, 8, 10))
    push!(c, d)
    push!(a, b)
    push!(a, c)
    push!(e, f)
    push!(die, a)
    push!(die, e)
    floorplan = ChipFloorplan()
    floorplan.layers[:DIE] = die
    return floorplan, (; die, a, b, c, d, e, f)
end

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
        @test_throws ArgumentError ChipFloorplan(Dict{Symbol,Site}(), -1.0, nothing)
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

@testset "a layer's subdivision is for a layer whose tiles come from no node" begin
    # A heatsink: an outline and a subdivision, and no site naming a node.
    body = Site(; extent=AARect(0, 0, 50, 30), subdivision=Subdivision(:grid_4x4))
    push!(body, Site(; extent=AARect(0, 0, 10, 10)))
    @test validate_floorplan(_one_layer(body)) isa ChipFloorplan
    # On a layer holding sites that name nodes, the two subdivisions would contradict.
    floorplan, s = _example()
    s.die.subdivision = Subdivision(:grid_4x4)
    @test_throws "has a subdivision and holds sites naming nodes" validate_floorplan(
        floorplan
    )
end

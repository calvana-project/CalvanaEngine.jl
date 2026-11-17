# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: validate_chip
using CalvanaEngine.Floorplan: FlatFloorplan
using CalvanaEngine.Paths: NodePath
using Test

"""The tree `_link_chip` uses by default: `/S0/C0/CORE_0`, `/S0/C0/CORE_1` and `/S0/HBM_0`."""
const _LINK_TREE = """
  - socket: S0
    contains:
      - chiplet: C0
        contains:
          - block: CORE_0
          - block: CORE_1
      - block: HBM_0
"""

"""The membership giving every *Node* the domains `VDD`, `CLK` and `default`."""
const _LINK_DOMAINS = """
    vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
    voltage_domains: {VDD: "**"}
    clock_domains: {CLK: "**"}
    power_models: {default: "**"}
    """

"""
    _link_chip(; stack, tree, domains) -> ChipDescription

Return a chip document with one material, the `stack:` and `tree:` sections given as YAML
text, and `domains`, by default `_LINK_DOMAINS`.
"""
function _link_chip(; stack="""
                            - layer: DIE
                              material: silicon
                              thickness: 0.7
                              datum: true
                          """, tree=_LINK_TREE, domains=_LINK_DOMAINS)
    return parse_config(
        domains *
        "materials:\n  silicon: {conductivity: 150, density: 2330, specific_heat: 700}\n" *
        "stack:\n$(stack)tree:\n$(tree)",
    )
end

"""
    _link_plan(sites; layers) -> ChipFloorplan

Return a floorplan whose layer `DIE`, `[0, 0, 20, 10]`, holds `sites`, YAML list entries
indented for `contains:`, followed by `layers`, further layer entries.
"""
function _link_plan(sites::AbstractString; layers::AbstractString="")
    return parse_floorplan(
        "floorplan:\n  - layer: DIE\n    extent: [0, 0, 20, 10]\n    contains:\n" *
        sites *
        layers,
    )
end

"""The three leaves of `_link_chip`'s tree, each placed on `DIE`."""
const _LINK_PLACED = """
      - path: /S0/C0/CORE_0
        footprint: [1, 1, 5, 7]
      - path: /S0/C0/CORE_1
        footprint: [6, 1, 10, 7]
      - path: /S0/HBM_0
        footprint: [12, 1, 19, 9]
"""

"""
    _link_problems(description, floorplan) -> Vector{String}

Return the problems `validate_chip` lists, one per line, or throw if it finds none.
"""
function _link_problems(description, floorplan)
    message = try
        validate_chip(description, floorplan)
        error("validate_chip found no problem")
    catch problem
        problem isa ArgumentError || rethrow()
        problem.msg
    end
    return [chopprefix(line, "  - ") for line in split(message, '\n')[2:end]]
end

@testset "validate_chip" begin
    @testset "a chip whose documents agree passes, and nothing is returned" begin
        @test validate_chip(_link_chip(), _link_plan(_LINK_PLACED)) === nothing
    end

    @testset "a leaf lacking some kind of domain is refused, naming what it lacks" begin
        partial = """
            vocabulary:
              voltage_domains: [VDD]
              clock_domains: [CLK]
              power_models: [default]
            voltage_domains: {VDD: "/S0/C0/**"}
            clock_domains: {CLK: "/S0/C0/**"}
            power_models: {default: "/S0/C0/CORE_0"}
            """
        tail =
            "every leaf is a heat source and carries one of each kind of domain (voltage " *
            "domain, clock domain, power model), by attribute or by membership. A part " *
            "that dissipates nothing belongs to the floorplan alone"
        @test _link_problems(_link_chip(; domains=partial), _link_plan(_LINK_PLACED)) == [
            "`/S0/C0/CORE_1` has no power model; " * tail,
            "`/S0/HBM_0` has no voltage domain and no clock domain and no power model; " *
            tail,
        ]
    end

    @testset "a floorplan layer the stack does not have is refused, and the reverse" begin
        lid = "  - layer: LID\n    extent: [0, 0, 20, 10]\n"
        found = _link_problems(_link_chip(), _link_plan(_LINK_PLACED; layers=lid))
        @test found == [
            "the floorplan has layer `LID`, which the stack does not; the stack has `DIE`"
        ]
        sink = """
              - layer: SINK
                material: silicon
                thickness: 1
                on: DIE
            """
        stacked = _link_chip(;
            stack="  - layer: DIE\n    material: silicon\n" *
                  "    thickness: 0.7\n    datum: true\n" *
                  sink,
        )
        @test only(_link_problems(stacked, _link_plan(_LINK_PLACED))) ==
            "the stack has layer `SINK`, which the floorplan does not draw; give it an " *
              "entry with its extent"
    end

    @testset "a path naming no node is refused, naming the node it reaches" begin
        sites = replace(_LINK_PLACED, "/S0/HBM_0" => "/S0/HBM_9")
        found = _link_problems(_link_chip(), _link_plan(sites))
        @test "on layer `DIE`, `/S0/HBM_9` names no node of the tree; `/S0` holds `C0`, " *
              "`HBM_0`" in found
    end

    @testset "a footprint on a node that is not a leaf is refused" begin
        sites = _LINK_PLACED * "      - path: /S0/C0\n        footprint: [0, 0, 1, 1]\n"
        found = _link_problems(_link_chip(), _link_plan(sites))
        @test only(filter(line -> occursin("not a leaf", line), found)) ==
            "on layer `DIE`, `/S0/C0` has a footprint but is not a leaf; a footprint is " *
              "what a leaf occupies, and `/S0/C0` holds `CORE_0`, `CORE_1`"
    end

    @testset "an extent on a node that is not a leaf is its claim, and passes" begin
        sites = "      - path: /S0/C0\n        extent: [0, 0, 11, 8]\n" * _LINK_PLACED
        @test validate_chip(_link_chip(), _link_plan(sites)) === nothing
    end

    @testset "a subdivision on a site or a layer is the floorplan's alone" begin
        # The chip document says nothing about subdivisions, so nothing is checked here.
        sites = replace(
            _LINK_PLACED,
            "footprint: [12, 1, 19, 9]" => "footprint: [12, 1, 19, 9]\n        subdivision: grid_3x3",
        )
        @test validate_chip(_link_chip(), _link_plan(sites)) === nothing
    end

    @testset "a leaf no site places is refused" begin
        sites = replace(
            _LINK_PLACED,
            "      - path: /S0/HBM_0\n        footprint: [12, 1, 19, 9]\n" => "",
        )
        @test only(_link_problems(_link_chip(), _link_plan(sites))) ==
            "`/S0/HBM_0` is a leaf no site places; give it a footprint on some layer"
    end

    @testset "a leaf with an extent and no footprint is refused" begin
        sites = replace(
            _LINK_PLACED, "footprint: [12, 1, 19, 9]" => "extent: [12, 1, 19, 9]"
        )
        @test only(_link_problems(_link_chip(), _link_plan(sites))) ==
            "`/S0/HBM_0` is a leaf no site places; give it a footprint on some layer"
    end

    @testset "a misspelt path is named beside the leaf it was probably meant for" begin
        sites = replace(_LINK_PLACED, "/S0/C0/CORE_1" => "/S0/C0/CORE_9")
        @test _link_problems(_link_chip(), _link_plan(sites)) == [
            "`/S0/C0/CORE_1` is a leaf no site places; give it a footprint on some layer. " *
            "On layer `DIE`, `/S0/C0/CORE_9` names no node beside it",
            "on layer `DIE`, `/S0/C0/CORE_9` names no node of the tree; `/S0/C0` holds " *
            "`CORE_0`, `CORE_1`",
        ]
    end

    @testset "every problem is listed at once, sorted by layer and then by path" begin
        chip = _link_chip()
        sites =
            "      - path: /S0/C0/CORE_9\n        footprint: [6, 1, 10, 7]\n" *
            "      - path: /S0/C0/CORE_0\n        footprint: [1, 1, 5, 7]\n" *
            "      - path: /S0/HBM_0\n        footprint: [12, 1, 19, 9]\n" *
            "      - path: /S0/C0\n        footprint: [0, 0, 1, 1]\n"
        lid = "  - layer: LID\n    extent: [0, 0, 20, 10]\n"
        found = _link_problems(chip, _link_plan(sites; layers=lid))
        @test length(found) == 4
        @test startswith(found[1], "`/S0/C0/CORE_1` is a leaf no site places")
        @test startswith(
            found[2], "on layer `DIE`, `/S0/C0` has a footprint but is not a leaf"
        )
        @test startswith(found[3], "on layer `DIE`, `/S0/C0/CORE_9` names no node")
        @test startswith(found[4], "the floorplan has layer `LID`")
        @test _link_problems(chip, _link_plan(sites; layers=lid)) == found
        @test_throws "have 4 problems:" validate_chip(chip, _link_plan(sites; layers=lid))
    end

    @testset "each document's own checks come first, and stop at their first problem" begin
        # Two sites naming one node: the floorplan's own rule, reported alone.
        twice = _LINK_PLACED * "      - path: /S0/HBM_0\n        extent: [0, 0, 1, 1]\n"
        @test_throws "two sites name the node `/S0/HBM_0`" validate_chip(
            _link_chip(), _link_plan(twice)
        )
    end
end

@testset "the floorplan's rules over a whole layer" begin
    # `/S0/C0` holds CORE_0 and CORE_1; HBM_0 is beside it, under `/S0`.
    problems(sites) = _link_problems(_link_chip(), _link_plan(sites))
    placed(core_1, hbm) = """
              - path: /S0/C0/CORE_0
                footprint: [1, 1, 5, 7]
              - path: /S0/C0/CORE_1
                footprint: $(core_1)
              - path: /S0/HBM_0
                footprint: $(hbm)
        """
    in_cluster(extent, core_1) = """
              - path: /S0/C0
                extent: $(extent)
                contains:
                  - path: CORE_0
                    footprint: [1, 1, 5, 7]
                  - path: CORE_1
                    footprint: $(core_1)
              - path: /S0/HBM_0
                footprint: [12, 1, 19, 9]
        """

    @testset "two footprints that overlap are refused once, with the area they share" begin
        @test problems(placed("[4, 1, 10, 7]", "[12, 1, 19, 9]")) == [
            "on layer `DIE`, the footprints of `/S0/C0/CORE_0` and `/S0/C0/CORE_1` " *
            "overlap over an area of 6.0; two footprints on one layer may not overlap",
        ]
    end

    @testset "footprints that touch, or overlap by less than the tolerance, pass" begin
        chip = _link_chip()
        @test validate_chip(chip, _link_plan(placed("[5, 1, 10, 7]", "[10, 1, 19, 9]"))) ===
            nothing
        sliver = placed("[$(5 - 1e-12), 1, 10, 7]", "[12, 1, 19, 9]")
        @test validate_chip(chip, _link_plan(sliver)) === nothing
    end

    @testset "a footprint outside an extent declared above it is refused once" begin
        @test problems(in_cluster("[0, 0, 10, 10]", "[8, 1, 12, 7]")) == [
            "on layer `DIE`, the footprint of `/S0/C0/CORE_1` reaches outside the extent " *
            "`/S0/C0` declares",
        ]
        @test validate_chip(
            _link_chip(), _link_plan(in_cluster("[0, 0, 10, 10]", "[6, 1, 10, 7]"))
        ) === nothing
    end

    @testset "a footprint outside the extent its own site declares is refused" begin
        own = replace(
            _LINK_PLACED,
            "footprint: [12, 1, 19, 9]" => "footprint: [12, 1, 19, 9]\n        extent: [12, 1, 18, 9]",
        )
        @test "on layer `DIE`, the footprint of `/S0/HBM_0` reaches outside the extent " *
              "it declares" in problems(own)
    end

    @testset "two claims that overlap where neither node holds the other are refused" begin
        @test problems(in_cluster("[0, 0, 14, 10]", "[6, 1, 10, 7]")) == [
            "on layer `DIE`, the claims of `/S0/C0` and `/S0/HBM_0` overlap over an area " *
            "of 16.0, though neither node holds the other; a node's claim may overlap " *
            "only those of the nodes above and below it",
        ]
    end

    @testset "a claim outside the claim of a node above it is refused" begin
        nested = """
                  - path: /S0
                    extent: [0, 0, 10, 10]
                    contains:
                      - path: C0
                        extent: [0, 0, 11, 10]
                        contains:
                          - path: CORE_0
                            footprint: [1, 1, 5, 7]
                          - path: CORE_1
                            footprint: [6, 1, 10, 7]
                  - path: /S0/HBM_0
                    footprint: [12, 1, 19, 9]
            """
        found = problems(nested)
        @test "on layer `DIE`, the claim of `/S0/C0` reaches outside that of `/S0`, which " *
              "holds it" in found
        @test "on layer `DIE`, the footprint of `/S0/HBM_0` reaches outside the extent " *
              "`/S0` declares" in found
        @test length(found) == 2
    end
end

@testset "everything drawn on a layer lies inside its outline" begin
    chip = _link_chip(; stack="""
                            - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
                            - {layer: SINK, material: silicon, thickness: 5, on: DIE}
                        """)
    die(sites) = _link_plan(sites; layers="  - {layer: SINK, extent: [0, 0, 20, 10]}\n")
    on_sink(sites) = _link_plan(
        _LINK_PLACED;
        layers="  - layer: SINK\n    extent: [0, 0, 20, 10]\n    contains:\n" * sites,
    )

    @testset "a footprint drawn past the outline is refused" begin
        past = replace(_LINK_PLACED, "[12, 1, 19, 9]" => "[16, 1, 25, 9]")
        @test past != _LINK_PLACED
        @test _link_problems(chip, die(past)) == [
            "on layer `DIE`, the footprint of `/S0/HBM_0` reaches outside the layer's " *
            "outline over an area of 40.0, within [20.0, 1.0, 25.0, 9.0]",
        ]
    end

    @testset "a declared extent past the outline is refused once, not also for its leaves" begin
        cluster = """
              - path: /S0/C0
                extent: [0, 0, 22, 10]
                contains:
                  - {path: CORE_0, footprint: [1, 1, 5, 7]}
                  - {path: CORE_1, footprint: [6, 1, 10, 7]}
              - {path: /S0/HBM_0, footprint: [12, 1, 19, 9]}
        """
        found = _link_problems(chip, die(cluster))
        @test "on layer `DIE`, the extent `/S0/C0` declares reaches outside the layer's " *
              "outline over an area of 20.0, within [20.0, 0.0, 22.0, 10.0]" in found
        @test !any(line -> occursin("CORE", line), found)
    end

    @testset "an unbound site past the outline of a heatsink is refused" begin
        @test _link_problems(chip, on_sink("      - extent: [15, 0, 30, 10]\n")) == [
            "on layer `SINK`, an unbound site reaches outside the layer's outline over an " *
            "area of 100.0, within [20.0, 0.0, 30.0, 10.0]",
        ]
    end

    @testset "a computed extent is not reported for what it holds" begin
        # The frame's extent follows CORE_1 out; only CORE_1 itself is reported.
        framed = """
              - path: /S0/C0
                contains:
                  - {path: CORE_0, footprint: [1, 1, 5, 7]}
                  - origin: [18, 0]
                    contains:
                      - {path: CORE_1, footprint: [0, 1, 4, 7]}
              - {path: /S0/HBM_0, footprint: [12, 1, 17, 9]}
        """
        @test _link_problems(chip, die(framed)) == [
            "on layer `DIE`, the footprint of `/S0/C0/CORE_1` reaches outside the layer's " *
            "outline over an area of 12.0, within [20.0, 1.0, 22.0, 7.0]",
        ]
    end

    @testset "what touches the outline, or crosses it by less than the tolerance, passes" begin
        edge = replace(_LINK_PLACED, "[12, 1, 19, 9]" => "[12, 1, 20, 9]")
        @test validate_chip(chip, die(edge)) === nothing
        sliver = replace(_LINK_PLACED, "[12, 1, 19, 9]" => "[12, 1, $(20 + 1e-12), 9]")
        @test validate_chip(chip, die(sliver)) === nothing
    end
end

@testset "sites that overlap on a layer without footprints" begin
    chip = _link_chip(; stack="""
                            - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
                            - {layer: SINK, material: silicon, thickness: 5, on: DIE}
                        """)
    sink(sites) = _link_plan(
        _LINK_PLACED;
        layers="  - layer: SINK\n    extent: [0, 0, 20, 10]\n    contains:\n" * sites,
    )

    @testset "two sites that overlap are refused, with where they overlap" begin
        # Each site's area makes tiles here, so the overlap would be in the model twice.
        crossed = """
              - extent: [0, 0, 10, 10]
                subdivision: grid_2x2
              - extent: [5, 0, 15, 10]
        """
        @test _link_problems(chip, sink(crossed)) == [
            "on layer `SINK`, an unbound site and an unbound site overlap over an area of " *
            "50.0, within [5.0, 0.0, 10.0, 10.0]; on a layer without footprints every " *
            "site's area makes tiles, so sites may not overlap",
        ]
    end

    @testset "a site that reaches outside the one holding it is refused" begin
        reaching = """
              - extent: [0, 0, 10, 10]
                contains:
                  - extent: [8, 0, 12, 5]
        """
        @test _link_problems(chip, sink(reaching)) == [
            "on layer `SINK`, the layer's own area and an unbound site overlap over an " *
            "area of 10.0, within [10.0, 0.0, 12.0, 5.0]; on a layer without footprints " *
            "every site's area makes tiles, so sites may not overlap",
        ]
    end

    @testset "sites side by side, or one inside another, pass" begin
        apart = """
              - extent: [0, 0, 10, 10]
                contains:
                  - extent: [2, 2, 4, 4]
              - extent: [10, 0, 15, 10]
        """
        @test validate_chip(chip, sink(apart)) === nothing
    end

    @testset "on a layer with footprints, overlapping areas have no state and pass" begin
        outlines = """
              - extent: [0, 0, 10, 10]
              - extent: [5, 0, 15, 10]
        """
        @test validate_chip(_link_chip(), _link_plan(_LINK_PLACED * outlines)) === nothing
    end
end

@testset "layers in contact share area in the plane" begin
    # SINK rests on DIE; the paste on SINK's bottom face is for DIE and for DIE_B, a second
    # die beside DIE at the same elevation.
    with = "[DIE, DIE_B]"
    chip = _link_chip(;
        stack="""
            - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
            - {layer: DIE_B, material: silicon, thickness: 0.7, datum: true}
            - layer: SINK
              material: silicon
              thickness: 5
              on: DIE
              interface: {face: bottom, material: silicon, thickness: 0.1, with: $(with)}
        """
    )
    die_b(extent) = "  - {layer: DIE_B, extent: $(extent)}\n"
    sink(extent) = "  - {layer: SINK, extent: $(extent)}\n"
    plan(sink_at, die_b_at) =
        _link_plan(_LINK_PLACED; layers=sink(sink_at) * die_b(die_b_at))

    @testset "layers drawn over each other pass" begin
        @test validate_chip(chip, plan("[0, 0, 40, 10]", "[20, 0, 40, 10]")) === nothing
    end

    @testset "a layer drawn away from the layer it rests on is refused, once" begin
        @test _link_problems(chip, plan("[50, 0, 90, 10]", "[60, 0, 80, 10]")) == [
            "layer `SINK` rests on `DIE`, but the floorplan draws them apart: they share " *
            "no area in the plane",
        ]
    end

    @testset "an interface naming a layer its own does not touch is refused" begin
        @test _link_problems(chip, plan("[0, 0, 40, 10]", "[80, 0, 90, 10]")) == [
            "the interface on the bottom face of layer `SINK` names `DIE_B`, but the " *
            "floorplan draws `SINK` and `DIE_B` apart: they share no area in the plane",
        ]
    end

    @testset "a whole-face interface needs one contact that shares area" begin
        whole = _link_chip(;
            stack="""
                - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
                - {layer: DIE_B, material: silicon, thickness: 0.7, datum: true}
                - layer: SINK
                  material: silicon
                  thickness: 5
                  below: DIE_B
                  interface: {face: top, material: silicon, thickness: 0.1}
            """
        )
        # SINK hangs below DIE_B and touches only DIE in the plane: its top face meets
        # both, so the interface covers area through DIE.
        layers = sink("[0, 0, 20, 10]") * die_b("[60, 0, 80, 10]")
        found = _link_problems(whole, _link_plan(_LINK_PLACED; layers))
        @test found == [
            "layer `SINK` rests below `DIE_B`, but the floorplan draws them apart: they " *
            "share no area in the plane",
        ]
        layers = sink("[100, 0, 120, 10]") * die_b("[100, 0, 120, 10]")
        @test validate_chip(whole, _link_plan(_LINK_PLACED; layers)) === nothing
        layers = sink("[50, 0, 70, 10]") * die_b("[100, 0, 120, 10]")
        @test "the interface on the top face of layer `SINK` covers no area: the " *
              "floorplan draws `SINK` apart from every layer that face meets" in
            _link_problems(whole, _link_plan(_LINK_PLACED; layers))
    end
end

@testset "link pairs each flat site with the node it names" begin
    chip = _link_chip()
    sites = "      - path: /S0/C0\n        extent: [0, 0, 11, 8]\n" * _LINK_PLACED
    flat = FlatFloorplan(_link_plan(sites))
    linked = CalvanaEngine.Compile._link(chip, flat)
    @test [site.path for (site, _) in linked[:DIE]] == [site.path for site in flat.sites[:DIE]]
    @test [NodePath(node) for (_, node) in linked[:DIE]] == [site.path for site in flat.sites[:DIE]]
    @test last(linked[:DIE])[2] === CalvanaEngine.Tree.resolve_node(chip.tree, "/S0/HBM_0")
end

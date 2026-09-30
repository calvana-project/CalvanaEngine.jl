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

"""
    _link_chip(; stack, tree, subdivisions) -> ChipDescription

Return a chip document with one material, the `stack:` and `tree:` sections given as YAML text,
and `subdivisions` declared.
"""
function _link_chip(; stack="""
                            - layer: DIE
                              material: silicon
                              thickness: 0.7
                              datum: true
                          """, tree=_LINK_TREE, subdivisions="[grid_2x2]")
    return parse_config(
        "vocabulary:\n  subdivisions: $(subdivisions)\n" *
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

    @testset "a subdivision the chip document does not declare is refused" begin
        sites = replace(
            _LINK_PLACED,
            "footprint: [1, 1, 5, 7]" => "footprint: [1, 1, 5, 7]\n        subdivision: quarters",
        )
        @test only(_link_problems(_link_chip(), _link_plan(sites))) ==
            "on layer `DIE`, `/S0/C0/CORE_0` names the subdivision `quarters`, which the " *
              "chip document does not declare; declare it under `vocabulary: subdivisions:`"
    end

    @testset "a declared subdivision the engine cannot cut is refused, on a site or a layer" begin
        chip = _link_chip(; subdivisions="[grid_2x2, quarters]")
        sites = replace(
            _LINK_PLACED,
            "footprint: [1, 1, 5, 7]" => "footprint: [1, 1, 5, 7]\n        subdivision: quarters",
        )
        @test only(_link_problems(chip, _link_plan(sites))) ==
            "on layer `DIE`, `/S0/C0/CORE_0` names the subdivision `quarters`, which the " *
              "engine cannot cut; it can cut `grid_2x2`"
        body = "  - layer: SINK\n    extent: [0, 0, 20, 10]\n    subdivision: quarters\n"
        sink = "  - layer: SINK\n    material: silicon\n    thickness: 1\n    on: DIE\n"
        stacked = _link_chip(;
            subdivisions="[grid_2x2, quarters]",
            stack="  - layer: DIE\n    material: silicon\n    thickness: 0.7\n" *
                  "    datum: true\n" *
                  sink,
        )
        @test only(_link_problems(stacked, _link_plan(_LINK_PLACED; layers=body))) ==
            "layer `SINK` names the subdivision `quarters`, which the engine cannot cut; it " *
              "can cut `grid_2x2`"
    end

    @testset "a subdivision the tree gives is refused once, naming every leaf it reaches" begin
        tree = """
              - socket: S0
                contains:
                  - chiplet: C0
                    subdivision: quarters
                    contains:
                      - block: CORE_0
                      - block: CORE_1
                  - block: HBM_0
            """
        chip = _link_chip(; tree, subdivisions="[grid_2x2, quarters]")
        @test only(_link_problems(chip, _link_plan(_LINK_PLACED))) ==
            "the tree gives `/S0/C0/CORE_0`, `/S0/C0/CORE_1` the subdivision `quarters`, " *
              "which the engine cannot cut; it can cut `grid_2x2`"
    end

    @testset "grid_2x2, declared, passes wherever it is written" begin
        tree = replace(
            _LINK_TREE,
            "- block: CORE_1" => "- block: CORE_1\n            subdivision: grid_2x2",
        )
        sites = replace(
            _LINK_PLACED,
            "footprint: [12, 1, 19, 9]" => "footprint: [12, 1, 19, 9]\n        subdivision: grid_2x2",
        )
        @test validate_chip(_link_chip(; tree), _link_plan(sites)) === nothing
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
        chip = _link_chip(; subdivisions="[grid_2x2, quarters]")
        sites =
            "      - path: /S0/C0/CORE_9\n        footprint: [6, 1, 10, 7]\n" *
            "      - path: /S0/C0/CORE_0\n        footprint: [1, 1, 5, 7]\n" *
            "        subdivision: quarters\n" *
            "      - path: /S0/HBM_0\n        footprint: [12, 1, 19, 9]\n"
        lid = "  - layer: LID\n    extent: [0, 0, 20, 10]\n"
        found = _link_problems(chip, _link_plan(sites; layers=lid))
        @test length(found) == 4
        @test startswith(found[1], "`/S0/C0/CORE_1` is a leaf no site places")
        @test startswith(found[2], "on layer `DIE`, `/S0/C0/CORE_0` names the subdivision")
        @test startswith(found[3], "on layer `DIE`, `/S0/C0/CORE_9` names no node")
        @test startswith(found[4], "the floorplan has layer `LID`")
        @test _link_problems(chip, _link_plan(sites; layers=lid)) == found
        @test_throws "disagree in 4 places:" validate_chip(
            chip, _link_plan(sites; layers=lid)
        )
    end

    @testset "each document's own checks come first, and stop at their first problem" begin
        # Two sites naming one node: the floorplan's own rule, reported alone.
        twice = _LINK_PLACED * "      - path: /S0/HBM_0\n        extent: [0, 0, 1, 1]\n"
        @test_throws "two sites name the node `/S0/HBM_0`" validate_chip(
            _link_chip(), _link_plan(twice)
        )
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

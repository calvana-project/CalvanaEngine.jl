# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using Test
using CalvanaEngine
using CalvanaEngine: ChipFloorplan, emit_floorplan, parse_config, parse_floorplan
using CalvanaEngine.Compile: validate_chip
using CalvanaEngine.Floorplan: Site, bind!, translate!
using CalvanaEngine.Geometry: AARect, NORTH_WEST, Point, SOUTH_WEST
using CalvanaEngine.Stack: Layer
using CalvanaEngine.Vocabulary: Subdivision

@testset "a chip document and its floorplan, checked against each other" begin
    # A die under a copper heatsink with a paste on the heatsink's bottom face, and an
    # ambient above. Two chiplets of blocks and one leaf chiplet under a socket; CORE_0 is
    # subdivided by the tree.
    chip_text = """
        vocabulary:
          classes: [core, cache, phy, memory]
          subdivisions: [grid_2x2]
        materials:
          ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
        stack:
          - layer: DIE
            material: silicon
            thickness: 0.7
            datum: true
          - layer: HEATSINK
            material: copper
            thickness: 6
            on: DIE
            interface:
              - {face: bottom, material: tim_paste, thickness: 0.1}
          - layer: AMBIENT
            material: ambient
            thickness: 10
            on: HEATSINK
        tree:
          - socket: S0
            contains:
              - chiplet: CCD_0
                contains:
                  - block: CORE_0
                    class: core
                    subdivision: grid_2x2
                  - block: CORE_1
                    class: core
                  - block: L3_0
                    class: cache
              - chiplet: IOD
                contains:
                  - block: PHY_0
                    class: phy
              - chiplet: HBM_0
                class: memory
        """

    # Every layer of the stack has an entry; the heatsink's outline is cut by the layer's
    # own subdivision, and CORE_1 is subdivided by its site.
    floorplan_text = """
        floorplan:
          - layer: AMBIENT
            extent: [0, 0, 30, 20]
          - layer: DIE
            extent: [0, 0, 30, 20]
            contains:
              - path: /S0/CCD_0
                origin: [1, 1]
                extent: [0, 0, 14, 12]
                contains:
                  - path: CORE_0
                    footprint: [0, 0, 4, 6]
                  - path: CORE_1
                    footprint: [5, 0, 9, 6]
                    subdivision: grid_2x2
                  - path: L3_0
                    origin: [0, 7]
                    footprint: [0, 0, 9, 4]
              - path: /S0/IOD
                origin: [16, 1]
                contains:
                  - path: PHY_0
                    footprint: [0, 0, 6, 4]
              - path: /S0/HBM_0
                footprint: [24, 1, 29, 12]
          - layer: HEATSINK
            extent: [0, 0, 30, 20]
            subdivision: grid_2x2
        """

    header = "the chip document and the floorplan disagree"

    # The message of the ArgumentError `f` throws, or `nothing` if it throws none.
    function refusal(f)
        try
            f()
        catch err
            err isa ArgumentError || rethrow()
            return err.msg
        end
        return nothing
    end
    refusal(chip, plan) = refusal(() -> validate_chip(chip, plan))
    entries(msg) = [line[5:end] for line in split(msg, '\n') if startswith(line, "  - ")]

    function edited(pairs...)
        text = floorplan_text
        for (old, new) in pairs
            @assert occursin(old, text) "edit anchor not found: $old"
            text = replace(text, old => new)
        end
        return parse_floorplan(text)
    end
    with_overrides(lines) = parse_config(chip_text * "overrides:\n" * lines)
    # The chip document declaring no subdivision, so CORE_0 in the tree carries none.
    undeclared_text = replace(
        chip_text,
        "  subdivisions: [grid_2x2]\n" => "",
        "            subdivision: grid_2x2\n" => "",
    )
    @assert !occursin("grid_2x2", undeclared_text)
    undeclared = parse_config(undeclared_text)

    description = parse_config(chip_text)

    @testset "story: the pair written as YAML, then broken one mistake at a time" begin
        @testset "a die, heatsink and ambient with their floorplan pass, silently" begin
            floorplan = parse_floorplan(floorplan_text)
            @test (@test_logs validate_chip(description, floorplan)) === nothing
        end

        @testset "a floorplan layer the stack does not have is refused, naming it" begin
            floorplan = edited(
                "  - layer: HEATSINK\n" => "  - layer: BOND\n    extent: [0, 0, 30, 20]\n  - layer: HEATSINK\n",
            )
            msg = refusal(description, floorplan)
            @test msg isa String
            @test startswith(msg, header)
            @test length(entries(msg)) == 1
            @test occursin("BOND", msg)
        end

        @testset "a stack layer with no entry in the floorplan is refused, naming it" begin
            floorplan = edited("  - layer: AMBIENT\n    extent: [0, 0, 30, 20]\n" => "")
            msg = refusal(description, floorplan)
            @test msg isa String
            @test startswith(msg, header)
            @test length(entries(msg)) == 1
            @test occursin("AMBIENT", msg)
        end

        @testset "a misspelt path names no node, and its leaf is left unplaced" begin
            floorplan = edited("path: L3_0" => "path: L3_O")
            msg = refusal(description, floorplan)
            @test msg isa String
            @test startswith(msg, "$header in 2 places:")
            @test entries(msg) == [
                "`/S0/CCD_0/L3_0` is a leaf no site places; give it a footprint on " *
                "some layer. On layer `DIE`, `/S0/CCD_0/L3_O` names no node beside it",
                "on layer `DIE`, `/S0/CCD_0/L3_O` names no node of the tree; " *
                "`/S0/CCD_0` holds `CORE_0`, `CORE_1`, `L3_0`",
            ]
        end

        @testset "a path naming no node, with every leaf placed, is one problem" begin
            floorplan = edited(
                "      - path: /S0/HBM_0\n" =>
                    "      - path: /S0/CCD_0/CORE_7\n        footprint: [2, 15, 4, 17]\n" *
                    "      - path: /S0/HBM_0\n",
            )
            msg = refusal(description, floorplan)
            @test msg isa String
            @test entries(msg) == [
                "on layer `DIE`, `/S0/CCD_0/CORE_7` names no node of the tree; " *
                "`/S0/CCD_0` holds `CORE_0`, `CORE_1`, `L3_0`",
            ]
        end

        @testset "a footprint on a node that has children is refused" begin
            floorplan = edited(
                "        origin: [16, 1]\n" => "        origin: [16, 1]\n        footprint: [7, 0, 8, 1]\n",
            )
            # The floorplan alone cannot know IOD has children, so it reads.
            @test floorplan isa ChipFloorplan
            msg = refusal(description, floorplan)
            @test msg isa String
            @test startswith(msg, header)
            @test length(entries(msg)) == 1
            @test occursin("/S0/IOD", msg)
        end

        @testset "a leaf chiplet, with no children, may carry a footprint" begin
            # HBM_0 is a chiplet and a leaf; the passing pair already places it.
            @test validate_chip(description, parse_floorplan(floorplan_text)) === nothing
        end

        @testset "a subdivision the chip document does not declare is refused, on a site" begin
            entry = only(
                e for e in entries(refusal(undeclared, parse_floorplan(floorplan_text))) if
                occursin("CORE_1", e)
            )
            @test occursin("grid_2x2", entry)
            @test occursin("/S0/CCD_0/CORE_1", entry)
        end

        @testset "a subdivision the chip document does not declare is refused, on a layer" begin
            msg = refusal(undeclared, parse_floorplan(floorplan_text))
            @test startswith(msg, "$header in 2 places:")
            @test count(
                e -> occursin("HEATSINK", e) && occursin("grid_2x2", e), entries(msg)
            ) == 1
        end

        @testset "a subdivision the engine cannot cut by is refused when the floorplan is read" begin
            cannot_cut = "the engine cannot cut by the subdivision `:strips`"
            @test_throws cannot_cut edited(
                "footprint: [5, 0, 9, 6]\n            subdivision: grid_2x2" => "footprint: [5, 0, 9, 6]\n            subdivision: strips",
            )
            @test_throws cannot_cut edited(
                "    extent: [0, 0, 30, 20]\n    subdivision: grid_2x2" => "    extent: [0, 0, 30, 20]\n    subdivision: strips",
            )
        end

        @testset "a subdivision the engine cannot cut by is refused where it is declared" begin
            @test_throws "the engine cannot cut by the subdivision `:strips`" parse_config(
                replace(
                    chip_text,
                    "subdivisions: [grid_2x2]" => "subdivisions: [grid_2x2, strips]",
                ),
            )
        end

        @testset "every subdivision the tree names is checked, though no leaf uses it" begin
            # IOD's subdivision reaches no leaf, since PHY_0 sets its own; CORE_1's is
            # overridden by its site. Each is still a name the vocabulary must declare, and
            # the vocabulary declares only what the engine can cut by.
            @test_throws "undeclared Subdivision `:strips`" with_overrides(
                "  /S0/IOD: {subdivision: strips}\n" *
                "  /S0/IOD/PHY_0: {subdivision: grid_2x2}\n",
            )
            @test_throws "undeclared Subdivision `:strips`" with_overrides(
                "  /S0/CCD_0/CORE_1: {subdivision: strips}\n"
            )
        end

        @testset "a leaf no site places is refused" begin
            floorplan = edited(
                "          - path: L3_0\n            origin: [0, 7]\n" * "            footprint: [0, 0, 9, 4]\n" => "",
            )
            msg = refusal(description, floorplan)
            @test msg isa String
            @test length(entries(msg)) == 1
            @test occursin(
                "`/S0/CCD_0/L3_0` is a leaf no site places; " *
                "give it a footprint on some layer",
                msg,
            )
            @test !occursin("beside it", msg)
        end

        @testset "a leaf named by a site with no footprint is still unplaced" begin
            floorplan = edited(
                "            origin: [0, 7]\n            footprint: [0, 0, 9, 4]" => "            origin: [0, 7]\n            extent: [0, 0, 9, 4]",
            )
            msg = refusal(description, floorplan)
            @test msg isa String
            @test length(entries(msg)) == 1
            @test occursin("/S0/CCD_0/L3_0", msg)
        end

        @testset "a leaf placed on any one layer counts as placed" begin
            floorplan = edited(
                "      - path: /S0/HBM_0\n        footprint: [24, 1, 29, 12]\n" => "",
                "  - layer: AMBIENT\n    extent: [0, 0, 30, 20]\n" =>
                    "  - layer: AMBIENT\n    extent: [0, 0, 30, 20]\n    contains:\n" *
                    "      - path: /S0/HBM_0\n        footprint: [24, 1, 29, 12]\n",
            )
            @test validate_chip(description, floorplan) === nothing
        end

        @testset "several mistakes at once make one error, sorted by layer then path" begin
            floorplan = edited(
                "  - layer: AMBIENT\n    extent: [0, 0, 30, 20]\n" => "  - layer: BOND\n    extent: [0, 0, 30, 20]\n",
                "path: L3_0" => "path: L3_O",
            )
            msg = refusal(undeclared, floorplan)
            @test msg isa String
            @test startswith(msg, "$header in 6 places:")
            listed = entries(msg)
            @test length(listed) == 6
            # The unplaced leaf, which belongs to no layer, first; then by layer name,
            # AMBIENT, BOND, DIE, HEATSINK; within DIE, by path.
            position(pred) = findfirst(pred, listed)
            order = [
                position(e -> occursin("`/S0/CCD_0/L3_0` is a leaf no site places", e)),
                position(e -> occursin("AMBIENT", e)),
                position(e -> occursin("BOND", e)),
                position(e -> occursin("CORE_1", e) && occursin("grid_2x2", e)),
                position(e -> occursin("L3_O", e) && occursin("names no node of the", e)),
                position(e -> occursin("HEATSINK", e) && occursin("grid_2x2", e)),
            ]
            @test order == 1:6
            @test listed[1] ==
                "`/S0/CCD_0/L3_0` is a leaf no site places; give it a footprint on " *
                  "some layer. On layer `DIE`, `/S0/CCD_0/L3_O` names no node beside it"
            @test refusal(undeclared, floorplan) == msg
        end

        @testset "the floorplan's own check runs first, and throws alone" begin
            floorplan = edited("  - layer: AMBIENT\n    extent: [0, 0, 30, 20]\n" => "")
            push!(
                floorplan.layers[:DIE],
                Site(; path="/S0/CCD_0/CORE_0", footprint=AARect(20, 15, 22, 17)),
            )
            msg = refusal(description, floorplan)
            @test msg isa String
            two_sites = "on layer `DIE`, two sites name the node `/S0/CCD_0/CORE_0`"
            @test occursin(two_sites, msg)
            @test !occursin(header, msg)
        end

        @testset "the stack's own check runs first, and throws alone" begin
            chip = parse_config(chip_text)
            push!(chip.stack, Layer(:CAP; material=:copper, thickness=1.0, on=:LID))
            msg = refusal(chip, parse_floorplan(floorplan_text))
            @test msg isa String
            @test occursin("CAP", msg)
            @test occursin("LID", msg)
            @test !occursin(header, msg)
        end

        @testset "the tree's warnings are given, and the pair still passes" begin
            # CCD_0 is put on VC_SOC by attribute; membership would put its cores on
            # VC_CORE. The attribute wins, and each core is warned about.
            conflicting = replace(
                chip_text,
                "  classes: [core, cache, phy, memory]\n" =>
                    "  classes: [core, cache, phy, memory]\n" *
                    "  voltage_domains: [VC_CORE, VC_SOC]\n",
                "      - chiplet: CCD_0\n" => "      - chiplet: CCD_0\n        voltage_domain: VC_SOC\n",
            )
            conflicting *= """
                voltage_domains:
                  VC_CORE:
                    matching:
                      - path: "**"
                        kind: block
                        class: core
                """
            chip = @test_logs (:warn,) (:warn,) parse_config(conflicting)
            floorplan = parse_floorplan(floorplan_text)
            result = @test_logs(
                (:warn, r"CORE_0"),
                (:warn, r"CORE_1"),
                match_mode = :any,
                validate_chip(chip, floorplan),
            )
            @test result === nothing
        end
    end

    @testset "story: the same floorplan built in Julia, checked against the same chip" begin
        function build(; phy_subdivision=nothing, iod_footprint=nothing)
            floorplan = ChipFloorplan()
            floorplan.layers[:AMBIENT] = Site(; extent=AARect(0, 0, 30, 20))
            floorplan.layers[:HEATSINK] = Site(;
                extent=AARect(0, 0, 30, 20), subdivision=Subdivision(:grid_2x2)
            )
            die = floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 30, 20))

            ccd = Site(; path="/S0/CCD_0", origin=(1, 1), extent=AARect(0, 0, 14, 12))
            push!(die, ccd)
            core_0 = Site(; path="CORE_0", footprint=AARect(0, 0, 4, 6))
            push!(ccd, core_0)
            push!(
                ccd,
                Site(;
                    path="CORE_1",
                    footprint=AARect(5, 0, 9, 6),
                    subdivision=Subdivision(:grid_2x2),
                ),
            )
            # The cache sits one unit north of CORE_0, placed by handle.
            l3 = Site(; path="L3_0", footprint=AARect(; width=9, height=4))
            push!(ccd, l3; handle=SOUTH_WEST, of=core_0, at=NORTH_WEST, offset=1)

            iod = Site(; path="/S0/IOD", footprint=iod_footprint)
            push!(die, iod)
            phy = Site(; footprint=AARect(0, 0, 6, 4), subdivision=phy_subdivision)
            bind!(phy, "PHY_0")
            push!(iod, phy)
            translate!(iod, (16, 1))

            push!(die, Site(; path="/S0/HBM_0", footprint=AARect(24, 1, 29, 12)))
            return floorplan, l3
        end

        @testset "the Julia build writes the same document as the YAML" begin
            floorplan, l3 = build()
            @test l3.origin == Point(0, 7)
            @test emit_floorplan(floorplan) ==
                emit_floorplan(parse_floorplan(floorplan_text))
        end

        @testset "the Julia build passes against the chip document" begin
            floorplan, _ = build()
            @test (@test_logs validate_chip(description, floorplan)) === nothing
        end

        @testset "a site rebound to a misspelt path is refused; bound back, it passes" begin
            floorplan, l3 = build()
            bind!(l3, "L3_O")
            @test entries(refusal(description, floorplan)) == [
                "`/S0/CCD_0/L3_0` is a leaf no site places; give it a footprint on " *
                "some layer. On layer `DIE`, `/S0/CCD_0/L3_O` names no node beside it",
                "on layer `DIE`, `/S0/CCD_0/L3_O` names no node of the tree; " *
                "`/S0/CCD_0` holds `CORE_0`, `CORE_1`, `L3_0`",
            ]
            bind!(l3, "L3_0")
            @test validate_chip(description, floorplan) === nothing
        end

        @testset "a layer removed, or one the stack lacks, is refused" begin
            floorplan, _ = build()
            delete!(floorplan.layers, :AMBIENT)
            msg = refusal(description, floorplan)
            @test msg isa String
            @test length(entries(msg)) == 1
            @test occursin("AMBIENT", msg)

            floorplan, _ = build()
            floorplan.layers[:BOND] = Site(; extent=AARect(0, 0, 30, 20))
            msg = refusal(description, floorplan)
            @test msg isa String
            @test length(entries(msg)) == 1
            @test occursin("BOND", msg)
        end

        @testset "a subdivision built in Julia that the engine cannot cut by is refused" begin
            floorplan, _ = build(; phy_subdivision=Subdivision(:strips))
            @test_throws "the engine cannot cut by the subdivision `:strips`" validate_chip(
                description, floorplan
            )
        end

        @testset "a footprint built in Julia on a node with children is refused" begin
            floorplan, _ = build(; iod_footprint=AARect(7, 0, 8, 1))
            msg = refusal(description, floorplan)
            @test msg isa String
            @test length(entries(msg)) == 1
            @test occursin("/S0/IOD", msg)
        end
    end
end

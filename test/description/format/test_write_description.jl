# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Format: load_config
using CalvanaEngine.Stack: ChipStack, Layer, Material
using CalvanaEngine.Tree: KindTable, Selection, descendants, domain_members
using Test

const _WRITTEN = """
vocabulary:
  voltage_domains: [VC2, VC3]
  clock_domains: [CD1]
  classes: [core, cache, phy]
  power_models: [cmos]
tree:
  - socket: SOCKET_1
    power_model: cmos
    contains:
      - chiplet: COMPUTE
        voltage_domain: VC2
        contains:
          - block: TOP_ROW
            clock_domain: CD1
            class: core
          - block: BOT_ROW
            class: core
      - chiplet: IO
        contains:
          - block: PHY_WEST
            class: phy
voltage_domains:
  VC2:
    nominal: 0.75
  VC3:
    nominal: 0.9
    matching:
      - path: "SOCKET_1/IO/**"
        kind: block
clock_domains:
  CD1:
    nominal: 2.5e9
    matching:
      - path: "SOCKET_1/COMPUTE/**"
        kind: block
        class: core
power_models:
  cmos:
    file: models/cmos.yaml
"""

"""Return the top-level keys of a written document, in the order written."""
_sections(text) = [m.captures[1] for m in eachmatch(r"^([a-z_]+):"m, text)]

@testset "writing a chip description" begin
    description = parse_config(_WRITTEN)

    @testset "read → write → read gives an equal tree" begin
        @test parse_config(emit_config(description)) == description
    end

    @testset "a domain's properties are written before its rule, or alone" begin
        written = emit_config(description)
        @test occursin("  VC2:\n    nominal: 0.75\n  VC3:\n    nominal: 0.9\n", written)
        @test occursin(
            "power_models:\n  cmos:\n    file: models/cmos.yaml\nactivities:", written
        )
    end

    @testset "writing is deterministic" begin
        @test emit_config(description) == emit_config(description)
        @test emit_config(parse_config(emit_config(description))) ==
            emit_config(description)
    end

    @testset "only own attributes are written, not inherited ones" begin
        # `power_model: cmos` is set once on the socket and must not be repeated below it.
        @test count("power_model: cmos", emit_config(description)) == 1
    end

    @testset "every section is written, in the grammar's order" begin
        grammar = [String(word) for word in CalvanaEngine.Grammar.DOCUMENT]
        @test _sections(emit_config(description)) == grammar
        empty = ChipDescription(ChipTree(ChipVocabulary()))
        @test _sections(emit_config(empty)) == grammar
        @test parse_config(emit_config(empty)) == empty
    end

    @testset "every vocabulary key is written, in the grammar's order" begin
        written = emit_config(description)
        body = split(split(written, "\nmaterials:")[1], "\n")[2:end]
        keys_ = [strip(split(line, ":")[1]) for line in body]
        @test keys_ == [String(word) for word in CalvanaEngine.Grammar.VOCABULARY]
    end

    @testset "an override comes back written on the node it named" begin
        overridden = parse_config("""
        vocabulary:
          power_models: [sram]
        tree:
          - socket: S0
            contains:
              - block: CORE_0
        overrides:
          /S0/CORE_0: {power_model: sram}
        """)
        written = emit_config(overridden)
        @test occursin("overrides:\n  {}\n", written)
        @test occursin("- block: CORE_0\n        power_model: sram", written)
        @test parse_config(written) == overridden
    end

    @testset "a written file reads back" begin
        file = joinpath(mktempdir(), "chip.yaml")
        write(file, emit_config(description))
        @test load_config(file) == description
    end

    @testset "a tree built in code survives a round trip" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, PowerModelType, :cmos)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :SOCKET_1, :socket)
        add_node!(
            built,
            socket,
            :CORE_0,
            :block;
            attributes=Dict(:power_model => PowerModelType(:cmos)),
        )
        @test parse_config(emit_config(ChipDescription(built))) == ChipDescription(built)
    end

    @testset "a declared kind list is written and read back" begin
        kinds = parse_config("""
        vocabulary:
          kinds: [die, tier, cell]
        tree:
          - die: D0
        """)
        @test occursin("kinds: [die, tier, cell]", emit_config(kinds))
        @test parse_config(emit_config(kinds)) == kinds
    end

    @testset "a name glob survives a round trip" begin
        # `[` is outside the plain-scalar set, so the pattern is written quoted, and must
        # still read back as the same selection.
        globbed = parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: S0
            contains:
              - block: CORE_0
              - block: CORE_1
              - block: L2
        voltage_domains:
          VC2:
            matching:
              - path: "S0/CORE_[0-9]"
        """)
        @test _names(domain_members(globbed.tree, VoltageDomain, :VC2)) ==
            ["CORE_0", "CORE_1"]
        @test parse_config(emit_config(globbed)) == globbed
    end

    @testset "a selection joined with `|` is written as its parts" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :S0, :socket)
        add_node!(built, socket, :A, :block)
        add_node!(built, socket, :B, :chiplet)
        define_domain!(
            built, VoltageDomain, :VC2, Selection("S0/*"; kind=:block) | Selection("S0/B")
        )
        @test count("- path:", emit_config(ChipDescription(built))) == 2
        @test parse_config(emit_config(ChipDescription(built))) == ChipDescription(built)
    end

    @testset "names that YAML would misread stay strings" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :NO)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :SOCKET_1, :socket)
        add_node!(built, socket, :CORE_0, :block)
        define_domain!(built, VoltageDomain, :NO, Selection("SOCKET_1/**"; kind=:block))
        written = emit_config(ChipDescription(built))
        @test occursin("\"NO\"", written)
        @test parse_config(written) == ChipDescription(built)
    end

    @testset "the conflict setting survives a round trip" begin
        quiet = parse_config("""
                             vocabulary:
                               warn_conflicts: false
                             tree:
                               - socket: S0
                             """)
        @test occursin("warn_conflicts: false", emit_config(quiet))
        @test parse_config(emit_config(quiet)) == quiet
    end
end

# Tests below are named for the defect they pin.

@testset "two equal descriptions are written as the same text, however each was built" begin
    function built(forward::Bool)
        ordered(items) = forward ? items : reverse(items)
        vocabulary = ChipVocabulary()
        for (T, name) in ordered([
            (Class, :core), (Class, :io), (VoltageDomain, :VA), (VoltageDomain, :VB)
        ])
            declare!(vocabulary, T, name)
        end
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        add_node!(tree, socket, :C0, :block; attributes=Dict(:class => Class(:core)))
        add_node!(tree, socket, :C1, :block; attributes=Dict(:class => Class(:io)))
        for (name, class) in ordered([(:VA, :core), (:VB, :io)])
            define_domain!(
                tree, VoltageDomain, name, Selection("**"; attributes=Dict(:class => class))
            )
        end
        stack = ChipStack()
        for (name, conductivity) in ordered([(:si, 150), (:cu, 400)])
            stack.materials[name] = Material(; conductivity, density=1, specific_heat=1)
        end
        for layer in ordered([
            Layer(:DIE; material=:si, thickness=0.7, datum=true),
            Layer(:LID; material=:cu, thickness=1, on=:DIE),
        ])
            push!(stack, layer)
        end
        return ChipDescription(vocabulary, tree, stack)
    end
    @test built(true) == built(false)
    @test emit_config(built(true)) == emit_config(built(false))
end

@testset "a kind named like a YAML keyword was written unquoted" begin
    tree = ChipTree(ChipVocabulary(); kinds=KindTable([:socket, :no]))
    socket = add_node!(tree, "", :S0, :socket)
    add_node!(tree, socket, :N0, :no)
    @test parse_config(emit_config(ChipDescription(tree))).tree == tree
end

@testset "the writer's order was a list of calls the grammar did not drive" begin
    # A section in the grammar with no writer fails here rather than being left out.
    @test keys(CalvanaEngine.Format._SECTION_WRITERS) ==
        keys(CalvanaEngine.Grammar.DOCUMENT)
end

@testset "the root's children keep their order through a round trip" begin
    tree = ChipTree(ChipVocabulary())
    add_node!(tree, "", :S1, :socket)
    add_node!(tree, "", :S0, :socket)
    again = parse_config(emit_config(ChipDescription(tree))).tree
    @test [node.name for node in descendants(again)] == [:S1, :S0]
end

@testset "a tree whose domain selects nothing was written, and failed when read back" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, VoltageDomain, :VC)
    tree = ChipTree(vocabulary)
    add_node!(tree, "", :S0, :socket)
    define_domain!(tree, VoltageDomain, :VC, "S9/**")
    @test_throws "selects no node with `S9/**`" emit_config(ChipDescription(tree))
end

# --- materials and the stack ------------------------------------------------------------

const _STACK_WRITTEN = """
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  copper: {conductivity: 400, density: 8960, specific_heat: 385}
  paste: {conductivity: 5, density: 2600, specific_heat: 800}
  ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
stack:
  - layer: IOD
    material: silicon
    thickness: 0.7
    datum: true
    interface:
      - {face: top, with: [LID], material: paste, thickness: 0.2}
  - layer: BOARD
    material: silicon
    thickness: 1.6
    below: CCD_0
  - layer: CCD_0
    material: silicon
    thickness: 0.7
    datum: true
  - layer: LID
    material: copper
    thickness: 1
    on: CCD_0
    interface: {face: bottom, with: [CCD_0], material: paste, thickness: 0.1}
  - layer: AIR
    material: ambient
    thickness: 10
    on: LID
"""

@testset "writing materials and the stack" begin
    description = parse_config(_STACK_WRITTEN)
    written = emit_config(description)

    @testset "read → write → read gives an equal stack" begin
        @test parse_config(written) == description
        @test emit_config(parse_config(written)) == written
    end

    @testset "materials are written by name, one line each, infinities as `.inf`" begin
        @test occursin(
            """
            materials:
              ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
              copper: {conductivity: 400, density: 8960, specific_heat: 385}
              paste: {conductivity: 5, density: 2600, specific_heat: 800}
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
            """,
            written,
        )
    end

    @testset "layers are written from the highest down, by name at one elevation" begin
        order = [m.captures[1] for m in eachmatch(r"^  - layer: (\w+)$"m, written)]
        @test order == ["AIR", "LID", "CCD_0", "IOD", "BOARD"]
    end

    @testset "each entry says where it sits, and its interfaces one line each" begin
        @test occursin(
            """
              - layer: LID
                material: copper
                thickness: 1
                on: CCD_0
                interface:
                  - {face: bottom, with: [CCD_0], material: paste, thickness: 0.1}
            """,
            written,
        )
        @test occursin(
            "  - layer: IOD\n    material: silicon\n    thickness: 0.7\n    datum: true\n",
            written,
        )
        @test occursin("    below: CCD_0\n", written)
    end

    @testset "a description with no stack writes empty sections" begin
        empty = emit_config(ChipDescription(ChipTree(ChipVocabulary())))
        @test occursin("materials:\n  {}\nstack:\n  []\n", empty)
    end

    @testset "a stack the checks refuse is not written" begin
        stack = parse_config(_STACK_WRITTEN).stack
        stack.layers[:LOOSE] = CalvanaEngine.Stack.Layer(
            :LOOSE; material=:copper, thickness=1, on=:NOPE
        )
        broken = ChipDescription(ChipTree(ChipVocabulary()), stack)
        @test_throws "rests on `NOPE`" emit_config(broken)
    end
end

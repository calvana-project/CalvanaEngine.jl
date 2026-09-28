# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Format: load_config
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
  VC3:
    matching:
      - path: "SOCKET_1/IO/**"
        kind: block
clock_domains:
  CD1:
    matching:
      - path: "SOCKET_1/COMPUTE/**"
        kind: block
        class: core
"""

"""Return the top-level keys of a written document, in the order written."""
_sections(text) = [m.captures[1] for m in eachmatch(r"^([a-z_]+):"m, text)]

@testset "writing a chip description" begin
    tree = parse_config(_WRITTEN)

    @testset "read → write → read gives an equal tree" begin
        @test parse_config(emit_config(tree)) == tree
    end

    @testset "writing is deterministic" begin
        @test emit_config(tree) == emit_config(tree)
        @test emit_config(parse_config(emit_config(tree))) == emit_config(tree)
    end

    @testset "only own attributes are written, not inherited ones" begin
        # `power_model: cmos` is set once on the socket and must not be repeated below it.
        @test count("power_model: cmos", emit_config(tree)) == 1
    end

    @testset "every section is written, in the grammar's order" begin
        grammar = [String(word) for word in CalvanaEngine.Grammar.DOCUMENT]
        @test _sections(emit_config(tree)) == grammar
        empty = ChipTree(ChipVocabulary())
        @test _sections(emit_config(empty)) == grammar
        @test parse_config(emit_config(empty)) == empty
    end

    @testset "every vocabulary key is written, in the grammar's order" begin
        written = emit_config(tree)
        body = split(split(written, "\ntree:")[1], "\n")[2:end]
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
        write(file, emit_config(tree))
        @test load_config(file) == tree
    end

    @testset "a tree built in code survives a round trip" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, Subdivision, :grid_2x2)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :SOCKET_1, :socket)
        add_node!(
            built,
            socket,
            :CORE_0,
            :block;
            attributes=Dict(:subdivision => Subdivision(:grid_2x2)),
        )
        @test parse_config(emit_config(built)) == built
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
        @test _names(domain_members(globbed, VoltageDomain, :VC2)) == ["CORE_0", "CORE_1"]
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
        @test count("- path:", emit_config(built)) == 2
        @test parse_config(emit_config(built)) == built
    end

    @testset "names that YAML would misread stay strings" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :NO)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :SOCKET_1, :socket)
        add_node!(built, socket, :CORE_0, :block)
        define_domain!(built, VoltageDomain, :NO, Selection("SOCKET_1/**"; kind=:block))
        written = emit_config(built)
        @test occursin("\"NO\"", written)
        @test parse_config(written) == built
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

@testset "a kind named like a YAML keyword was written unquoted" begin
    tree = ChipTree(ChipVocabulary(); kinds=KindTable([:socket, :no]))
    socket = add_node!(tree, "", :S0, :socket)
    add_node!(tree, socket, :N0, :no)
    @test parse_config(emit_config(tree)) == tree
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
    @test [node.name for node in descendants(parse_config(emit_config(tree)))] == [:S1, :S0]
end

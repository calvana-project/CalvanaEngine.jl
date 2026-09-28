# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Format: load_config
using CalvanaEngine.Tree:
    KindTable, Selection, descendants, domain_members, own_attributes, set_attribute!
using CalvanaEngine.Vocabulary: declared_symbols
using Test

const SAMPLE = """
vocabulary:
  strict: true
  voltage_domains: [VC2, VC3]
  clock_domains: [CD1, CD2]
  classes: [core, cache, phy]
  power_models: [cmos]
tree:
  - socket: SOCKET_1
    power_model: cmos
    contains:
      - chiplet: COMPUTE
        contains:
          - component: West_Compute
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
            clock_domain: CD2
            class: phy
voltage_domains:
  VC3:
    matching:
      - path: "SOCKET_1/IO/**"
        kind: block
clock_domains:
  CD1:
    allow_empty: false
    matching:
      - path: "SOCKET_1/COMPUTE/**"
        kind: block
        class: core
"""

@testset "reading a chip description" begin
    tree = parse_config(SAMPLE)

    @testset "builds the tree the file describes" begin
        @test _names(descendants(tree)) == [
            "SOCKET_1", "COMPUTE", "West_Compute", "TOP_ROW", "BOT_ROW", "IO", "PHY_WEST"
        ]
        @test resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW").kind ==
            NodeKind(:block)
    end

    @testset "declares the vocabulary" begin
        @test declared_symbols(tree.vocabulary, VoltageDomain) == [:VC2, :VC3]
        @test declared_symbols(tree.vocabulary, ClockDomain) == [:CD1, :CD2]
        @test declared_symbols(tree.vocabulary, Class) == [:cache, :core, :phy]
        @test tree.vocabulary.strict
        @test tree.vocabulary.warn_conflicts
    end

    @testset "an omitted `kinds:` gets the engine's default" begin
        @test tree.kinds == KindTable()
        @test tree.kinds.kinds == [:socket, :chiplet, :cluster, :component, :block]
    end

    @testset "wraps bare names in the type each attribute takes" begin
        top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test resolved_attribute(top, :class) === Class(:core)
        @test resolved_attribute(top, :clock_domain) === ClockDomain(:CD1)
        @test resolved_attribute(top, :power_model) === PowerModel(:cmos)
    end

    @testset "inheritance survives the file" begin
        top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test resolved_attribute(top, :power_model) === PowerModel(:cmos)
        @test !haskey(own_attributes(top), :power_model)
    end

    @testset "domains read, both by selection and by attribute" begin
        @test _names(domain_members(tree, VoltageDomain, :VC3)) == ["PHY_WEST"]
        @test voltage_domain(tree, "SOCKET_1/IO/PHY_WEST") == VoltageDomain(:VC3)
        # `voltage_domain: VC2` on the component wins for its whole subtree.
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") ==
            VoltageDomain(:VC2)
        # BOT_ROW says nothing, so membership fills it in; PHY_WEST says CD2 itself.
        @test clock_domain(tree, "SOCKET_1/COMPUTE/West_Compute/BOT_ROW") ==
            ClockDomain(:CD1)
        @test clock_domain(tree, "SOCKET_1/IO/PHY_WEST") == ClockDomain(:CD2)
    end

    @testset "an unrecognised key in a selection entry is an attribute filter" begin
        # `class: core` must compare as Class(:core), not as the string "core".
        @test _names(domain_members(tree, ClockDomain, :CD1)) == ["TOP_ROW", "BOT_ROW"]
    end

    @testset "a domain may be written as its one selection" begin
        shorthand = parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: S0
        voltage_domains:
          VC2: "S0"
        """)
        @test _names(domain_members(shorthand, VoltageDomain, :VC2)) == ["S0"]
    end

    @testset "the empty document is a tree with no nodes" begin
        @test isempty(descendants(parse_config("")))
    end
end

@testset "a project declares its own kinds" begin
    tree = parse_config("""
    vocabulary:
      kinds: [die, tier, cell]
    tree:
      - die: D0
        contains:
          - tier: T0
            contains:
              - cell: C0
    """)

    @testset "position in the list is the level" begin
        @test tree.kinds.kinds == [:die, :tier, :cell]
        @test _names(descendants(tree)) == ["D0", "T0", "C0"]
        @test resolve_node(tree, "D0/T0/C0").kind == NodeKind(:cell)
    end

    @testset "a kind the project did not declare is refused by name" begin
        @test_throws "the declared kinds are `die`, `tier`, `cell`" parse_config("""
        vocabulary:
          kinds: [die, tier, cell]
        tree:
          - socket: S0
        """)
    end

    @testset "a clashing kind list is refused where it is declared, naming both sides" begin
        @test_throws "`class` is also an attribute" parse_config("""
        vocabulary:
          kinds: [socket, class]
        tree: []
        """)
        @test_throws "`vocabulary.kinds`" parse_config("""
        vocabulary:
          kinds: [socket, contains]
        tree: []
        """)
    end
end

@testset "the `overrides` section" begin
    @testset "reaches a node without navigating to it" begin
        tree = parse_config("""
        vocabulary:
          clock_domains: [CLK_MAIN, CLK_TEST]
        tree:
          - socket: SOCKET_0
            clock_domain: CLK_MAIN
            contains:
              - chiplet: CCD_1
                contains:
                  - cluster: CLUSTER_0
                    contains:
                      - block: CORE_0
                      - block: CORE_1
        overrides:
          /SOCKET_0/CCD_1/CLUSTER_0/CORE_0: {clock_domain: CLK_TEST}
        """)
        @test clock_domain(tree, "SOCKET_0/CCD_1/CLUSTER_0/CORE_0") ==
            ClockDomain(:CLK_TEST)
        # The sibling still inherits from the socket.
        @test clock_domain(tree, "SOCKET_0/CCD_1/CLUSTER_0/CORE_1") ==
            ClockDomain(:CLK_MAIN)
    end

    @testset "it writes a direct attribute, not a fourth precedence layer" begin
        tree = parse_config(
            """
vocabulary:
  voltage_domains: [VC_A, VC_B]
tree:
  - socket: S0
    contains:
      - block: CORE_0
voltage_domains:
  VC_A:
    matching:
      - path: "S0/**"
        kind: block
overrides:
  /S0/CORE_0: {voltage_domain: VC_B}
""";
            warn_conflicts=false,
        )
        # The override is an ordinary tree-layer attribute, so it beats membership.
        @test voltage_domain(tree, "S0/CORE_0") == VoltageDomain(:VC_B)
        # And it is a *direct* attribute of that node, which is what does the ranking.
        @test own_attributes(resolve_node(tree, "S0/CORE_0")) ==
            Dict{Symbol,Any}(:voltage_domain => VoltageDomain(:VC_B))
    end

    @testset "a relative path works too" begin
        tree = parse_config("""
        vocabulary:
          power_models: [sram]
        tree:
          - socket: S0
            contains:
              - block: CORE_0
        overrides:
          S0/CORE_0: {power_model: sram}
        """)
        @test resolved_attribute(resolve_node(tree, "S0/CORE_0"), :power_model) ===
            PowerModel(:sram)
    end

    @testset "a path naming nothing fails clearly" begin
        source = """
        vocabulary:
          power_models: [sram]
        tree:
          - socket: S0
        overrides:
          /S0/NOPE: {power_model: sram}
        """
        @test_throws "`overrides./S0/NOPE`" parse_config(source)
        @test_throws "no node `NOPE` under `/S0`" parse_config(source)
    end

    @testset "an unknown attribute names the override that wrote it" begin
        @test_throws "at `overrides./S0`" parse_config("""
        tree:
          - socket: S0
        overrides:
          /S0: {powr_model: sram}
        """)
    end
end

@testset "the reader builds what the constructive API builds" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, Class, :core)
    declare!(vocabulary, VoltageDomain, :VC2)
    built = ChipTree(vocabulary)
    socket = add_node!(built, "", :SOCKET_1, :socket)
    add_node!(built, socket, :CORE_0, :block; attributes=Dict(:class => Class(:core)))
    define_domain!(built, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))

    parsed = parse_config("""
    vocabulary:
      strict: true
      voltage_domains: [VC2]
      classes: [core]
    tree:
      - socket: SOCKET_1
        contains:
          - block: CORE_0
            class: core
    voltage_domains:
      VC2:
        matching:
          - path: "SOCKET_1/**"
            kind: block
    """)
    @test parsed == built
end

@testset "a file is read as its text is" begin
    directory = mktempdir()
    file = joinpath(directory, "chip.yaml")
    write(file, SAMPLE)
    @test load_config(file) == parse_config(SAMPLE)
end

@testset "errors name what is wrong" begin
    @testset "an unknown section is an error, not a silently ignored line" begin
        @test_throws "the document has 1 unknown section: `treee`" parse_config("""
        treee:
          - socket: S0
        """)
        @test_throws "`vocabulary`, `tree`, `overrides`" parse_config("""
        children:
          - socket: S0
        """)
    end

    @testset "an unknown `vocabulary` key is an error" begin
        @test_throws "`vocabulary` has 1 unknown key: `attributes`" parse_config("""
        vocabulary:
          attributes:
            class: Class
        tree: []
        """)
    end

    @testset "an unknown key in a domain body is an error" begin
        @test_throws "`select`" parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: S0
        voltage_domains:
          VC2:
            allow_empty: true
            select:
              - path: "S0/**"
        """)
    end

    @testset "an undeclared symbol under a strict vocabulary" begin
        @test_throws "undeclared Class `:core`" parse_config("""
        vocabulary:
          strict: true
        tree:
          - socket: SOCKET_1
            class: core
        """)
    end

    @testset "an unknown attribute key, naming the node" begin
        source = """
        vocabulary:
          classes: [core]
        tree:
          - socket: SOCKET_1
            clas: core
        """
        @test_throws "unknown attribute `clas`" parse_config(source)
        @test_throws "at `/SOCKET_1`" parse_config(source)
        @test_throws "not declarable" parse_config(source)
    end

    @testset "an entry with no kind key, or with two" begin
        @test_throws "exactly one `<kind>: <name>` key" parse_config("""
        tree:
          - name: SOCKET_1
        """)
        @test_throws "found 2" parse_config("""
        tree:
          - socket: SOCKET_1
            chiplet: COMPUTE
        """)
    end

    @testset "out-of-order nesting, naming the path" begin
        @test_throws "under `/SOCKET_1/TOP_ROW`" parse_config("""
        tree:
          - socket: SOCKET_1
            contains:
              - block: TOP_ROW
                contains:
                  - component: West_Compute
        """)
    end

    @testset "an attribute value that is not a plain name" begin
        @test_throws "attribute `subdivision` must be a plain name" parse_config("""
        tree:
          - socket: SOCKET_1
            subdivision: {strategy: grid, nx: 2}
        """)
    end

    @testset "an undeclared attribute value is caught under strict" begin
        @test_throws "undeclared PowerModel `:cmsos`" parse_config("""
        vocabulary:
          power_models: [cmos]
        tree:
          - socket: SOCKET_1
            power_model: cmsos
        """)
        @test_throws "undeclared Subdivision `:grid_2x3`" parse_config("""
        vocabulary:
          subdivisions: [grid_2x2]
        tree:
          - socket: SOCKET_1
            subdivision: grid_2x3
        """)
    end

    @testset "a domain whose selection matches nothing" begin
        @test_throws "selects no node with `NOPE/**`" parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: SOCKET_1
        voltage_domains:
          VC2:
            matching:
              - path: "NOPE/**"
        """)
    end

    @testset "a domain selection entry missing its path" begin
        @test_throws "missing its `path` key" parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: SOCKET_1
        voltage_domains:
          VC2:
            matching:
              - kind: block
        """)
    end

    @testset "a selection naming an undeclared kind" begin
        @test_throws "unknown node kind `:blok`" parse_config("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: SOCKET_1
        voltage_domains:
          VC2:
            matching:
              - path: "**"
                kind: blok
        """)
    end

    @testset "a selection filtering on an undeclared symbol" begin
        @test_throws "undeclared Class `:cor`" parse_config("""
        vocabulary:
          voltage_domains: [VC2]
          classes: [core]
        tree:
          - socket: SOCKET_1
            contains:
              - block: CORE_0
                class: core
        voltage_domains:
          VC2:
            matching:
              - path: "**"
                class: cor
        """)
    end
end

@testset "conflict warnings are a document setting and a load option" begin
    source = """
    vocabulary:
      voltage_domains: [VC_A, VC_B]
    tree:
      - socket: S0
        contains:
          - block: CORE_0
            voltage_domain: VC_A
    voltage_domains:
      VC_B:
        matching:
          - path: "S0/**"
            kind: block
    """
    quiet = replace(source, "vocabulary:\n" => "vocabulary:\n  warn_conflicts: false\n")

    @testset "on by default, and warns while loading" begin
        @test_logs (:warn, r"attribute says `:VC_A`") match_mode = :any parse_config(source)
    end

    @testset "the document can turn it off" begin
        tree = @test_logs parse_config(quiet)
        @test !tree.vocabulary.warn_conflicts
        @test voltage_domain(tree, "S0/CORE_0") == VoltageDomain(:VC_A)
    end

    @testset "the caller overrides the document either way" begin
        @test_logs parse_config(source; warn_conflicts=false)
        @test_logs (:warn, r"attribute says") match_mode = :any parse_config(
            quiet; warn_conflicts=true
        )
    end
end

@testset "non-strict reading registers and warns" begin
    text = """
    vocabulary:
      strict: false
    tree:
      - socket: SOCKET_1
        class: core
        power_model: cmos
    """
    tree = @test_logs (:warn, r"registering undeclared Class `:core`") match_mode = :any parse_config(
        text
    )
    @test declared_symbols(tree.vocabulary, Class) == [:core]
    @test resolved_attribute(resolve_node(tree, "SOCKET_1"), :power_model) ==
        PowerModel(:cmos)
end

# Tests below are named for the defect they pin, so a failure reads as "that bug is back"
# rather than "some behaviour changed".

@testset "a key written twice in a mapping was read as the last one" begin
    @test_throws "`overrides` writes the key `/S0` twice" parse_config("""
    tree:
      - socket: S0
    overrides:
      /S0: {class: a}
      /S0: {class: b}
    """)
    @test_throws "`voltage_domains` writes the key `VC2` twice" parse_config("""
    voltage_domains:
      VC2: "S0"
      VC2: "S1"
    """)
    @test_throws "`clock_domains` writes the key `CD1` twice" parse_config("""
    clock_domains:
      CD1: "S0"
      CD1: "S1"
    """)
    @test_throws "`tree[1]` writes the key `class` twice" parse_config("""
    tree:
      - socket: S0
        class: a
        class: b
    """)
end

@testset "a key overriding a `<<:` merge is refused as a repeat" begin
    # Merging is YAML's own reuse, which these documents do not support; the check that
    # refuses a repeated key cannot tell a merge's override from a repeat, so it says both.
    @test_throws "merged in with `<<:`" parse_config("""
    tree:
      - socket: S0
        <<: {class: a}
        class: b
    """)
end

@testset "the `package:` section is gone, and is refused as unknown" begin
    @test_throws "unknown section: `package`" parse_config("""
    package:
      - lid: LID
    """)
end

@testset "`vocabulary:` keys were checked against the grammar but read by literal" begin
    # Every key the grammar names is read under the spelling the grammar gives it.
    words = CalvanaEngine.Grammar.VOCABULARY
    tree = parse_config("""
    $(CalvanaEngine.Grammar.DOCUMENT.vocabulary):
      $(words.strict): false
      $(words.warn_conflicts): false
      $(words.kinds): [socket, block]
      $(words.voltage_domains): [VC]
      $(words.clock_domains): [CD]
      $(words.classes): [core]
      $(words.power_models): [cmos]
      $(words.subdivisions): [grid]
    """)
    @test !tree.vocabulary.strict
    @test !tree.vocabulary.warn_conflicts
    @test tree.kinds.kinds == [:socket, :block]
    @test declared_symbols(tree.vocabulary, VoltageDomain) == [:VC]
    @test declared_symbols(tree.vocabulary, ClockDomain) == [:CD]
    @test declared_symbols(tree.vocabulary, Class) == [:core]
    @test declared_symbols(tree.vocabulary, PowerModel) == [:cmos]
    @test declared_symbols(tree.vocabulary, Subdivision) == [:grid]
end

@testset "a misspelled domain-rule key was reported as a missing `path`" begin
    @test_throws "mtching" parse_config("""
    vocabulary:
      voltage_domains: [VC2]
    tree:
      - socket: S0
    voltage_domains:
      VC2:
        mtching:
          - path: "S0"
    """)
end

@testset "a document that is not a mapping threw `MethodError`, not `ArgumentError`" begin
    @test_throws ArgumentError parse_config("- just\n- a\n- list\n")
    @test_throws ArgumentError parse_config("a plain scalar\n")
end

@testset "`allow_empty` beside `path` was reported as an unknown attribute" begin
    document = """
    vocabulary:
      voltage_domains: [VC2]
    voltage_domains:
      VC2: {path: "NOWHERE/**", allow_empty: true}
    """
    @test_throws "writes `allow_empty` beside `path`" parse_config(document)
    @test_throws "move the selection under `matching`" parse_config(document)

    # The spelling the message points at is the one that works.
    fixed = parse_config("""
    vocabulary:
      voltage_domains: [VC2]
    voltage_domains:
      VC2:
        allow_empty: true
        matching:
          - path: "NOWHERE/**"
    """)
    @test isempty(domain_members(fixed, VoltageDomain, :VC2))
end

@testset "an override path that is malformed was reported as naming no node" begin
    document = """
    tree:
      - socket: S0
    overrides:
      "S0//C0": {class: cpu}
    """
    @test_throws "empty segment" parse_config(document)
    @test_throws "`overrides.S0//C0`" parse_config(document)
end

@testset "a name YAML reads as a boolean collided with the name written `true`" begin
    # `NO`, `yes`, `on` and `off` are plain strings to this reader; only `true` and `false`,
    # in any capitalisation, resolve to a boolean and so can collide.
    document = """
    tree:
      - socket: S0
        contains:
          - chiplet: True
          - chiplet: "true"
    """
    @test_throws "is the boolean `true`, not a name" parse_config(document)
    @test_throws "quote it to use it as a name" parse_config(document)
    @test _names(descendants(parse_config("""
    tree:
      - socket: S0
        contains:
          - chiplet: NO
          - chiplet: "no"
    """))) == ["S0", "NO", "no"]
end

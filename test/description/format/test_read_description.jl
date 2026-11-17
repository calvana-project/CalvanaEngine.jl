# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Format: load_config
using CalvanaEngine.Tree:
    KindTable,
    Selection,
    descendants,
    domain_members,
    domain_property,
    own_attributes,
    power_model,
    set_attribute!
using CalvanaEngine.Vocabulary: declared_symbols
using Test

"""Read `text` as a chip description and return its tree, for tests about the tree alone."""
_parse_tree(text; keywords...) = parse_config(text; keywords...).tree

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
    tree = _parse_tree(SAMPLE)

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
        @test resolved_attribute(top, :power_model) === PowerModelType(:cmos)
    end

    @testset "inheritance survives the file" begin
        top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test resolved_attribute(top, :power_model) === PowerModelType(:cmos)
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
        shorthand = _parse_tree("""
        vocabulary:
          voltage_domains: [VC2]
        tree:
          - socket: S0
        voltage_domains:
          VC2: "S0"
        """)
        @test _names(domain_members(shorthand, VoltageDomain, :VC2)) == ["S0"]
    end

    @testset "a domain's properties are read beside its rule, or alone" begin
        read = _parse_tree("""
        vocabulary:
          voltage_domains: [VDD]
          clock_domains: [CLK]
          power_models: [cmos, sram]
        tree:
          - socket: S0
            contains: [{block: CORE_0}, {block: L2, power_model: sram}]
        voltage_domains:
          VDD: {nominal: 0.8, matching: ["S0"]}
        clock_domains:
          CLK: {nominal: 2e9}
        power_models:
          cmos: {file: models/cmos.yaml, matching: ["S0/CORE_0"]}
          sram: {file: models/sram.yaml}
        """)
        @test domain_property(read, VoltageDomain, :VDD, :nominal) == 0.8
        @test domain_property(read, ClockDomain, :CLK, :nominal) == 2e9
        @test domain_property(read, PowerModelType, :sram, :file) == "models/sram.yaml"
        # Properties alone define no membership; with `matching:`, both are kept.
        @test !haskey(read.clock_domains, :CLK) && !haskey(read.power_models, :sram)
        @test _names(domain_members(read, PowerModelType, :cmos)) == ["CORE_0"]
        @test power_model(read, "S0/L2") == PowerModelType(:sram)
    end

    @testset "a property the type does not carry, or of the wrong type, is refused" begin
        document(body) = """
            vocabulary: {clock_domains: [CLK], power_models: [cmos]}
            $(body)
            """
        @test_throws "file" _parse_tree(document("clock_domains: {CLK: {file: a.yaml}}"))
        @test_throws "must be a number" _parse_tree(
            document("clock_domains: {CLK: {nominal: fast}}")
        )
        @test_throws "not a name" _parse_tree(document("power_models: {cmos: {file: 7}}"))
        @test_throws "the nominal value of the ClockDomain `:CLK` is -2.0e9" _parse_tree(
            document("clock_domains: {CLK: {nominal: -2e9}}")
        )
    end

    @testset "allow_empty with no matching rule is refused: it belongs to the rule" begin
        refused = "`clock_domains.CLK` writes `allow_empty` and no `matching`"
        @test_throws refused _parse_tree("""
            vocabulary: {clock_domains: [CLK]}
            clock_domains: {CLK: {nominal: 2e9, allow_empty: true}}
            """)
    end

    @testset "the empty document is a tree with no nodes" begin
        @test isempty(descendants(_parse_tree("")))
    end
end

@testset "a project declares its own kinds" begin
    tree = _parse_tree("""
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
        @test_throws "the declared kinds are `die`, `tier`, `cell`" _parse_tree("""
        vocabulary:
          kinds: [die, tier, cell]
        tree:
          - socket: S0
        """)
    end

    @testset "a clashing kind list is refused where it is declared, naming both sides" begin
        @test_throws "`class` is also an attribute" _parse_tree("""
        vocabulary:
          kinds: [socket, class]
        tree: []
        """)
        @test_throws "`vocabulary.kinds`" _parse_tree("""
        vocabulary:
          kinds: [socket, contains]
        tree: []
        """)
    end
end

@testset "the `overrides` section" begin
    @testset "reaches a node without navigating to it" begin
        tree = _parse_tree("""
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
        tree = _parse_tree(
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
        tree = _parse_tree("""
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
            PowerModelType(:sram)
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
        @test_throws "`overrides./S0/NOPE`" _parse_tree(source)
        @test_throws "no node `NOPE` under `/S0`" _parse_tree(source)
    end

    @testset "an unknown attribute names the override that wrote it" begin
        @test_throws "at `overrides./S0`" _parse_tree("""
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

    parsed = _parse_tree("""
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
        @test_throws "the document has 1 unknown section: `treee`" _parse_tree("""
        treee:
          - socket: S0
        """)
        @test_throws "`vocabulary`, `materials`, `stack`" _parse_tree("""
        children:
          - socket: S0
        """)
    end

    @testset "an unknown `vocabulary` key is an error" begin
        @test_throws "`vocabulary` has 1 unknown key: `attributes`" _parse_tree("""
        vocabulary:
          attributes:
            class: Class
        tree: []
        """)
    end

    @testset "an unknown key in a domain body is an error" begin
        @test_throws "`select`" _parse_tree("""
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
        @test_throws "undeclared Class `:core`" _parse_tree("""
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
        @test_throws "unknown attribute `clas`" _parse_tree(source)
        @test_throws "at `/SOCKET_1`" _parse_tree(source)
        @test_throws "not declarable" _parse_tree(source)
    end

    @testset "an entry with no kind key, or with two" begin
        @test_throws "exactly one `<kind>: <name>` key" _parse_tree("""
        tree:
          - name: SOCKET_1
        """)
        @test_throws "found 2" _parse_tree("""
        tree:
          - socket: SOCKET_1
            chiplet: COMPUTE
        """)
    end

    @testset "a class written where a kind goes gets the hint that it is not a kind" begin
        @test_throws "A class such as `core` is not a kind" _parse_tree("""
        vocabulary:
          classes: [core]
        tree:
          - core: X0
        """)
    end

    @testset "out-of-order nesting, naming the path" begin
        @test_throws "under `/SOCKET_1/TOP_ROW`" _parse_tree("""
        tree:
          - socket: SOCKET_1
            contains:
              - block: TOP_ROW
                contains:
                  - component: West_Compute
        """)
    end

    @testset "an attribute value that is not a plain name" begin
        @test_throws "attribute `power_model` must be a plain name" _parse_tree("""
        tree:
          - socket: SOCKET_1
            power_model: {strategy: cmos, node: 7}
        """)
    end

    @testset "an undeclared attribute value is caught under strict" begin
        @test_throws "undeclared PowerModelType `:cmsos`" _parse_tree("""
        vocabulary:
          power_models: [cmos]
        tree:
          - socket: SOCKET_1
            power_model: cmsos
        """)
    end

    @testset "a subdivision belongs to the floorplan, not to the chip document" begin
        @test_throws "unknown attribute `subdivision`" _parse_tree("""
        tree:
          - socket: SOCKET_1
            subdivision: grid_2x2
        """)
        @test_throws "subdivisions" _parse_tree("""
        vocabulary:
          subdivisions: [grid_2x2]
        """)
    end

    @testset "a domain whose selection matches nothing" begin
        @test_throws "selects no node with `NOPE/**`" _parse_tree("""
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
        @test_throws "missing its `path` key" _parse_tree("""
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
        @test_throws "unknown node kind `:blok`" _parse_tree("""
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
        @test_throws "undeclared Class `:cor`" _parse_tree("""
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
        @test_logs (:warn, r"attribute says `:VC_A`") match_mode = :any _parse_tree(source)
    end

    @testset "the document can turn it off" begin
        tree = @test_logs _parse_tree(quiet)
        @test !tree.vocabulary.warn_conflicts
        @test voltage_domain(tree, "S0/CORE_0") == VoltageDomain(:VC_A)
    end

    @testset "the caller overrides the document either way" begin
        @test_logs _parse_tree(source; warn_conflicts=false)
        @test_logs (:warn, r"attribute says") match_mode = :any _parse_tree(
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
    tree = @test_logs (:warn, r"registering undeclared Class `:core`") match_mode = :any _parse_tree(
        text
    )
    @test declared_symbols(tree.vocabulary, Class) == [:core]
    @test resolved_attribute(resolve_node(tree, "SOCKET_1"), :power_model) ==
        PowerModelType(:cmos)
end

# Tests below are named for the defect they pin, so a failure reads as "that bug is back"
# rather than "some behaviour changed".

@testset "a key written twice in a mapping was read as the last one" begin
    @test_throws "`overrides` writes the key `/S0` twice" _parse_tree("""
    tree:
      - socket: S0
    overrides:
      /S0: {class: a}
      /S0: {class: b}
    """)
    @test_throws "`voltage_domains` writes the key `VC2` twice" _parse_tree("""
    voltage_domains:
      VC2: "S0"
      VC2: "S1"
    """)
    @test_throws "`clock_domains` writes the key `CD1` twice" _parse_tree("""
    clock_domains:
      CD1: "S0"
      CD1: "S1"
    """)
    @test_throws "`tree[1]` writes the key `class` twice" _parse_tree("""
    tree:
      - socket: S0
        class: a
        class: b
    """)
end

@testset "a key overriding a `<<:` merge is refused as a repeat" begin
    # Merging is YAML's own reuse, which these documents do not support; the check that
    # refuses a repeated key cannot tell a merge's override from a repeat, so it says both.
    @test_throws "merged in with `<<:`" _parse_tree("""
    tree:
      - socket: S0
        <<: {class: a}
        class: b
    """)
end

@testset "the `package:` section is gone, and is refused as unknown" begin
    @test_throws "unknown section: `package`" _parse_tree("""
    package:
      - lid: LID
    """)
end

@testset "`vocabulary:` keys were checked against the grammar but read by literal" begin
    # Every key the grammar names is read under the spelling the grammar gives it.
    words = CalvanaEngine.Grammar.VOCABULARY
    tree = _parse_tree("""
    $(CalvanaEngine.Grammar.DOCUMENT.vocabulary):
      $(words.strict): false
      $(words.warn_conflicts): false
      $(words.kinds): [socket, block]
      $(words.voltage_domains): [VC]
      $(words.clock_domains): [CD]
      $(words.classes): [core]
      $(words.power_models): [cmos]
    """)
    @test !tree.vocabulary.strict
    @test !tree.vocabulary.warn_conflicts
    @test tree.kinds.kinds == [:socket, :block]
    @test declared_symbols(tree.vocabulary, VoltageDomain) == [:VC]
    @test declared_symbols(tree.vocabulary, ClockDomain) == [:CD]
    @test declared_symbols(tree.vocabulary, Class) == [:core]
    @test declared_symbols(tree.vocabulary, PowerModelType) == [:cmos]
end

@testset "a misspelled domain-rule key was reported as a missing `path`" begin
    @test_throws "mtching" _parse_tree("""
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
    @test_throws ArgumentError _parse_tree("- just\n- a\n- list\n")
    @test_throws ArgumentError _parse_tree("a plain scalar\n")
end

@testset "`allow_empty` beside `path` was reported as an unknown attribute" begin
    document = """
    vocabulary:
      voltage_domains: [VC2]
    voltage_domains:
      VC2: {path: "NOWHERE/**", allow_empty: true}
    """
    @test_throws "writes `allow_empty` beside `path`" _parse_tree(document)
    @test_throws "move the selection under `matching`" _parse_tree(document)

    # The spelling the message points at is the one that works.
    fixed = _parse_tree("""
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
    @test_throws "empty segment" _parse_tree(document)
    @test_throws "`overrides.S0//C0`" _parse_tree(document)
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
    @test_throws "is the boolean `true`, not a name" _parse_tree(document)
    @test_throws "quote it to use it as a name" _parse_tree(document)
    @test _names(descendants(_parse_tree("""
    tree:
      - socket: S0
        contains:
          - chiplet: NO
          - chiplet: "no"
    """))) == ["S0", "NO", "no"]
end

# --- materials and the stack ------------------------------------------------------------

const _STACKED = """
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  copper: {conductivity: 400, density: 8960, specific_heat: 385}
  paste: {conductivity: 5, density: 2600, specific_heat: 800}
stack:
  - layer: HEATSINK
    material: copper
    thickness: 6
    on: LID
  - layer: LID
    material: copper
    thickness: 1
    on: CCD_0
    interface: {face: bottom, material: paste, thickness: 0.1}
  - layer: CCD_0
    material: silicon
    thickness: 0.7
    datum: true
  - layer: IOD
    material: silicon
    thickness: 0.7
    datum: true
  - layer: BOARD
    material: silicon
    thickness: 1.6
    below: CCD_0
"""

"""Return `_STACKED` with `old` replaced by `new`, for a test that breaks one line of it."""
_stacked(old, new) = replace(_STACKED, old => new)

@testset "reading materials and the stack" begin
    stack = parse_config(_STACKED).stack

    @testset "each material is read with its three properties" begin
        @test sort!(collect(keys(stack.materials))) == [:copper, :paste, :silicon]
        @test stack.materials[:copper].conductivity == 400
    end

    @testset "entries are added whatever order they are written in" begin
        # HEATSINK is written first and rests on LID, which rests on CCD_0 below it.
        @test sort!(collect(keys(stack.layers))) == [:BOARD, :CCD_0, :HEATSINK, :IOD, :LID]
        @test CalvanaEngine.Stack.elevation(stack, :HEATSINK) ≈ 1.7
        @test CalvanaEngine.Stack.elevation(stack, :BOARD) ≈ -1.6
    end

    @testset "an interface is read as one mapping or as a list" begin
        @test only(stack.layers[:LID].interfaces).face === :bottom
        listed = _stacked(
            "interface: {face: bottom, material: paste, thickness: 0.1}",
            "interface:\n      - {face: bottom, with: [CCD_0], material: paste, thickness: 0.1}",
        )
        @test only(parse_config(listed).stack.layers[:LID].interfaces).with == [:CCD_0]
    end

    @testset "a document with no stack reads as an empty one" begin
        empty = parse_config("tree:\n  - socket: S0\n").stack
        @test isempty(empty.layers)
        @test isempty(empty.materials)
    end

    @testset "an ambient's infinite capacity is read from `.inf`" begin
        text = _stacked(
            "paste: {conductivity: 5, density: 2600",
            "paste: {conductivity: 5, density: .inf",
        )
        @test parse_config(text).stack.materials[:paste].density == Inf
    end
end

@testset "what reading materials and the stack refuses" begin
    @testset "a material missing a property, or with a bad one" begin
        @test_throws "material `paste` has no `specific_heat:`" parse_config(
            _stacked(", specific_heat: 800}", "}")
        )
        @test_throws "material `paste`: a material's `conductivity` must be positive" parse_config(
            _stacked("conductivity: 5,", "conductivity: 0,")
        )
        @test_throws "material `paste` has 1 unknown key: `colour`" parse_config(
            _stacked("specific_heat: 800}", "specific_heat: 800, colour: grey}")
        )
    end

    @testset "an entry with no name, material or thickness" begin
        @test_throws "has no `layer:`" parse_config(
            _stacked("  - layer: IOD\n    material", "  - material")
        )
        @test_throws "layer `BOARD` has no `thickness:`" parse_config(
            _stacked("    thickness: 1.6\n", "")
        )
        @test_throws "a stack entry has 1 unknown key: `colour`" parse_config(
            _stacked(
                "  - layer: IOD\n    material: silicon\n",
                "  - layer: IOD\n    colour: grey\n    material: silicon\n",
            ),
        )
    end

    @testset "a layer that is no datum and rests on nothing, or says `datum: false`" begin
        forgotten = _stacked("    thickness: 6\n    on: LID\n", "    thickness: 6\n")
        @test_throws "layer `HEATSINK` states none of `datum`, `on` and `below`" parse_config(
            forgotten
        )
        @test_throws "writes `datum: false`" parse_config(
            _stacked("    on: LID\n", "    on: LID\n    datum: false\n")
        )
    end

    @testset "a layer written twice" begin
        twice =
            _STACKED *
            "  - layer: IOD\n    material: silicon\n    thickness: 1\n    datum: true\n"
        @test_throws "writes the layer `IOD` twice" parse_config(twice)
    end

    @testset "a support no entry writes, and supports in a cycle" begin
        @test_throws "layer `BOARD` rests on `DIE`, which the stack does not hold" parse_config(
            _stacked("below: CCD_0", "below: DIE")
        )
        cycle = _stacked(
            "    datum: true\n  - layer: IOD", "    on: HEATSINK\n  - layer: IOD"
        )
        @test_throws "rest on each other in a cycle" parse_config(cycle)
    end

    @testset "a material `materials:` does not define" begin
        @test_throws "the material `gold`" parse_config(
            _stacked(
                "material: copper\n    thickness: 6", "material: gold\n    thickness: 6"
            ),
        )
    end

    @testset "an interface the stack refuses, named where it was written" begin
        @test_throws "the `interface:` of layer `LID`: an interface's face is `:top` or `:bottom`, not `:side`" parse_config(
            _stacked("face: bottom", "face: side")
        )
        @test_throws "the `interface:` of layer `LID` has no `thickness:`" parse_config(
            _stacked(", thickness: 0.1}", "}")
        )
        @test_throws "the top face of layer `HEATSINK` carries an interface, and meets no layer" parse_config(
            _stacked(
                "    thickness: 6\n    on: LID\n",
                "    thickness: 6\n    on: LID\n    interface: {face: top, material: paste, thickness: 0.1}\n",
            ),
        )
    end

    @testset "`materials` and `stack` are sections the grammar knows" begin
        @test_throws "unknown section: `stacks`" parse_config("stacks: []\n")
    end
end

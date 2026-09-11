# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Format: load_config
using CalvanaEngine.Layout:
    KindTable, Selection, domain_members, nodes, own_attributes, path, set_attribute!
using CalvanaEngine.Vocabulary: declared_symbols
using Test

const SAMPLE = """
vocabulary:
  strict: true
  voltage_domains: [VC2, VC3]
  clock_domains: [CD1, CD2]
  classes: [core, cache, phy]
  power_models: [cmos]
package:
  - substrate: PKG_SUB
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

@testset "parsing" begin
    tree = parse_config(SAMPLE)

    @testset "builds the tree the file describes" begin
        # `package` is authored first, so its bodies come first among the root's children.
        @test _names(nodes(tree)) == [
            "PKG_SUB",
            "SOCKET_1",
            "COMPUTE",
            "West_Compute",
            "TOP_ROW",
            "BOT_ROW",
            "IO",
            "PHY_WEST",
        ]
        @test resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW").kind ==
            NodeKind(:block)
        @test resolve_node(tree, "PKG_SUB").kind == NodeKind(:substrate)
    end

    @testset "declares the vocabulary" begin
        @test declared_symbols(tree.vocabulary, VoltageDomain) == [:VC2, :VC3]
        @test declared_symbols(tree.vocabulary, ClockDomain) == [:CD1, :CD2]
        @test declared_symbols(tree.vocabulary, Class) == [:cache, :core, :phy]
        @test tree.vocabulary.strict
        @test tree.vocabulary.warn_conflicts
    end

    @testset "an omitted `tree_kinds:` gets the engine's default" begin
        @test tree.kinds == KindTable()
        @test tree.kinds.tree_kinds == [:socket, :chiplet, :cluster, :component, :block]
    end

    @testset "wraps bare symbols using the engine's attribute table" begin
        top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test resolved_attribute(top, :class) === Class(:core)
        @test resolved_attribute(top, :clock_domain) === ClockDomain(:CD1)
        # A Symbol-typed attribute stays a Symbol, not a typed wrapper.
        @test resolved_attribute(top, :power_model) === PowerModel(:cmos)
    end

    @testset "inheritance survives the file" begin
        top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test resolved_attribute(top, :power_model) === PowerModel(:cmos)
        @test !haskey(own_attributes(top), :power_model)
    end

    @testset "domains parse, both by selection and by attribute" begin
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
end

@testset "a project declares its own kinds" begin
    tree = parse_config("""
    vocabulary:
      tree_kinds: [die, tier, cell]
      package_kinds: [carrier]
    package:
      - carrier: BASE
    tree:
      - die: D0
        contains:
          - tier: T0
            contains:
              - cell: C0
    """)

    @testset "position in the list is the level" begin
        @test tree.kinds.tree_kinds == [:die, :tier, :cell]
        @test _names(nodes(tree)) == ["BASE", "D0", "T0", "C0"]
        @test resolve_node(tree, "D0/T0/C0").kind == NodeKind(:cell)
    end

    @testset "a level the default does not have" begin
        # `cluster` is in the default order and can simply be used.
        with_cluster = parse_config("""
        tree:
          - socket: S0
            contains:
              - chiplet: CCD_0
                contains:
                  - cluster: CL_0
                    contains:
                      - block: CORE_0
        """)
        @test resolve_node(with_cluster, "S0/CCD_0/CL_0").kind == NodeKind(:cluster)
    end

    @testset "a kind the project did not declare is rejected by name" begin
        @test_throws "the declared kinds are `die`, `tier`, `cell`, `carrier`" parse_config(
            """
            vocabulary:
              tree_kinds: [die, tier, cell]
              package_kinds: [carrier]
            tree:
              - socket: S0
            """
        )
    end

    @testset "a clashing kind list is rejected at declaration, naming both sides" begin
        @test_throws "is also the attribute `class`" parse_config("""
        vocabulary:
          tree_kinds: [socket, class]
        tree: []
        """)
        @test_throws "reserved structural word" parse_config("""
        vocabulary:
          tree_kinds: [socket, contains]
        tree: []
        """)
    end

    @testset "the round trip keeps a declared kind list" begin
        @test parse_config(emit_config(tree)) == tree
        @test occursin("tree_kinds: [die, tier, cell]", emit_config(tree))
        @test occursin("package_kinds: [carrier]", emit_config(tree))
    end
end

@testset "the `package` section" begin
    @testset "package kinds are closed and sit beside a socket" begin
        tree = parse_config("""
        package:
          - heatsink: HS_MAIN
          - tim: TIM_TOP
          - lid: LID
          - substrate: PKG_SUB
        tree:
          - socket: SOCKET_0
        """)
        @test _names(nodes(tree)) == ["HS_MAIN", "TIM_TOP", "LID", "PKG_SUB", "SOCKET_0"]
        @test string(path(resolve_node(tree, "PKG_SUB"))) == "/PKG_SUB"
        # Stack order is authored order and survives the round trip.
        @test parse_config(emit_config(tree)) == tree
    end

    @testset "a package kind cannot contain anything" begin
        @test_throws "closed kind and cannot contain anything" parse_config("""
        package:
          - heatsink: HS
            contains:
              - block: FIN
        """)
    end

    @testset "the two sections do not accept each other's kinds" begin
        @test_throws "`package` holds package kinds only" parse_config("""
        package:
          - socket: S0
        """)
        @test_throws "move it to `tree`" parse_config("""
        package:
          - socket: S0
        """)
        @test_throws "belongs in the `package` section, not `tree`" parse_config("""
        tree:
          - substrate: PKG_SUB
        """)
    end

    @testset "emission splits them back apart" begin
        emitted = emit_config(
            parse_config("package:\n  - lid: LID\ntree:\n  - socket: S0\n")
        )
        @test occursin("package:\n  - lid: LID\n", emitted)
        @test occursin("tree:\n  - socket: S0\n", emitted)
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

    @testset "emission expands it onto the node it named" begin
        tree = parse_config("""
        vocabulary:
          power_models: [sram]
        tree:
          - socket: S0
            contains:
              - block: CORE_0
        overrides:
          /S0/CORE_0: {power_model: sram}
        """)
        emitted = emit_config(tree)
        @test !occursin("overrides", emitted)
        @test occursin("- block: CORE_0\n        power_model: sram", emitted)
        @test parse_config(emitted) == tree
    end
end

@testset "the parser is a pure front-end" begin
    @testset "the file and the API build the same tree" begin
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
end

@testset "round trip" begin
    tree = parse_config(SAMPLE)

    @testset "parse → emit → parse gives an equal tree" begin
        again = parse_config(emit_config(tree))
        @test again == tree
    end

    @testset "emitting is deterministic" begin
        @test emit_config(tree) == emit_config(tree)
        @test emit_config(parse_config(emit_config(tree))) == emit_config(tree)
    end

    @testset "emitting writes only own attributes, not inherited ones" begin
        emitted = emit_config(tree)
        # `power_model: cmos` is set once on the socket and must not be repeated below it.
        @test count("power_model: cmos", emitted) == 1
    end

    @testset "the renamed keywords are what comes out" begin
        emitted = emit_config(tree)
        @test occursin("contains:", emitted)
        @test !occursin("children:", emitted)
        @test occursin("matching:", emitted)
        @test !occursin("select:", emitted)
        @test occursin("classes: [cache, core, phy]", emitted)
        @test !occursin("roles:", emitted)
    end

    @testset "through a file, written by the caller" begin
        # `save_config` is gone: emission is a data tool, and writing it is one line.
        directory = mktempdir()
        file = joinpath(directory, "chip.yaml")
        write(file, emit_config(tree))
        @test isfile(file)
        @test load_config(file) == tree
    end

    @testset "a tree built programmatically survives a round trip" begin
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

    @testset "a name glob survives a round trip through the file" begin
        # `[` and `?` are outside the emitter's safe-scalar set, so the pattern comes back
        # quoted. It must still parse to the same selection.
        tree = parse_config("""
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
        @test _names(domain_members(tree, VoltageDomain, :VC2)) == ["CORE_0", "CORE_1"]
        @test parse_config(emit_config(tree)) == tree
    end

    @testset "names that YAML would misread stay strings" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :NO)
        built = ChipTree(vocabulary)
        socket = add_node!(built, "", :SOCKET_1, :socket)
        add_node!(built, socket, :CORE_0, :block)
        define_domain!(built, VoltageDomain, :NO, Selection("SOCKET_1/**"; kind=:block))
        emitted = emit_config(built)
        @test occursin("\"NO\"", emitted)
        @test parse_config(emitted) == built
    end

    @testset "an empty tree round-trips, and every section is written" begin
        empty = ChipTree(ChipVocabulary())
        emitted = emit_config(empty)
        for section in ("vocabulary", "package", "tree", "voltage_domains", "clock_domains")
            @test occursin(section * ":", emitted)
        end
        @test parse_config(emitted) == empty
    end
end

@testset "config errors name what is wrong" begin
    @testset "an unknown section is an error, not a silently ignored line" begin
        @test_throws "the document has 1 unknown section: `treee`" parse_config("""
        treee:
          - socket: S0
        """)
        # The old grammar's words are gone, and the message says what the sections are.
        @test_throws "`vocabulary`, `package`, `tree`, `overrides`" parse_config("""
        children:
          - socket: S0
        """)
    end

    @testset "an unknown `vocabulary` key is an error" begin
        # `attributes:` is exactly the key the format revision removed.
        @test_throws "`vocabulary` has 1 unknown key: `attributes`" parse_config("""
        vocabulary:
          attributes:
            class: Class
        tree: []
        """)
        @test_throws "`roles`" parse_config("""
        vocabulary:
          roles: [core]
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
          strict: true
          classes: [core]
        tree:
          - socket: SOCKET_1
            clas: core
        """
        @test_throws "unknown attribute `clas`" parse_config(source)
        @test_throws "at `/SOCKET_1`" parse_config(source)
        @test_throws "not declarable" parse_config(source)
    end

    @testset "an entry with no kind key" begin
        @test_throws "exactly one `<kind>: <name>` key" parse_config("""
        vocabulary: {}
        tree:
          - name: SOCKET_1
        """)
    end

    @testset "an entry with two kind keys" begin
        @test_throws "found 2" parse_config("""
        vocabulary: {}
        tree:
          - socket: SOCKET_1
            chiplet: COMPUTE
        """)
    end

    @testset "out-of-order nesting, naming the path" begin
        @test_throws "under `/SOCKET_1/TOP_ROW`" parse_config("""
        vocabulary: {}
        tree:
          - socket: SOCKET_1
            contains:
              - block: TOP_ROW
                contains:
                  - component: West_Compute
        """)
    end

    @testset "an attribute value that is not a plain name" begin
        @test_throws "attribute `subdivision` expects a declared name" parse_config("""
        tree:
          - socket: SOCKET_1
            subdivision: {strategy: grid, nx: 2}
        """)
    end

    @testset "an undeclared attribute value is caught under strict" begin
        # Every attribute value is a declared symbol, so `strict` reaches all of them. Before
        # `power_model` and `subdivision` were typed symbols these two typos were accepted
        # silently, which is the failure the strict vocabulary exists to prevent.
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
        # And a non-strict vocabulary registers them instead, exactly as for a domain.
        tree = Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
            parse_config("""
            vocabulary:
              strict: false
            tree:
              - socket: SOCKET_1
                power_model: cmos
            """)
        end
        @test resolved_attribute(resolve_node(tree, "SOCKET_1"), :power_model) ==
            PowerModel(:cmos)
    end

    @testset "a domain whose selection matches nothing" begin
        @test_throws "matched no nodes" parse_config("""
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

    @testset "on by default, and warns while loading" begin
        @test_logs(
            (:warn, r"attribute says `:VC_A`"), match_mode = :any, parse_config(source)
        )
    end

    @testset "the document can turn it off" begin
        quiet = replace(source, "vocabulary:\n" => "vocabulary:\n  warn_conflicts: false\n")
        tree = @test_logs parse_config(quiet)
        @test !tree.vocabulary.warn_conflicts
        @test voltage_domain(tree, "S0/CORE_0") == VoltageDomain(:VC_A)
    end

    @testset "the caller overrides the document either way" begin
        @test_logs parse_config(source; warn_conflicts=false)
        loud = replace(source, "vocabulary:\n" => "vocabulary:\n  warn_conflicts: false\n")
        @test_logs(
            (:warn, r"attribute says"),
            match_mode = :any,
            parse_config(loud; warn_conflicts=true)
        )
    end

    @testset "the setting survives a round trip" begin
        quiet = replace(source, "vocabulary:\n" => "vocabulary:\n  warn_conflicts: false\n")
        tree = parse_config(quiet)
        @test occursin("warn_conflicts: false", emit_config(tree))
        @test parse_config(emit_config(tree)) == tree
    end
end

@testset "non-strict parsing registers and warns" begin
    text = """
    vocabulary:
      strict: false
    tree:
      - socket: SOCKET_1
        class: core
    """
    tree = @test_logs (:warn, r"registering undeclared Class `:core`") match_mode = :any parse_config(
        text
    )
    @test declared_symbols(tree.vocabulary, Class) == [:core]
end

using CalvanaEngine.Layout: ChipTree, KindTable, add_node!, nodes
using CalvanaEngine.Vocabulary: ChipVocabulary

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "a misspelled domain-rule key was reported as a missing `path`" begin
    document = """
    vocabulary:
      voltage_domains: [VC2]
    tree:
      - socket: S0
    voltage_domains:
      VC2:
        mtching:
          - path: "S0"
    """
    message = try
        parse_config(document)
        ""
    catch exception
        sprint(showerror, exception)
    end
    @test occursin("mtching", message)
end

@testset "a document that is not a mapping threw `MethodError`, not `ArgumentError`" begin
    @test_throws ArgumentError parse_config("- just\n- a\n- list\n")
    @test_throws ArgumentError parse_config("a plain scalar\n")
end

@testset "a kind named like a YAML keyword was emitted unquoted" begin
    vocabulary = ChipVocabulary()
    tree = ChipTree(vocabulary; kinds=KindTable([:socket, :no], Symbol[]))
    socket = add_node!(tree, "", :S0, :socket)
    add_node!(tree, socket, :N0, :no)
    @test parse_config(emit_config(tree)) == tree
end

@testset "emission grouped root children, so a mixed root did not round-trip" begin
    # Documented behaviour: package kinds are written first, so an interleaved root comes
    # back reordered. The guarantee holds when the root does not interleave.
    tree = ChipTree(ChipVocabulary())
    add_node!(tree, "", :S0, :socket)
    add_node!(tree, "", :LID_0, :lid)
    @test [node.name for node in nodes(parse_config(emit_config(tree)))] == [:LID_0, :S0]

    ordered = ChipTree(ChipVocabulary())
    add_node!(ordered, "", :LID_0, :lid)
    add_node!(ordered, "", :S0, :socket)
    @test parse_config(emit_config(ordered)) == ordered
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
    # The path is not merely absent -- it cannot be parsed at all, and saying "names no
    # node" hid that.
    @test_throws "empty segment" parse_config(document)
    @test_throws "`overrides.S0//C0`" parse_config(document)
end

@testset "a name YAML reads as a boolean collided with the name written `true`" begin
    # `NO`, `yes`, `on` and `off` are plain strings to this reader; only `true` and
    # `false`, in any capitalisation, resolve to a boolean and so can collide.
    document = """
    tree:
      - socket: S0
        contains:
          - chiplet: True
          - chiplet: "true"
    """
    @test_throws "is the boolean `true`, not a name" parse_config(document)
    @test_throws "quote it to use it as a name" parse_config(document)

    @test [node.name for node in nodes(parse_config("""
    tree:
      - socket: S0
        contains:
          - chiplet: NO
          - chiplet: "no"
    """))] == [:S0, :NO, :no]
end

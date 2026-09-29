# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: ChipStack, ChipVocabulary, emit_config, parse_config
using CalvanaEngine.Grammar: RESERVED_WORDS, isreserved
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Tree:
    DEFAULT_KINDS,
    KindTable,
    NodeKind,
    Selection,
    add_node!,
    can_contain,
    clock_domain,
    define_domain!,
    descendants,
    domain_members,
    domain_of,
    hasattribute,
    haskind,
    isleaf,
    isroot,
    kind_names,
    matches,
    own_attributes,
    parts,
    resolve_kind,
    resolve_node,
    resolved_attribute,
    select,
    set_attribute!,
    tryresolve_node,
    validate_tree,
    voltage_domain
using CalvanaEngine.Vocabulary:
    ATTRIBUTE_TYPES,
    Class,
    ClockDomain,
    PowerModel,
    Subdivision,
    VoltageDomain,
    attribute_keys,
    attribute_type,
    declare!,
    declared_symbols,
    isattribute,
    isdeclared
using Logging: Logging, NullLogger, with_logger
using Test

@testset "the logical tree, as specified" begin
    # The message of the ArgumentError `f` throws, or "" when it throws nothing.
    function errmsg(f)
        try
            f()
        catch err
            return err isa ArgumentError ? err.msg : "not an ArgumentError: $(typeof(err))"
        end
        return ""
    end
    mentions(msg, needles...) = all(needle -> occursin(needle, msg), needles)
    quiet(f) = with_logger(f, NullLogger())
    path_string(node) = string(NodePath(node))
    path_strings(nodes) = [path_string(node) for node in nodes]
    selected(tree, pattern) = path_strings(select(tree, pattern; allow_empty=true))
    haskindof(node, kind) = matches(Selection("**"; kind=kind), node)
    typed(T, name) = name === nothing ? nothing : T(name)

    two_sockets = """
        vocabulary:
          strict: true
          voltage_domains: [VC_CORE, VC_SOC, VC_HBM]
          clock_domains: [CLK_CORE, CLK_UNCORE, CLK_MEM]
          classes: [core, cache, phy, memory, uncore]
          power_models: [cmos_7nm, cmos_12nm, sram_7nm]
          subdivisions: [grid_2x2]

        tree:
          - socket: SOCKET_0
            power_model: cmos_7nm
            contains:
              - chiplet: CCD_0
                clock_domain: CLK_CORE
                contains:
                  - component: CORE_CLUSTER_W
                    contains:
                      - block: CORE_0
                        class: core
                        subdivision: grid_2x2
                      - block: CORE_1
                        class: core
                      - block: L3_SLICE_0
                        class: cache
                        power_model: sram_7nm
                  - component: CORE_CLUSTER_E
                    contains:
                      - block: CORE_2
                        class: core
                      - block: CORE_3
                        class: core
              - chiplet: IOD
                clock_domain: CLK_UNCORE
                power_model: cmos_12nm
                contains:
                  - block: PHY_WEST
                    class: phy
                  - block: PHY_EAST
                    class: phy
                  - component: UNCORE
                    contains:
                      - block: FABRIC
                        class: uncore
              - chiplet: HBM_STACK_0
                class: memory
                voltage_domain: VC_HBM
                clock_domain: CLK_MEM

          - socket: SOCKET_1
            power_model: cmos_7nm
            contains:
              - chiplet: CCD_0
                clock_domain: CLK_CORE
                contains:
                  - block: CORE_0
                    class: core

        voltage_domains:
          VC_CORE:
            matching:
              - path: "**"
                kind: block
                class: core
          VC_SOC:
            matching:
              - path: "SOCKET_0/IOD/**"
                kind: block
              - path: "SOCKET_0/CCD_0/**"
                kind: block
                class: cache

        clock_domains:
          CLK_MEM:
            matching:
              - path: "**/HBM_STACK_0"
        """

    # The four chiplets are copies of one unit, so they are written by a loop.
    function chiplet_b(chiplet)
        lines = [
            "      - chiplet: $chiplet",
            "        clock_domain: CLK_CORE",
            "        contains:",
        ]
        for (cluster, l3) in (("CLUSTER_0", "L3_0"), ("CLUSTER_1", "L3_1"))
            push!(lines, "          - cluster: $cluster", "            contains:")
            for (block, class) in (
                ("CORE_0", "core"),
                ("CORE_1", "core"),
                ("CORE_2", "core"),
                ("CORE_3", "core"),
                (l3, "cache"),
            )
                push!(
                    lines, "              - block: $block", "                class: $class"
                )
            end
        end
        return join(lines, "\n") * "\n"
    end
    repeated_chiplets =
        """
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_L3]
  clock_domains: [CLK_CORE]
  classes: [core, cache]
  power_models: [cmos_5nm]

tree:
  - socket: SOCKET_0
    power_model: cmos_5nm
    contains:
""" *
        join(chiplet_b.(["CCD_0", "CCD_1", "CCD_2", "CCD_3"])) *
        """

voltage_domains:
  VC_CORE:
    matching:
      - path: "SOCKET_0/**"
        kind: block
        class: core
  VC_L3:
    matching:
      - path: "SOCKET_0/**"
        kind: block
        class: cache
"""

    non_strict = """
        vocabulary:
          strict: false

        tree:
          - socket: S0
            contains:
              - block: BLK_0
                class: core
              - block: BLK_1
                class: core

        voltage_domains:
          VC_MAIN:
            matching:
              - path: "S0/**"
                kind: block
          VC_SPARE:
            allow_empty: true
            matching:
              - path: "S0/FUTURE/**"
        """

    claimed_twice = """
        vocabulary:
          strict: true
          voltage_domains: [VC_A, VC_B]
          classes: [core]
        tree:
          - socket: S0
            contains:
              - block: CORE_0
                class: core
        voltage_domains:
          VC_A:
            matching:
              - path: "S0/**"
                kind: block
          VC_B:
            matching:
              - path: "**"
                class: core
        """

    domains_by_attribute = """
        vocabulary:
          strict: true
          voltage_domains: [VC_CORE, VC_SOC]
        tree:
          - socket: SOCKET_0
            contains:
              - chiplet: CCD_0
                contains:
                  - block: CORE_0
                    voltage_domain: VC_CORE
                  - block: CORE_1
                    voltage_domain: VC_CORE
                  - block: L3_SLICE_0
                    voltage_domain: VC_SOC
              - chiplet: IOD
                voltage_domain: VC_SOC
                contains:
                  - block: PHY_WEST
                  - block: PHY_EAST
          - socket: SOCKET_1
            contains:
              - chiplet: CCD_0
                contains:
                  - block: CORE_0
                    voltage_domain: VC_CORE
        """

    attribute_and_membership = """
        vocabulary:
          strict: true
          voltage_domains: [VC_CORE, VC_SOC]
          clock_domains: [CLK_MAIN, CLK_TEST]
          classes: [core, cache]
        tree:
          - socket: SOCKET_0
            clock_domain: CLK_MAIN
            contains:
              - chiplet: CCD_0
                voltage_domain: VC_CORE
                contains:
                  - block: CORE_0
                    class: core
                  - block: CORE_1
                    class: core
                  - block: L3_SLICE_0
                    class: cache
                    voltage_domain: VC_SOC
              - chiplet: IOD
                contains:
                  - block: PHY_WEST
                    class: cache
        voltage_domains:
          VC_SOC:
            matching:
              - path: "SOCKET_0/IOD/**"
                kind: block
        overrides:
          /SOCKET_0/CCD_0/CORE_1: {clock_domain: CLK_TEST}
        """

    # ------------------------------------------------------------------ nodes and kinds

    @testset "the root is implicit and the top entries of the tree are its children" begin
        tree = parse_config("""
            tree:
              - socket: S0
              - socket: S1
            """).tree
        root = resolve_node(tree, "")
        @test isroot(root)
        @test resolve_node(tree, "/") === root
        @test path_string(root) == "/"
        @test path_strings(descendants(tree)) == ["/S0", "/S1"]
        @test !isroot(resolve_node(tree, "S0"))
    end

    @testset "no document may write a node of the root's kind" begin
        @test !haskind(KindTable(), :root)
        @test_throws ArgumentError parse_config("""
            tree:
              - root: R
            """)
    end

    @testset "children are kept in the order they were added" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :S0, :socket)
        for name in (:ZED, :ALPHA, :MID)
            add_node!(tree, socket, name, :block)
        end
        @test path_strings(descendants(socket)) == ["/S0/ZED", "/S0/ALPHA", "/S0/MID"]

        parsed = parse_config("""
            tree:
              - socket: S0
                contains:
                  - block: ZED
                  - block: ALPHA
                  - block: MID
            """).tree
        @test path_strings(descendants(parsed)) ==
            ["/S0", "/S0/ZED", "/S0/ALPHA", "/S0/MID"]
    end

    @testset "descendants are in pre-order and never include the start or the root" begin
        tree = parse_config(two_sockets).tree
        socket = resolve_node(tree, "SOCKET_1")
        @test path_strings(descendants(socket)) ==
            ["/SOCKET_1/CCD_0", "/SOCKET_1/CCD_0/CORE_0"]
        @test isempty(descendants(resolve_node(tree, "SOCKET_1/CCD_0/CORE_0")))
        @test !any(isroot, descendants(tree))
    end

    @testset "a tree entry with no kind key, or with two, is refused" begin
        none = errmsg(() -> parse_config("""
            vocabulary:
              classes: [core]
            tree:
              - class: core
            """))
        @test mentions(none, "socket", "block")
        two = errmsg(() -> parse_config("""
            tree:
              - socket: S0
                chiplet: C0
            """))
        @test mentions(two, "2", "socket", "block")
    end

    @testset "the default kinds are socket, chiplet, cluster, component, block" begin
        default = [:socket, :chiplet, :cluster, :component, :block]
        @test collect(DEFAULT_KINDS) == default
        @test kind_names(KindTable()) == default
        output = emit_config(parse_config("tree: []"))
        @test occursin("kinds: [socket, chiplet, cluster, component, block]", output)
    end

    @testset "a child's level must be strictly greater than its parent's" begin
        table = KindTable()
        kind = NodeKind
        @test can_contain(table, kind(:socket), kind(:chiplet))
        @test can_contain(table, kind(:chiplet), kind(:block))
        @test can_contain(table, kind(:socket), kind(:block))
        @test !can_contain(table, kind(:block), kind(:component))
        @test !can_contain(table, kind(:chiplet), kind(:chiplet))

        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :S0, :socket)
        chiplet = add_node!(tree, socket, :C0, :chiplet)
        component = add_node!(tree, chiplet, :K0, :component)
        @test add_node!(tree, component, :B0, :block) isa CalvanaEngine.Tree.Node
        @test add_node!(tree, chiplet, :B1, :block) isa CalvanaEngine.Tree.Node
        @test add_node!(tree, socket, :B2, :block) isa CalvanaEngine.Tree.Node
        @test_throws ArgumentError add_node!(tree, "S0/C0/K0/B0", :K1, :component)
        @test_throws ArgumentError add_node!(tree, chiplet, :C1, :chiplet)
    end

    @testset "nesting out of order names both kinds, their levels and the parent" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :S0, :socket)
        block = add_node!(tree, socket, :B0, :block)
        msg = errmsg(() -> add_node!(tree, block, :K0, :component))
        @test mentions(msg, "block", "component", "5", "4", "/S0/B0")

        doc_msg = errmsg(() -> parse_config("""
            tree:
              - socket: S0
                contains:
                  - block: B0
                    contains:
                      - component: K0
            """))
        @test mentions(doc_msg, "block", "component", "/S0/B0")
    end

    @testset "a level a document never writes costs it nothing" begin
        doc = """
            tree:
              - socket: S0
                contains:
                  - chiplet: C0
                    contains:
                      - block: B0
            """
        tree = parse_config(doc).tree
        @test path_strings(descendants(tree)) == ["/S0", "/S0/C0", "/S0/C0/B0"]
        @test isempty(select(tree, Selection("**"; kind=:cluster); allow_empty=true))
    end

    @testset "a document may declare its own kinds, whose order is their level" begin
        doc = """
            vocabulary:
              kinds: [pkg, die, unit]
            tree:
              - pkg: P0
                contains:
                  - unit: U0
            """
        description = parse_config(doc)
        @test haskindof(resolve_node(description.tree, "P0/U0"), :unit)
        @test occursin("kinds: [pkg, die, unit]", emit_config(description))
        @test_throws ArgumentError parse_config("""
            vocabulary:
              kinds: [pkg, die, unit]
            tree:
              - unit: U0
                contains:
                  - pkg: P0
            """)
        @test kind_names(KindTable(["socket", "die"])) == [:socket, :die]
    end

    @testset "an unknown kind names itself, the kinds, and that a class is not one" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              kinds: [pkg, die]
              classes: [core]
            tree:
              - core: X0
            """))
        @test mentions(msg, "core", "pkg", "die", "class")
        tree = ChipTree(ChipVocabulary())
        @test mentions(
            errmsg(() -> add_node!(tree, "", :X0, :core)),
            "core",
            "socket",
            "chiplet",
            "cluster",
            "component",
            "block",
            "class",
        )
        @test_throws ArgumentError add_node!(tree, "", :S0, :sokcet)
        @test mentions(
            errmsg(() -> resolve_kind(KindTable(), :sokcet)),
            "sokcet",
            "socket",
            "chiplet",
            "cluster",
            "component",
            "block",
        )
        @test resolve_kind(KindTable(), :chiplet) == NodeKind(:chiplet)
        @test_throws ArgumentError can_contain(KindTable(), NodeKind(:x), NodeKind(:block))
    end

    @testset "kinds clashing with attributes, reserved words or each other all fail" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              kinds: [class, tree]
            """))
        @test mentions(
            msg,
            "`vocabulary.kinds`: the kinds are not consistent:",
            "  - `class` is also an attribute; on a node both are written " *
            "`class: <value>`, so they cannot be told apart",
            "  - `tree` is a reserved structural word; it already means something " *
            "as a section, a setting or a key",
        )
        @test_throws ArgumentError parse_config("""
            vocabulary:
              kinds: [socket, socket]
            """)
        many = errmsg(() -> KindTable([:power_model, :stack, :die, :die]))
        @test mentions(many, "power_model", "stack", "die")
    end

    @testset "the reserved words are the ones the chip document spends on structure" begin
        expected =
            "allow_empty, below, classes, clock_domains, conductivity, contains, " *
            "datum, density, face, from, interface, kind, kinds, layer, matching, " *
            "material, materials, on, overrides, path, power_models, root, " *
            "specific_heat, stack, strict, subdivisions, templates, thickness, " *
            "tree, vocabulary, voltage_domains, warn_conflicts, with"
        @test join(sort!(collect(RESERVED_WORDS)), ", ") == expected
        @test isreserved(:tree)
        @test !isreserved(:chiplet)
    end

    @testset "a node with no children is a leaf whatever its kind" begin
        tree = parse_config(two_sockets).tree
        @test isleaf(resolve_node(tree, "SOCKET_0/HBM_STACK_0"))
        @test isleaf(resolve_node(tree, "SOCKET_0/IOD/PHY_WEST"))
        @test !isleaf(resolve_node(tree, "SOCKET_0/IOD"))
        @test isleaf(CalvanaEngine.Tree.Node(:X, NodeKind(:socket)))
    end

    @testset "a detached node is not a root" begin
        @test !isroot(CalvanaEngine.Tree.Node(:X, NodeKind(:socket)))
    end

    # ------------------------------------------------------------------ names and paths

    @testset "names are unique among siblings but may repeat elsewhere" begin
        tree = parse_config("""
            tree:
              - socket: S0
                contains:
                  - chiplet: CCD_0
              - socket: S1
                contains:
                  - chiplet: CCD_0
            """).tree
        under_s0 = resolve_node(tree, "S0/CCD_0")
        under_s1 = resolve_node(tree, "S1/CCD_0")
        @test under_s0 !== under_s1
        @test path_string(under_s0) == "/S0/CCD_0"
        @test path_string(under_s1) == "/S1/CCD_0"

        msg = errmsg(() -> add_node!(tree, "S0", :CCD_0, :chiplet))
        @test mentions(msg, "/S0", "CCD_0")
        @test length(descendants(tree)) == 4
        @test_throws ArgumentError parse_config("""
            tree:
              - socket: S0
              - socket: S0
            """)
    end

    @testset "a name may not be empty or hold a slash, star, question mark or bracket" begin
        tree = ChipTree(ChipVocabulary())
        @test_throws ArgumentError add_node!(tree, "", Symbol(""), :socket)
        for bad in ("A/B", "A*", "A?", "A[", "A]")
            msg = errmsg(() -> add_node!(tree, "", Symbol(bad), :socket))
            @test mentions(msg, bad)
        end
        @test isempty(descendants(tree))
        @test_throws ArgumentError parse_config("""
            tree:
              - socket: "S*0"
            """)
        @test add_node!(tree, "", Symbol("B.C"), :socket) isa CalvanaEngine.Tree.Node
    end

    @testset "a name written as a bare boolean is refused, and a quoted one is a name" begin
        msg = errmsg(() -> parse_config("""
            tree:
              - socket: true
            """))
        @test occursin("boolean", lowercase(msg))
        tree = parse_config("""
            tree:
              - socket: "true"
              - socket: "NO"
            """).tree
        @test path_strings(descendants(tree)) == ["/true", "/NO"]
    end

    @testset "a relative path resolved against the tree starts from the root" begin
        tree = parse_config(two_sockets).tree
        node = resolve_node(tree, "SOCKET_0/CCD_0")
        @test resolve_node(tree, "/SOCKET_0/CCD_0") === node
        @test resolve_node(tree, NodePath("SOCKET_0/CCD_0")) === node
        @test path_string(node) == "/SOCKET_0/CCD_0"
    end

    @testset "a relative path resolved against a node starts from that node" begin
        tree = parse_config(two_sockets).tree
        chiplet = resolve_node(tree, "SOCKET_0/CCD_0")
        core = resolve_node(chiplet, "CORE_CLUSTER_W/CORE_0")
        @test path_string(core) == "/SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_0"
        @test resolve_node(chiplet, "") === chiplet
        @test tryresolve_node(chiplet, "IOD") === nothing
    end

    @testset "an absolute path ignores the node it is resolved against" begin
        tree = parse_config(two_sockets).tree
        chiplet = resolve_node(tree, "SOCKET_0/CCD_0")
        @test path_string(resolve_node(chiplet, "/SOCKET_0/IOD")) == "/SOCKET_0/IOD"
        @test isroot(resolve_node(chiplet, "/"))
    end

    @testset "a path resolving nowhere names the missing segment and what is there" begin
        tree = parse_config("""
            tree:
              - socket: S0
                contains:
                  - block: ALPHA
                  - block: BETA
            """).tree
        msg = errmsg(() -> resolve_node(tree, "S0/MISSING/DEEPER"))
        @test mentions(msg, "MISSING", "/S0", "ALPHA", "BETA")
        @test tryresolve_node(tree, "S0/MISSING/DEEPER") === nothing
        @test tryresolve_node(tree, "S0/ALPHA") === resolve_node(tree, "/S0/ALPHA")
    end

    @testset "a path is absolute with a leading slash and relative without one" begin
        @test NodePath("A") != NodePath("/A")
        @test NodePath("/A/B").absolute
        @test !NodePath("A/B").absolute
        @test string(NodePath("/A/B")) == "/A/B"
        @test string(NodePath("A/B")) == "A/B"
        @test collect(NodePath("/A/B")) == [:A, :B]
        @test length(NodePath("A/B/C")) == 3
        @test isempty(NodePath("/"))
        @test isempty(NodePath(""))
        @test NodePath(:SOCKET_1, :COMPUTE) == NodePath("SOCKET_1/COMPUTE")
        @test !NodePath(:SOCKET_1).absolute
        @test hash(NodePath("A/B")) == hash(NodePath("A/B"))
    end

    @testset "a path with an empty segment, or a segment holding a slash, is refused" begin
        @test_throws ArgumentError NodePath("A//B")
        @test_throws ArgumentError NodePath("A/")
        @test_throws ArgumentError NodePath(:A, Symbol(""))
        @test_throws ArgumentError NodePath(Symbol("A/B"))
    end

    @testset "a node's path is absolute, and the root's is a bare slash" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        @test NodePath(socket) == NodePath("/SOCKET_1")
        @test NodePath(resolve_node(tree, "")) == NodePath("/")
    end

    @testset "a parent may be named by node, by path or by path string" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :S0, :socket)
        add_node!(tree, socket, :C0, :chiplet)
        add_node!(tree, NodePath("/S0"), :C1, :chiplet)
        add_node!(tree, "S0/C1", :B0, :block)
        @test path_strings(descendants(tree)) == ["/S0", "/S0/C0", "/S0/C1", "/S0/C1/B0"]
        @test_throws ArgumentError add_node!(tree, "S0/NOPE", :B1, :block)
        other = ChipTree(ChipVocabulary())
        @test_throws ArgumentError add_node!(other, socket, :C2, :chiplet)
        @test isempty(descendants(other))
    end

    @testset "a failed add_node! leaves the tree as it was" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, Class, :core)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        add_node!(tree, socket, :B0, :block)
        before = path_strings(descendants(tree))
        @test_throws ArgumentError add_node!(
            tree, socket, :B1, :block; attributes=Dict(:class => Class(:cache))
        )
        @test_throws ArgumentError add_node!(
            tree, socket, :B1, :block; attributes=Dict(:powr_model => PowerModel(:x))
        )
        @test_throws ArgumentError add_node!(tree, socket, :B1, :blok)
        @test_throws ArgumentError add_node!(tree, socket, :B0, :block)
        @test_throws ArgumentError add_node!(tree, socket, Symbol("B*"), :block)
        @test path_strings(descendants(tree)) == before
        @test tryresolve_node(tree, "S0/B1") === nothing
    end

    @testset "attributes given to add_node! land on the new node alone" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, Class, :core)
        declare!(vocabulary, PowerModel, :cmos)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        block = add_node!(
            tree,
            socket,
            :B0,
            :block;
            attributes=Dict(:class => Class(:core), :power_model => PowerModel(:cmos)),
        )
        @test own_attributes(block) ==
            Dict{Symbol,Any}(:class => Class(:core), :power_model => PowerModel(:cmos))
        @test isempty(own_attributes(socket))
        by_string = add_node!(
            tree, socket, :B1, :block; attributes=Dict("class" => Class(:core))
        )
        @test own_attributes(by_string) == Dict{Symbol,Any}(:class => Class(:core))
        # Each key goes through `Symbol`, so a mix of strings and symbols is one key set.
        mixed = Dict{Any,Any}(:class => Class(:core), "power_model" => PowerModel(:cmos))
        @test try
            own_attributes(add_node!(tree, socket, :B2, :block; attributes=mixed)) ==
            Dict{Symbol,Any}(:class => Class(:core), :power_model => PowerModel(:cmos))
        catch
            false
        end
    end

    # ------------------------------------------------------------------ vocabulary

    @testset "names are scoped by type, one name can be two unrelated typed symbols" begin
        vocabulary = ChipVocabulary()
        @test declare!(vocabulary, VoltageDomain, :VC2) == VoltageDomain(:VC2)
        @test !isdeclared(vocabulary, ClockDomain, :VC2)
        @test declare!(vocabulary, ClockDomain, :VC2) == ClockDomain(:VC2)
        @test isdeclared(vocabulary, VoltageDomain(:VC2))
        @test VoltageDomain(:VC2) != ClockDomain(:VC2)
        @test declare!(vocabulary, VoltageDomain, :VC2) == VoltageDomain(:VC2)
        @test declared_symbols(vocabulary, VoltageDomain) == [:VC2]

        both = parse_config("""
            vocabulary:
              voltage_domains: [VC2]
              clock_domains: [VC2]
            tree:
              - socket: S0
                voltage_domain: VC2
                clock_domain: VC2
            """).tree
        socket = resolve_node(both, "S0")
        @test voltage_domain(both, socket) == VoltageDomain(:VC2)
        @test clock_domain(both, socket) == ClockDomain(:VC2)
        @test_throws ArgumentError parse_config("""
            vocabulary:
              voltage_domains: [VC2]
            tree:
              - socket: S0
                clock_domain: VC2
            """)
    end

    @testset "a key taking one typed symbol refuses another, naming both types" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        declare!(vocabulary, ClockDomain, :VC2)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        msg = errmsg(() -> set_attribute!(tree, socket, :voltage_domain, ClockDomain(:VC2)))
        @test mentions(msg, "voltage_domain", "VoltageDomain", "ClockDomain")
        @test isempty(own_attributes(socket))
    end

    @testset "the vocabulary is strict by default and refuses an undeclared name" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        declare!(vocabulary, VoltageDomain, :VC3)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        msg = errmsg(
            () -> set_attribute!(tree, socket, :voltage_domain, VoltageDomain(:VC_2))
        )
        @test mentions(msg, "VoltageDomain", "VC_2", "VC2", "VC3", "/S0")
        @test isempty(own_attributes(socket))
        @test !isdeclared(vocabulary, VoltageDomain, :VC_2)

        doc_msg = errmsg(() -> parse_config("""
            vocabulary:
              power_models: [cmos_7nm, sram_7nm]
            tree:
              - socket: S0
                contains:
                  - block: B0
                    power_model: cmsos
            """))
        @test mentions(doc_msg, "PowerModel", "cmsos", "cmos_7nm", "sram_7nm", "/S0/B0")
        @test_throws ArgumentError parse_config("""
            vocabulary:
              subdivisions: [grid_2x2]
            tree:
              - socket: S0
                subdivision: grid_2x3
            """)
    end

    @testset "a non-strict vocabulary declares a name at first use, warning once" begin
        vocabulary = ChipVocabulary(; strict=false)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        used_first = add_node!(tree, socket, :B0, :block)
        used_again = add_node!(tree, socket, :B1, :block)
        @test_logs (:warn, r"core") set_attribute!(tree, used_first, :class, Class(:core))
        @test isdeclared(vocabulary, Class, :core)
        @test_logs set_attribute!(tree, used_again, :class, Class(:core))
        @test resolved_attribute(used_again, :class) == Class(:core)
    end

    @testset "a non-strict document warns once for each name it declares by using it" begin
        description = @test_logs(
            (:warn, "registering undeclared Class `:core` (non-strict vocabulary)"),
            (:warn, r":VC_MAIN"),
            (:warn, r":VC_SPARE"),
            parse_config(non_strict)
        )
        @test declared_symbols(description.vocabulary, Class) == [:core]
        @test declared_symbols(description.vocabulary, VoltageDomain) ==
            [:VC_MAIN, :VC_SPARE]
    end

    # ------------------------------------------------------------------ attributes

    @testset "the engine owns the attribute keys and the type each value takes" begin
        @test attribute_keys() ==
            [:class, :clock_domain, :power_model, :subdivision, :voltage_domain]
        @test ATTRIBUTE_TYPES[:voltage_domain] == VoltageDomain
        @test ATTRIBUTE_TYPES[:clock_domain] == ClockDomain
        @test ATTRIBUTE_TYPES[:class] == Class
        @test ATTRIBUTE_TYPES[:power_model] == PowerModel
        @test ATTRIBUTE_TYPES[:subdivision] == Subdivision
        @test attribute_type(:power_model) == PowerModel
        @test isattribute(:class)
        @test !isattribute(:powr_model)
        msg = errmsg(() -> attribute_type(:powr_model))
        @test mentions(
            msg,
            "powr_model",
            "class",
            "clock_domain",
            "power_model",
            "subdivision",
            "voltage_domain",
        )
    end

    @testset "a misspelled attribute key is refused, naming every key there is" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              power_models: [cmos_7nm]
            tree:
              - socket: S0
                powr_model: cmos_7nm
            """))
        @test mentions(
            msg,
            "powr_model",
            "class",
            "clock_domain",
            "power_model",
            "subdivision",
            "voltage_domain",
            "declarable",
        )

        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :S0, :socket)
        set_msg = errmsg(() -> set_attribute!(tree, socket, :powr_model, PowerModel(:x)))
        @test mentions(set_msg, "/S0", "powr_model", "power_model")
    end

    @testset "a bare value is read as the typed symbol its key takes" begin
        tree = parse_config("""
            vocabulary:
              voltage_domains: [VC2]
              clock_domains: [CD1]
              classes: [core]
              power_models: [cmos_7nm]
              subdivisions: [grid_2x2]
            tree:
              - socket: S0
                voltage_domain: VC2
                clock_domain: CD1
                class: core
                power_model: cmos_7nm
                subdivision: grid_2x2
            """).tree
        @test own_attributes(resolve_node(tree, "S0")) == Dict{Symbol,Any}(
            :voltage_domain => VoltageDomain(:VC2),
            :clock_domain => ClockDomain(:CD1),
            :class => Class(:core),
            :power_model => PowerModel(:cmos_7nm),
            :subdivision => Subdivision(:grid_2x2),
        )
    end

    @testset "an attribute value that is not a plain name is refused, naming the key" begin
        number = errmsg(() -> parse_config("""
            vocabulary:
              subdivisions: [grid_2x2]
            tree:
              - socket: S0
                subdivision: 4
            """))
        @test mentions(number, "subdivision", "name")
        list = errmsg(() -> parse_config("""
            vocabulary:
              classes: [core, cache]
            tree:
              - socket: S0
                class: [core, cache]
            """))
        @test mentions(list, "class", "name")
        # A number stays a number, even where the same digits are a declared name.
        @test_throws ArgumentError parse_config("""
            vocabulary:
              subdivisions: ["4"]
            tree:
              - socket: S0
                subdivision: 4
            """)
    end

    @testset "every attribute inherits from the nearest ancestor that sets it" begin
        tree = parse_config(two_sockets).tree
        l3 = resolve_node(tree, "SOCKET_0/CCD_0/CORE_CLUSTER_W/L3_SLICE_0")
        core = resolve_node(tree, "SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_0")
        fabric = resolve_node(tree, "SOCKET_0/IOD/UNCORE/FABRIC")
        @test resolved_attribute(core, :power_model) == PowerModel(:cmos_7nm)
        @test resolved_attribute(l3, :power_model) == PowerModel(:sram_7nm)
        @test resolved_attribute(fabric, :power_model) == PowerModel(:cmos_12nm)
        @test hasattribute(core, :power_model)
        @test !haskey(own_attributes(core), :power_model)
        @test own_attributes(core) == Dict{Symbol,Any}(
            :class => Class(:core), :subdivision => Subdivision(:grid_2x2)
        )
    end

    @testset "an attribute set nowhere above a node throws, naming path and key" begin
        tree = parse_config("""
            tree:
              - socket: S0
                contains:
                  - block: B0
            """).tree
        block = resolve_node(tree, "S0/B0")
        @test mentions(errmsg(() -> resolved_attribute(block, :class)), "/S0/B0", "class")
        @test resolved_attribute(block, :class, :fallback) === :fallback
        @test resolved_attribute(block, :class, nothing) === nothing
        @test !hasattribute(block, :class)
    end

    @testset "own attributes are a copy of what is set on the node itself" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, Class, :core)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket; attributes=Dict(:class => Class(:core)))
        block = add_node!(tree, socket, :B0, :block)
        @test isempty(own_attributes(block))
        returned = own_attributes(socket)
        returned[:class] = Class(:other)
        delete!(returned, :class)
        @test own_attributes(socket) == Dict{Symbol,Any}(:class => Class(:core))
    end

    @testset "setting an attribute replaces the own value and overrides it below" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, PowerModel, :cmos)
        declare!(vocabulary, PowerModel, :sram)
        tree = ChipTree(vocabulary)
        socket = add_node!(
            tree, "", :S0, :socket; attributes=Dict(:power_model => PowerModel(:cmos))
        )
        chiplet = add_node!(tree, socket, :C0, :chiplet)
        block = add_node!(tree, chiplet, :B0, :block)
        @test set_attribute!(tree, "S0/C0", :power_model, PowerModel(:sram)) ==
            PowerModel(:sram)
        @test resolved_attribute(block, :power_model) == PowerModel(:sram)
        @test resolved_attribute(socket, :power_model) == PowerModel(:cmos)
        set_attribute!(tree, NodePath("/S0"), :power_model, PowerModel(:sram))
        @test own_attributes(socket) == Dict{Symbol,Any}(:power_model => PowerModel(:sram))
    end

    # ------------------------------------------------------------------ selection

    @testset "star takes exactly one segment and double star zero or more" begin
        tree = ChipTree(ChipVocabulary())
        add_node!(tree, "", :A, :socket)
        add_node!(tree, "A", :B, :chiplet)
        add_node!(tree, "A/B", :C, :cluster)
        add_node!(tree, "A/B/C", :D, :component)
        add_node!(tree, "A/B", :X, :cluster)
        add_node!(tree, "A/B/X", :C, :component)
        add_node!(tree, "A", :C, :chiplet)
        add_node!(tree, "", :Z, :socket)
        columns = ["/A", "/A/B", "/A/B/C", "/A/B/X/C", "/A/C", "/A/B/C/D", "/Z"]
        table = [
            "A" => "yes · · · · · ·",
            "A/*" => "· yes · · yes · ·",
            "A/**" => "yes yes yes yes yes yes ·",
            "A/*/C" => "· · yes · · · ·",
            "A/**/C" => "· · yes yes yes · ·",
            "**/C" => "· · yes yes yes · ·",
            "A/*/*" => "· · yes · · · ·",
            "**" => "yes yes yes yes yes yes yes",
        ]
        # The node A/B/X is not a column, but A/B/X/C needs it; only these reach it.
        reaches_x = Set(["A/**", "A/*/*", "**"])
        for (pattern, row) in table
            expected = Set(columns[split(row) .== "yes"])
            pattern in reaches_x && push!(expected, "/A/B/X")
            @test Set(selected(tree, pattern)) == expected
        end
        @test selected(tree, "**") ==
            ["/A", "/A/B", "/A/B/C", "/A/B/C/D", "/A/B/X", "/A/B/X/C", "/A/C", "/Z"]
    end

    @testset "double star matches the root too, but the root is never selected" begin
        tree = parse_config(two_sockets).tree
        @test select(tree, "**") == descendants(tree)
        @test !any(isroot, select(tree, "**"))
    end

    @testset "a leading slash on a pattern changes nothing" begin
        tree = parse_config(two_sockets).tree
        @test selected(tree, "/SOCKET_0/*") == selected(tree, "SOCKET_0/*")
        @test selected(tree, "SOCKET_0/*") ==
            ["/SOCKET_0/CCD_0", "/SOCKET_0/IOD", "/SOCKET_0/HBM_STACK_0"]
        @test Selection("/SOCKET_1/**") == Selection("SOCKET_1/**")
    end

    @testset "a subtree pattern includes the node it starts from" begin
        tree = parse_config(two_sockets).tree
        @test first(selected(tree, "SOCKET_1/**")) == "/SOCKET_1"
        @test selected(tree, "SOCKET_1/**") ==
            ["/SOCKET_1", "/SOCKET_1/CCD_0", "/SOCKET_1/CCD_0/CORE_0"]
        @test selected(tree, Selection("SOCKET_1/**"; kind=:block)) ==
            ["/SOCKET_1/CCD_0/CORE_0"]
        @test selected(tree, "**/HBM_STACK_0") == ["/SOCKET_0/HBM_STACK_0"]
        @test selected(tree, "SOCKET_0/*/UNCORE") == ["/SOCKET_0/IOD/UNCORE"]
    end

    @testset "globs inside a segment follow the shell's rules" begin
        tree = ChipTree(ChipVocabulary())
        add_node!(tree, "", :S0, :socket)
        names = [
            :CORE_0,
            :CORE_1,
            :CORE_,
            :CORE,
            :PHY_1,
            :PHY_10,
            :L1,
            :L2,
            :L4,
            :LX,
            Symbol("B.C"),
            :BXC,
        ]
        for name in names
            add_node!(tree, "S0", name, :block)
        end
        @test selected(tree, "S0/CORE_*") == ["/S0/CORE_0", "/S0/CORE_1", "/S0/CORE_"]
        @test selected(tree, "S0/PHY_?") == ["/S0/PHY_1"]
        @test selected(tree, "S0/L[123]") == ["/S0/L1", "/S0/L2"]
        @test selected(tree, "S0/L[!0-9]") == ["/S0/LX"]
    end

    @testset "anything that is not a glob is literal, regex characters included" begin
        tree = ChipTree(ChipVocabulary())
        add_node!(tree, "", :S0, :socket)
        add_node!(tree, "S0", Symbol("B.C"), :block)
        add_node!(tree, "S0", :BXC, :block)
        @test selected(tree, "S0/B.C") == ["/S0/B.C"]
    end

    @testset "an unclosed bracket or an empty pattern is an error" begin
        msg = errmsg(() -> Selection("S0/L[12"))
        @test mentions(msg, "S0/L[12")
        @test_throws ArgumentError Selection("")
        tree = ChipTree(ChipVocabulary())
        add_node!(tree, "", :S0, :socket)
        @test_throws ArgumentError select(tree, "S0/L[12")
    end

    @testset "every condition must hold, and inherited attribute values count" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, Class, :core)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(tree, "S0", :K0, :component; attributes=Dict(:class => Class(:core)))
        add_node!(tree, "S0/K0", :B0, :block)
        add_node!(tree, "S0", :B1, :block)
        @test selected(tree, Selection("**"; attributes=Dict(:class => :core))) ==
            ["/S0/K0", "/S0/K0/B0"]
        @test selected(
            tree, Selection("**"; kind=:block, attributes=Dict(:class => :core))
        ) == ["/S0/K0/B0"]
        @test selected(tree, Selection("**"; kind=NodeKind(:block))) ==
            ["/S0/K0/B0", "/S0/B1"]
    end

    @testset "a node with no class matches no condition on one" begin
        tree = parse_config("""
            vocabulary:
              classes: [core]
            tree:
              - socket: S0
                contains:
                  - block: B0
            """).tree
        @test isempty(
            select(
                tree, Selection("**"; attributes=Dict(:class => :core)); allow_empty=true
            ),
        )
    end

    @testset "attribute conditions convert a name to the typed symbol the key takes" begin
        typed_form = Selection("**"; attributes=Dict(:class => Class(:core)))
        @test Selection("**"; attributes=Dict(:class => :core)) == typed_form
        @test Selection("**"; attributes=Dict(:class => "core")) == typed_form
        @test_throws ArgumentError Selection("**"; attributes=Dict(:clas => :core))
        @test_throws ArgumentError Selection(
            "**"; attributes=Dict(:class => VoltageDomain(:core))
        )
    end

    @testset "a misspelled kind or undeclared name selects nothing, not an error" begin
        tree = parse_config(two_sockets).tree
        misspelled = Selection("**"; kind=:blok)
        @test isempty(select(tree, misspelled; allow_empty=true))
        undeclared = Selection("**"; attributes=Dict(:class => :gpu))
        @test isempty(select(tree, undeclared; allow_empty=true))
    end

    @testset "selections joined with a bar select a node either matches, in pre-order" begin
        tree = parse_config(two_sockets).tree
        either = Selection("SOCKET_1/*") | Selection("**/HBM_STACK_0")
        @test selected(tree, either) == ["/SOCKET_0/HBM_STACK_0", "/SOCKET_1/CCD_0"]
        overlap = Selection("SOCKET_1/**") | Selection("SOCKET_1/CCD_0")
        @test selected(tree, overlap) ==
            ["/SOCKET_1", "/SOCKET_1/CCD_0", "/SOCKET_1/CCD_0/CORE_0"]
        @test matches(either, resolve_node(tree, "SOCKET_1/CCD_0"))
        @test !matches(either, resolve_node(tree, "SOCKET_1"))
    end

    @testset "a selection matching nothing throws, describing it and how to allow it" begin
        tree = parse_config(two_sockets).tree
        msg = errmsg(() -> select(tree, Selection("SOCKET_1/*"; kind=:component)))
        @test mentions(msg, "SOCKET_1/*", "component", "allow_empty")
        @test select(tree, Selection("SOCKET_1/*"; kind=:component); allow_empty=true) ==
            CalvanaEngine.Tree.Node[]
    end

    @testset "a selection comes apart into the keyword form's arguments and back" begin
        @test only(parts(Selection("/A/**"; kind=:block))) ==
            (pattern="A/**", kind=:block, attributes=Dict{Symbol,Any}())
        either =
            Selection("A/*"; attributes=Dict(:class => :core)) |
            Selection("**/B"; kind=:chiplet)
        pieces = parts(either)
        @test length(pieces) == 2
        @test pieces[1].pattern == "A/*"
        @test pieces[1].attributes == Dict{Symbol,Any}(:class => Class(:core))
        rebuilt = reduce(
            |, [Selection(p.pattern; kind=p.kind, attributes=p.attributes) for p in pieces]
        )
        @test rebuilt == either
    end

    # ------------------------------------------------------------------ domains

    @testset "a domain attribute puts a node and its whole subtree in the domain" begin
        tree = parse_config(domains_by_attribute).tree
        expected = [
            "/SOCKET_0" => nothing,
            "/SOCKET_0/CCD_0" => nothing,
            "/SOCKET_0/CCD_0/CORE_0" => :VC_CORE,
            "/SOCKET_0/CCD_0/CORE_1" => :VC_CORE,
            "/SOCKET_0/CCD_0/L3_SLICE_0" => :VC_SOC,
            "/SOCKET_0/IOD" => :VC_SOC,
            "/SOCKET_0/IOD/PHY_WEST" => :VC_SOC,
            "/SOCKET_0/IOD/PHY_EAST" => :VC_SOC,
            "/SOCKET_1" => nothing,
            "/SOCKET_1/CCD_0" => nothing,
            "/SOCKET_1/CCD_0/CORE_0" => :VC_CORE,
        ]
        @test path_strings(descendants(tree)) == first.(expected)
        for (path, domain) in expected
            @test voltage_domain(tree, path) == typed(VoltageDomain, domain)
        end
    end

    @testset "a node in no domain gets nothing, not an error" begin
        tree = parse_config("""
            tree:
              - socket: S0
            """).tree
        @test voltage_domain(tree, "S0") === nothing
        @test clock_domain(tree, "S0") === nothing
        @test domain_of(tree, VoltageDomain, "S0") === nothing
    end

    @testset "a domain is asked of a node, a path or a path string alike" begin
        tree = parse_config(domains_by_attribute).tree
        node = resolve_node(tree, "SOCKET_0/IOD/PHY_WEST")
        @test domain_of(tree, VoltageDomain, node) == VoltageDomain(:VC_SOC)
        @test domain_of(tree, VoltageDomain, NodePath("/SOCKET_0/IOD/PHY_WEST")) ==
            VoltageDomain(:VC_SOC)
        @test domain_of(tree, VoltageDomain, "SOCKET_0/IOD/PHY_WEST") ==
            VoltageDomain(:VC_SOC)
        @test_throws ArgumentError domain_of(tree, Class, node)
    end

    @testset "membership puts the nodes a selection matches in the domain" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        add_node!(tree, socket, :CORE_0, :block)
        definition = define_domain!(
            tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block)
        )
        @test definition isa CalvanaEngine.Tree.DomainDefinition
        @test voltage_domain(tree, "SOCKET_1/CORE_0") == VoltageDomain(:VC2)
        @test voltage_domain(tree, "SOCKET_1") === nothing
        @test path_strings(domain_members(tree, VoltageDomain, :VC2)) ==
            ["/SOCKET_1/CORE_0"]
    end

    @testset "nodes added after a domain is defined join it" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, ClockDomain, :CD1)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        add_node!(tree, socket, :B0, :block)
        define_domain!(tree, ClockDomain, :CD1, "S0/*")
        add_node!(tree, socket, :B1, :block)
        @test path_strings(domain_members(tree, ClockDomain, :CD1)) == ["/S0/B0", "/S0/B1"]
        @test clock_domain(tree, "S0/B1") == ClockDomain(:CD1)
    end

    @testset "defining a domain again replaces the earlier definition" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :S0, :socket)
        add_node!(tree, socket, :B0, :block)
        add_node!(tree, socket, :B1, :block)
        define_domain!(tree, VoltageDomain, :VC2, "S0/B0")
        define_domain!(tree, VoltageDomain, :VC2, "S0/B1")
        @test path_strings(domain_members(tree, VoltageDomain, :VC2)) == ["/S0/B1"]
        @test voltage_domain(tree, "S0/B0") === nothing
    end

    @testset "defining a domain checks name and type, storing nothing on failure" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        define_domain!(tree, VoltageDomain, :VC2, "S0")
        @test_throws ArgumentError define_domain!(tree, VoltageDomain, :VC9, "S0")
        @test mentions(errmsg(() -> domain_members(tree, VoltageDomain, :VC9)), "VC2")
        @test mentions(
            errmsg(() -> define_domain!(tree, Class, :VC2, "S0")),
            "VoltageDomain",
            "ClockDomain",
        )
        @test mentions(
            errmsg(() -> domain_members(tree, Class, :VC2)), "VoltageDomain", "ClockDomain"
        )
        @test validate_tree(tree) === tree

        loose = ChipTree(ChipVocabulary(; strict=false))
        add_node!(loose, "", :S0, :socket)
        @test_logs (:warn, r"VC9") define_domain!(loose, VoltageDomain, :VC9, "S0")
        @test isdeclared(ChipDescription(loose).vocabulary, VoltageDomain, :VC9)
    end

    @testset "a domain whose selection matches nothing is an error unless allowed" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :EMPTY)
        declare!(vocabulary, VoltageDomain, :SPARE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        define_domain!(tree, VoltageDomain, :SPARE, "S0/FUTURE/**"; allow_empty=true)
        @test isempty(domain_members(tree, VoltageDomain, :SPARE))
        @test validate_tree(tree) === tree
        define_domain!(tree, VoltageDomain, :EMPTY, "S0/FUTURE/**")
        @test mentions(errmsg(() -> domain_members(tree, VoltageDomain, :EMPTY)), "EMPTY")
        @test_throws ArgumentError validate_tree(tree)

        msg = errmsg(() -> parse_config("""
            vocabulary:
              voltage_domains: [VC_X]
            tree:
              - socket: S0
            voltage_domains:
              VC_X:
                matching:
                  - path: "S0/NOPE"
            """))
        @test mentions(msg, "S0/NOPE", "allow_empty")
    end

    @testset "voltage domains are checked before clock domains, each in name order" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VOLT_Z)
        declare!(vocabulary, VoltageDomain, :VOLT_Y)
        declare!(vocabulary, ClockDomain, :CLK_A)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        define_domain!(tree, ClockDomain, :CLK_A, "S0/NOPE")
        define_domain!(tree, VoltageDomain, :VOLT_Z, "S0/NOPE")
        define_domain!(tree, VoltageDomain, :VOLT_Y, "S0/NOPE")
        msg = errmsg(() -> validate_tree(tree))
        @test occursin("VOLT_Y", msg)
        @test !occursin("VOLT_Z", msg)
        @test !occursin("CLK_A", msg)
    end

    @testset "the tree's attribute beats membership, which only fills in" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        declare!(vocabulary, VoltageDomain, :VC3)
        tree = ChipTree(vocabulary)
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        core = add_node!(tree, socket, :CORE_0, :block)
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        @test voltage_domain(tree, core) == VoltageDomain(:VC2)
        set_attribute!(tree, core, :voltage_domain, VoltageDomain(:VC3))
        @test voltage_domain(tree, core) == VoltageDomain(:VC3)
        @test path_strings(domain_members(tree, VoltageDomain, :VC2)) ==
            ["/SOCKET_1/CORE_0"]
    end

    @testset "an inherited attribute also beats membership" begin
        vocabulary = ChipVocabulary(; warn_conflicts=false)
        declare!(vocabulary, VoltageDomain, :HIGH)
        declare!(vocabulary, VoltageDomain, :RULE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :C0,
            :chiplet;
            attributes=Dict(:voltage_domain => VoltageDomain(:HIGH)),
        )
        add_node!(tree, "S0/C0", :B0, :block)
        define_domain!(tree, VoltageDomain, :RULE, Selection("**"; kind=:block))
        @test voltage_domain(tree, "S0/C0/B0") == VoltageDomain(:HIGH)
    end

    @testset "a node claimed by two definitions of one domain type is an error" begin
        msg = errmsg(() -> parse_config(claimed_twice))
        @test msg ==
            "`/S0/CORE_0` is claimed by 2 VoltageDomain selections " *
              "(`:VC_A` by `S0/** where kind == block`, `:VC_B` by " *
              "`** where class == :core`); a node belongs to at most one. Narrow a " *
              "selection, or set the `voltage_domain` attribute on the node " *
              "to override."

        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC_A)
        declare!(vocabulary, VoltageDomain, :VC_B)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(tree, "S0", :CORE_0, :block)
        define_domain!(tree, VoltageDomain, :VC_A, "S0/**")
        define_domain!(tree, VoltageDomain, :VC_B, "**")
        @test mentions(
            errmsg(() -> voltage_domain(tree, "S0/CORE_0")), "/S0/CORE_0", "VC_A", "VC_B"
        )
        @test_throws ArgumentError validate_tree(tree)
    end

    @testset "an attribute settles a node claimed by two definitions" begin
        vocabulary = ChipVocabulary()
        for name in (:VC_A, :VC_B, :VC_C)
            declare!(vocabulary, VoltageDomain, name)
        end
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :CORE_0,
            :block;
            attributes=Dict(:voltage_domain => VoltageDomain(:VC_C)),
        )
        define_domain!(tree, VoltageDomain, :VC_A, "S0/*")
        define_domain!(tree, VoltageDomain, :VC_B, "**/CORE_0")
        @test voltage_domain(tree, "S0/CORE_0") == VoltageDomain(:VC_C)
        # Only the node disagrees, and it is warned about once for its one domain type.
        @test_logs (:warn, r"/S0/CORE_0") validate_tree(tree)
    end

    @testset "a disagreement warns once per node and domain type on every run" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC_ATTR)
        declare!(vocabulary, VoltageDomain, :VC_RULE)
        declare!(vocabulary, ClockDomain, :CK_ATTR)
        declare!(vocabulary, ClockDomain, :CK_RULE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :CORE_0,
            :block;
            attributes=Dict(
                :voltage_domain => VoltageDomain(:VC_ATTR),
                :clock_domain => ClockDomain(:CK_ATTR),
            ),
        )
        define_domain!(tree, VoltageDomain, :VC_RULE, "S0/*")
        define_domain!(tree, ClockDomain, :CK_RULE, "S0/*")
        voltage = r"(?s)(?=.*/S0/CORE_0)(?=.*VC_ATTR)(?=.*VC_RULE)(?=.*warn_conflicts)"
        clock = r"(?s)(?=.*/S0/CORE_0)(?=.*CK_ATTR)(?=.*CK_RULE)(?=.*warn_conflicts)"
        for _ in 1:2
            logger = Test.TestLogger()
            with_logger(() -> validate_tree(tree), logger)
            logs = logger.logs
            @test length(logs) == 2
            @test all(log -> log.level == Logging.Warn, logs)
            @test count(log -> occursin(voltage, string(log.message)), logs) == 1
            @test count(log -> occursin(clock, string(log.message)), logs) == 1
        end
    end

    @testset "an attribute high in the tree is warned about at each node it overrules" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :HIGH)
        declare!(vocabulary, VoltageDomain, :RULE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :C0,
            :chiplet;
            attributes=Dict(:voltage_domain => VoltageDomain(:HIGH)),
        )
        add_node!(tree, "S0/C0", :B0, :block)
        add_node!(tree, "S0/C0", :B1, :block)
        define_domain!(tree, VoltageDomain, :RULE, Selection("S0/**"; kind=:block))
        @test_logs (:warn, r"/S0/C0/B0") (:warn, r"/S0/C0/B1") validate_tree(tree)
    end

    @testset "no warning where the attribute and membership agree" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC2)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree, "S0", :B0, :block; attributes=Dict(:voltage_domain => VoltageDomain(:VC2))
        )
        define_domain!(tree, VoltageDomain, :VC2, "S0/*")
        @test_logs validate_tree(tree)
        @test_logs parse_config(two_sockets)
    end

    @testset "a query never warns, even about a disagreement" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC_ATTR)
        declare!(vocabulary, VoltageDomain, :VC_RULE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :B0,
            :block;
            attributes=Dict(:voltage_domain => VoltageDomain(:VC_ATTR)),
        )
        define_domain!(tree, VoltageDomain, :VC_RULE, "S0/*")
        @test (@test_logs voltage_domain(tree, "S0/B0")) == VoltageDomain(:VC_ATTR)
        @test (@test_logs domain_of(tree, VoltageDomain, "S0/B0")) ==
            VoltageDomain(:VC_ATTR)
    end

    @testset "a vocabulary built without conflict warnings silences them" begin
        vocabulary = ChipVocabulary(; warn_conflicts=false)
        declare!(vocabulary, VoltageDomain, :VC_ATTR)
        declare!(vocabulary, VoltageDomain, :VC_RULE)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(
            tree,
            "S0",
            :B0,
            :block;
            attributes=Dict(:voltage_domain => VoltageDomain(:VC_ATTR)),
        )
        define_domain!(tree, VoltageDomain, :VC_RULE, "S0/*")
        @test_logs validate_tree(tree)
    end

    @testset "conflict warnings follow the document, and the caller overrides it" begin
        conflicting(flag) = """
            vocabulary:
              warn_conflicts: $flag
              voltage_domains: [VC_ATTR, VC_RULE]
            tree:
              - socket: S0
                contains:
                  - block: B0
                    voltage_domain: VC_ATTR
            voltage_domains:
              VC_RULE:
                - path: "S0/*"
            """
        @test_logs (:warn, r"/S0/B0") parse_config(conflicting(true))
        @test_logs parse_config(conflicting(false))
        @test_logs parse_config(conflicting(true); warn_conflicts=false)
        @test_logs (:warn, r"/S0/B0") parse_config(conflicting(false); warn_conflicts=true)
        mktempdir() do dir
            path = joinpath(dir, "chip.yaml")
            write(path, conflicting(true))
            @test_logs load_config(path; warn_conflicts=false)
            @test_logs (:warn, r"/S0/B0") load_config(path)
        end
    end

    @testset "a node above the leaves reports the domain it carries or inherits" begin
        tree = parse_config(domains_by_attribute).tree
        @test voltage_domain(tree, "SOCKET_0/IOD") == VoltageDomain(:VC_SOC)
        # Every leaf under CCD_0 is in a domain, but CCD_0 itself is in none.
        @test voltage_domain(tree, "SOCKET_0/CCD_0") === nothing
    end

    @testset "a domain is read from its matching list or from a bare list alike" begin
        full = parse_config("""
            vocabulary:
              voltage_domains: [VC_SOC]
            tree:
              - socket: SOCKET_0
                contains:
                  - chiplet: IOD
                    contains:
                      - block: PHY
            voltage_domains:
              VC_SOC:
                allow_empty: false
                matching:
                  - path: "SOCKET_0/IOD/**"
                    kind: block
            """)
        bare = parse_config("""
            vocabulary:
              voltage_domains: [VC_SOC]
            tree:
              - socket: SOCKET_0
                contains:
                  - chiplet: IOD
                    contains:
                      - block: PHY
            voltage_domains:
              VC_SOC:
                - path: "SOCKET_0/IOD/**"
                  kind: block
            """)
        @test full == bare
        @test path_strings(domain_members(bare.tree, VoltageDomain, :VC_SOC)) ==
            ["/SOCKET_0/IOD/PHY"]
    end

    @testset "a node meeting every condition of any one entry is a member" begin
        tree = parse_config(two_sockets).tree
        @test path_strings(domain_members(tree, VoltageDomain, :VC_SOC)) == [
            "/SOCKET_0/CCD_0/CORE_CLUSTER_W/L3_SLICE_0",
            "/SOCKET_0/IOD/PHY_WEST",
            "/SOCKET_0/IOD/PHY_EAST",
            "/SOCKET_0/IOD/UNCORE/FABRIC",
        ]
    end

    @testset "a domain entry with no path names the domain being defined" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              voltage_domains: [VC_NOPATH]
            tree:
              - socket: S0
                contains:
                  - block: B0
            voltage_domains:
              VC_NOPATH:
                matching:
                  - kind: block
            """))
        @test mentions(msg, "VC_NOPATH")
    end

    @testset "an unknown key in a domain names it and the keys there are" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              voltage_domains: [VC2]
            tree:
              - socket: S0
            voltage_domains:
              VC2:
                allow_emtpy: true
                matching:
                  - path: "S0/NOPE"
            """))
        @test mentions(msg, "allow_emtpy", "allow_empty", "matching")
    end

    @testset "a domain section naming an undeclared domain is refused when strict" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              voltage_domains: [VC2]
            tree:
              - socket: S0
            voltage_domains:
              VC_X:
                - path: "S0"
            """))
        @test mentions(msg, "VoltageDomain", "VC_X", "VC2")
    end

    # ------------------------------------------------------------------ classes

    @testset "a class is a tag to select on and never part of a path" begin
        tree = parse_config(two_sockets).tree
        cores = select(tree, Selection("**"; kind=:block, attributes=Dict(:class => :core)))
        @test path_strings(cores) == [
            "/SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_0",
            "/SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_1",
            "/SOCKET_0/CCD_0/CORE_CLUSTER_E/CORE_2",
            "/SOCKET_0/CCD_0/CORE_CLUSTER_E/CORE_3",
            "/SOCKET_1/CCD_0/CORE_0",
        ]
        @test tryresolve_node(tree, "SOCKET_1/CCD_0/core/CORE_0") === nothing
        @test isempty(select(tree, "**/core"; allow_empty=true))
    end

    # ------------------------------------------------------------------ the chip document

    @testset "an empty document reads as no nodes, default kinds and nothing declared" begin
        description = parse_config("")
        @test isempty(descendants(description.tree))
        for T in (VoltageDomain, ClockDomain, Class, PowerModel, Subdivision)
            @test isempty(declared_symbols(description.vocabulary, T))
        end
        @test occursin(
            "kinds: [socket, chiplet, cluster, component, block]", emit_config(description)
        )
    end

    @testset "sections may come in any order and a missing one is empty" begin
        ordered = parse_config("""
            vocabulary:
              classes: [core]
            tree:
              - socket: S0
                class: core
            """)
        reversed = parse_config("""
            tree:
              - socket: S0
                class: core
            vocabulary:
              classes: [core]
            """)
        @test ordered == reversed
    end

    @testset "strictness and conflict warnings are on unless turned off" begin
        output = emit_config(parse_config("tree: []"))
        @test occursin("strict: true", output)
        @test occursin("warn_conflicts: true", output)
        @test_throws ArgumentError parse_config("""
            tree:
              - socket: S0
                class: core
            """)
    end

    @testset "an unknown section names every section there is" begin
        msg = errmsg(() -> parse_config("""
            tre:
              - socket: S0
            """))
        @test mentions(
            msg,
            "tre",
            "vocabulary",
            "materials",
            "stack",
            "voltage_domains",
            "clock_domains",
            "tree",
            "overrides",
        )
    end

    @testset "the vocabulary has no attributes key, and names the keys it has" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              attributes: [speed]
            """))
        @test mentions(
            msg,
            "attributes",
            "strict",
            "warn_conflicts",
            "kinds",
            "voltage_domains",
            "clock_domains",
            "classes",
            "power_models",
            "subdivisions",
        )
    end

    @testset "a document that is not a mapping of sections is refused" begin
        @test_throws ArgumentError parse_config("""
            - socket: S0
            """)
    end

    @testset "a key written twice, or one overriding a merged key, is refused" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              classes: [core]
            vocabulary:
              classes: [cache]
            """))
        @test mentions(msg, "vocabulary")
        @test_throws ArgumentError parse_config("""
            tree:
              - socket: S0
                contains:
                  - &unit
                    block: B0
                  - <<: *unit
                    block: B1
            """)
    end

    @testset "an override sets an attribute on the node it names" begin
        tree = parse_config(attribute_and_membership).tree
        @test own_attributes(resolve_node(tree, "SOCKET_0/CCD_0/CORE_1")) ==
            Dict{Symbol,Any}(
            :class => Class(:core), :clock_domain => ClockDomain(:CLK_TEST)
        )
        @test clock_domain(tree, "SOCKET_0/CCD_0/CORE_1") == ClockDomain(:CLK_TEST)
        @test clock_domain(tree, "SOCKET_0/CCD_0/CORE_0") == ClockDomain(:CLK_MAIN)
    end

    @testset "an override naming no node says so, and how far it resolved" begin
        msg = errmsg(() -> parse_config("""
            vocabulary:
              classes: [core]
            tree:
              - socket: S0
                contains:
                  - block: B0
            overrides:
              /S0/B9: {class: core}
            """))
        @test mentions(msg, "override", "/S0", "B9")
    end

    @testset "reading a file behaves as reading its text" begin
        mktempdir() do dir
            path = joinpath(dir, "chip.yaml")
            write(path, attribute_and_membership)
            @test load_config(path) == parse_config(attribute_and_membership)
            @test_throws SystemError load_config(joinpath(dir, "missing.yaml"))
        end
    end

    @testset "a description must hold the very vocabulary its tree was built against" begin
        vocabulary = ChipVocabulary()
        tree = ChipTree(vocabulary)
        msg = errmsg(() -> ChipDescription(ChipVocabulary(), tree, ChipStack()))
        @test msg ==
            "the tree is built against another vocabulary object; build it " *
              "against this one, or leave the vocabulary out to take the tree's"
        @test ChipDescription(vocabulary, tree, ChipStack()) == ChipDescription(tree)
    end

    @testset "a tree built in Julia equals the same tree read from a document" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, PowerModel, :cmos_7nm)
        tree = ChipTree(vocabulary)
        socket = add_node!(
            tree,
            "",
            :SOCKET_0,
            :socket;
            attributes=Dict(:power_model => PowerModel(:cmos_7nm)),
        )
        add_node!(tree, socket, :CCD_0, :chiplet)
        from_document = parse_config("""
            vocabulary:
              power_models: [cmos_7nm]
            tree:
              - socket: SOCKET_0
                power_model: cmos_7nm
                contains:
                  - chiplet: CCD_0
            """)
        @test ChipDescription(tree) == from_document
        @test parse_config(emit_config(ChipDescription(tree))) == ChipDescription(tree)
    end

    # ------------------------------------------------------------------ writing back

    @testset "the writer gives a small chip in its canonical form, exactly" begin
        description = parse_config("""
            vocabulary:
              power_models: [cmos, sram]
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
            tree:
              - socket: S0
                power_model: cmos
                contains:
                  - block: B0
            overrides:
              /S0/B0: {power_model: sram}
            """)
        expected = """
            vocabulary:
              strict: true
              warn_conflicts: true
              kinds: [socket, chiplet, cluster, component, block]
              voltage_domains: []
              clock_domains: []
              classes: []
              power_models: [cmos, sram]
              subdivisions: []
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
            voltage_domains:
              {}
            clock_domains:
              {}
            tree:
              - socket: S0
                power_model: cmos
                contains:
                  - block: B0
                    power_model: sram
            overrides:
              {}
            """
        @test rstrip(emit_config(description)) == rstrip(expected)
    end

    @testset "every section is written, empty ones included, in a fixed order" begin
        output = emit_config(parse_config(""))
        sections = [
            "vocabulary",
            "materials",
            "stack",
            "voltage_domains",
            "clock_domains",
            "tree",
            "overrides",
        ]
        positions = [findfirst(Regex("^$section:", "m"), output) for section in sections]
        @test all(!isnothing, positions)
        if all(!isnothing, positions)
            @test issorted(first.(positions))
        end
        @test occursin(r"tree:\s*\[\]", output)
        @test occursin(r"overrides:\s*\{\}", output)
        @test occursin(r"voltage_domains:\s*\{\}", output)
        @test occursin(r"clock_domains:\s*\{\}", output)
    end

    @testset "the writer writes every declared name, sorted" begin
        output = emit_config(parse_config("""
            vocabulary:
              classes: [zeta, alpha]
              power_models: [unused]
            """))
        @test occursin("classes: [alpha, zeta]", output)
        @test occursin("power_models: [unused]", output)
    end

    @testset "only own attributes are written, sorted by key" begin
        output = emit_config(parse_config("""
            vocabulary:
              voltage_domains: [VA]
              classes: [core]
              power_models: [pm]
            tree:
              - socket: S0
                power_model: pm
                contains:
                  - block: B0
                    voltage_domain: VA
                    power_model: pm
                    class: core
                  - block: B1
            """))
        @test occursin(
            "      - block: B0\n        class: core\n        power_model: pm\n" *
            "        voltage_domain: VA\n",
            output,
        )
        @test count("power_model: pm", output) == 2
        @test occursin(r"      - block: B1\n(?!        power_model)", output)
    end

    @testset "the writer keeps children in authored order and sorts domains by name" begin
        output = emit_config(parse_config("""
            vocabulary:
              voltage_domains: [VC_B, VC_A]
            tree:
              - socket: S0
                contains:
                  - block: ZED
                  - block: ALPHA
                  - block: MID
            voltage_domains:
              VC_B:
                - path: "S0/ZED"
              VC_A:
                - path: "S0/ALPHA"
            """))
        zed, alpha, mid = (
            findfirst("block: $name", output) for name in ("ZED", "ALPHA", "MID")
        )
        @test first(zed) < first(alpha) < first(mid)
        @test first(findfirst("  VC_A:", output)) < first(findfirst("  VC_B:", output))
    end

    @testset "a domain written as a bare list comes back with its flag and matching:" begin
        output = emit_config(parse_config("""
            vocabulary:
              voltage_domains: [VC_SOC]
            tree:
              - socket: S0
            voltage_domains:
              VC_SOC:
                - path: "S0"
            """))
        @test occursin("allow_empty: false", output)
        @test occursin("matching:", output)
    end

    @testset "overrides come back empty, their attributes on the nodes they named" begin
        description = parse_config(attribute_and_membership)
        output = emit_config(description)
        @test occursin(r"overrides:\s*\{\}", output)
        @test occursin("clock_domain: CLK_TEST", output)
        @test parse_config(output) == description
    end

    @testset "comments are lost when a document is written back" begin
        output = emit_config(parse_config("""
            # do not merge with VC_CORE before the power budget is agreed
            tree:
              - socket: S0   # the only socket
            """))
        @test !occursin('#', output)
    end

    @testset "every valid chip document writes back to an equal description" begin
        for doc in (
            two_sockets,
            repeated_chiplets,
            non_strict,
            domains_by_attribute,
            attribute_and_membership,
        )
            description = quiet(() -> parse_config(doc))
            again = quiet(() -> parse_config(emit_config(description)))
            @test again == description
        end
        custom = parse_config("""
            vocabulary:
              kinds: [pkg, die, unit]
              strict: false
              warn_conflicts: false
            tree:
              - pkg: P0
                contains:
                  - unit: U0
            """)
        @test parse_config(emit_config(custom)) == custom
        @test occursin("strict: false", emit_config(custom))
        @test occursin("warn_conflicts: false", emit_config(custom))
    end

    @testset "the writer runs the checks: throws on problems, warns on conflicts" begin
        vocabulary = ChipVocabulary()
        declare!(vocabulary, VoltageDomain, :VC_A)
        declare!(vocabulary, VoltageDomain, :VC_B)
        tree = ChipTree(vocabulary)
        add_node!(tree, "", :S0, :socket)
        add_node!(tree, "S0", :CORE_0, :block)
        define_domain!(tree, VoltageDomain, :VC_A, "S0/**")
        define_domain!(tree, VoltageDomain, :VC_B, "**")
        @test_throws ArgumentError emit_config(ChipDescription(tree))

        other = ChipTree(vocabulary)
        add_node!(other, "", :S0, :socket)
        add_node!(
            other,
            "S0",
            :B0,
            :block;
            attributes=Dict(:voltage_domain => VoltageDomain(:VC_A)),
        )
        define_domain!(other, VoltageDomain, :VC_B, "S0/*")
        @test_logs (:warn, r"/S0/B0") emit_config(ChipDescription(other))
    end

    # ------------------------------------------------------------------ whole chips

    @testset "a two-socket chip resolves each node's kind, domains, model and class" begin
        tree = parse_config(two_sockets).tree
        cw = "/SOCKET_0/CCD_0/CORE_CLUSTER_W"
        ce = "/SOCKET_0/CCD_0/CORE_CLUSTER_E"
        rows = [
            ("/SOCKET_0", :socket, nothing, nothing, :cmos_7nm, nothing),
            ("/SOCKET_0/CCD_0", :chiplet, nothing, :CLK_CORE, :cmos_7nm, nothing),
            (cw, :component, nothing, :CLK_CORE, :cmos_7nm, nothing),
            ("$cw/CORE_0", :block, :VC_CORE, :CLK_CORE, :cmos_7nm, :core),
            ("$cw/CORE_1", :block, :VC_CORE, :CLK_CORE, :cmos_7nm, :core),
            ("$cw/L3_SLICE_0", :block, :VC_SOC, :CLK_CORE, :sram_7nm, :cache),
            (ce, :component, nothing, :CLK_CORE, :cmos_7nm, nothing),
            ("$ce/CORE_2", :block, :VC_CORE, :CLK_CORE, :cmos_7nm, :core),
            ("$ce/CORE_3", :block, :VC_CORE, :CLK_CORE, :cmos_7nm, :core),
            ("/SOCKET_0/IOD", :chiplet, nothing, :CLK_UNCORE, :cmos_12nm, nothing),
            ("/SOCKET_0/IOD/PHY_WEST", :block, :VC_SOC, :CLK_UNCORE, :cmos_12nm, :phy),
            ("/SOCKET_0/IOD/PHY_EAST", :block, :VC_SOC, :CLK_UNCORE, :cmos_12nm, :phy),
            ("/SOCKET_0/IOD/UNCORE", :component, nothing, :CLK_UNCORE, :cmos_12nm, nothing),
            (
                "/SOCKET_0/IOD/UNCORE/FABRIC",
                :block,
                :VC_SOC,
                :CLK_UNCORE,
                :cmos_12nm,
                :uncore,
            ),
            ("/SOCKET_0/HBM_STACK_0", :chiplet, :VC_HBM, :CLK_MEM, :cmos_7nm, :memory),
            ("/SOCKET_1", :socket, nothing, nothing, :cmos_7nm, nothing),
            ("/SOCKET_1/CCD_0", :chiplet, nothing, :CLK_CORE, :cmos_7nm, nothing),
            ("/SOCKET_1/CCD_0/CORE_0", :block, :VC_CORE, :CLK_CORE, :cmos_7nm, :core),
        ]
        nodes = descendants(tree)
        @test length(nodes) == 18
        @test path_strings(nodes) == first.(rows)
        for (path, kind, volt, clock, model, class) in rows
            node = resolve_node(tree, path)
            @test haskindof(node, kind)
            @test voltage_domain(tree, node) == typed(VoltageDomain, volt)
            @test clock_domain(tree, node) == typed(ClockDomain, clock)
            @test resolved_attribute(node, :power_model, nothing) ==
                typed(PowerModel, model)
            @test resolved_attribute(node, :class, nothing) == typed(Class, class)
        end
    end

    @testset "four repeated chiplets make 53 nodes, and two rules cover every block" begin
        tree = parse_config(repeated_chiplets).tree
        count_kind(kind) = length(select(tree, Selection("**"; kind=kind)))
        @test length(descendants(tree)) == 53
        @test count_kind(:socket) == 1
        @test count_kind(:chiplet) == 4
        @test count_kind(:cluster) == 8
        @test count_kind(:block) == 40
        @test length(domain_members(tree, VoltageDomain, :VC_CORE)) == 32
        @test length(domain_members(tree, VoltageDomain, :VC_L3)) == 8
        @test voltage_domain(tree, "SOCKET_0/CCD_3/CLUSTER_1/L3_1") == VoltageDomain(:VC_L3)
    end

    @testset "a minimal non-strict chip skips levels and allows an empty domain" begin
        tree = quiet(() -> parse_config(non_strict)).tree
        @test path_strings(descendants(tree)) == ["/S0", "/S0/BLK_0", "/S0/BLK_1"]
        @test path_strings(domain_members(tree, VoltageDomain, :VC_MAIN)) ==
            ["/S0/BLK_0", "/S0/BLK_1"]
        @test isempty(domain_members(tree, VoltageDomain, :VC_SPARE))
        @test voltage_domain(tree, "S0") === nothing
    end

    @testset "an attribute, an exception, an override and membership resolve together" begin
        tree = parse_config(attribute_and_membership).tree
        rows = [
            ("/SOCKET_0", nothing, :CLK_MAIN),
            ("/SOCKET_0/CCD_0", :VC_CORE, :CLK_MAIN),
            ("/SOCKET_0/CCD_0/CORE_0", :VC_CORE, :CLK_MAIN),
            ("/SOCKET_0/CCD_0/CORE_1", :VC_CORE, :CLK_TEST),
            ("/SOCKET_0/CCD_0/L3_SLICE_0", :VC_SOC, :CLK_MAIN),
            ("/SOCKET_0/IOD", nothing, :CLK_MAIN),
            ("/SOCKET_0/IOD/PHY_WEST", :VC_SOC, :CLK_MAIN),
        ]
        @test path_strings(descendants(tree)) == first.(rows)
        for (path, volt, clock) in rows
            @test voltage_domain(tree, path) == typed(VoltageDomain, volt)
            @test clock_domain(tree, path) == typed(ClockDomain, clock)
        end
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test
using CalvanaEngine: ChipStack, ChipVocabulary, emit_config, parse_config
using CalvanaEngine.Vocabulary:
    Class, ClockDomain, PowerModel, Subdivision, VoltageDomain, declare!, declared_symbols
using CalvanaEngine.Tree:
    Selection,
    add_node!,
    clock_domain,
    define_domain!,
    descendants,
    domain_members,
    isleaf,
    own_attributes,
    resolve_node,
    resolved_attribute,
    select,
    set_attribute!,
    validate_tree,
    voltage_domain
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Stack: Interface, Layer, Material, elevation, validate_stack

@testset "tutorial: a two-socket chip document, from Julia and from YAML" begin
    # Positions of each needle in `text`, in the order given; `nothing` where one is absent.
    positions(text, needles) = [
        (r=findfirst(needle, text); r === nothing ? nothing : first(r)) for
        needle in needles
    ]
    written_in_order(text, needles) =
        (p=positions(text, needles); !any(isnothing, p) && issorted(p))
    count_of(text, needle) = count(needle, text)

    # ------------------------------------------------------------------------------------
    # Part 1: build the chip in Julia.
    # ------------------------------------------------------------------------------------

    # The vocabulary: every name an attribute may take, declared under its type.
    vocabulary = ChipVocabulary()
    declare!(vocabulary, VoltageDomain, :VC_CORE)
    declare!(vocabulary, VoltageDomain, :VC_SOC)
    declare!(vocabulary, ClockDomain, :CLK_CORE)
    declare!(vocabulary, Class, :core)
    declare!(vocabulary, Class, :cache)
    declare!(vocabulary, Class, :phy)
    declare!(vocabulary, PowerModel, :cmos_7nm)
    declare!(vocabulary, PowerModel, :sram_7nm)
    declare!(vocabulary, Subdivision, :grid_2x2)

    # The tree: two sockets, the second with a chiplet of the same name as the first's.
    tree = ChipTree(vocabulary)
    socket_0 = add_node!(
        tree, "", :SOCKET_0, :socket; attributes=Dict(:power_model => PowerModel(:cmos_7nm))
    )
    ccd_0 = add_node!(
        tree,
        socket_0,
        :CCD_0,
        :chiplet;
        attributes=Dict(:clock_domain => ClockDomain(:CLK_CORE)),
    )
    core_0 = add_node!(
        tree,
        ccd_0,
        :CORE_0,
        :block;
        attributes=Dict(:class => Class(:core), :subdivision => Subdivision(:grid_2x2)),
    )
    core_1 = add_node!(
        tree, ccd_0, :CORE_1, :block; attributes=Dict(:class => Class(:core))
    )
    l3_0 = add_node!(
        tree,
        ccd_0,
        :L3_0,
        :block;
        attributes=Dict(:class => Class(:cache), :power_model => PowerModel(:sram_7nm)),
    )
    iod = add_node!(
        tree,
        "SOCKET_0",
        :IOD,
        :chiplet;
        attributes=Dict(:voltage_domain => VoltageDomain(:VC_SOC)),
    )
    phy_0 = add_node!(tree, iod, :PHY_0, :block; attributes=Dict(:class => Class(:phy)))
    socket_1 = add_node!(
        tree, "", :SOCKET_1, :socket; attributes=Dict(:power_model => PowerModel(:cmos_7nm))
    )
    ccd_0_of_socket_1 = add_node!(
        tree,
        "/SOCKET_1",
        :CCD_0,
        :chiplet;
        attributes=Dict(:clock_domain => ClockDomain(:CLK_CORE)),
    )
    core_0_of_socket_1 = add_node!(
        tree, ccd_0_of_socket_1, :CORE_0, :block; attributes=Dict(:class => Class(:core))
    )

    # Domains by membership: every core block, and the caches of the first chiplet.
    define_domain!(
        tree,
        VoltageDomain,
        :VC_CORE,
        Selection("**"; kind=:block, attributes=Dict(:class => :core)),
    )
    define_domain!(
        tree,
        VoltageDomain,
        :VC_SOC,
        Selection("SOCKET_0/CCD_0/**"; kind=:block, attributes=Dict(:class => :cache)),
    )

    # The stack: materials by name, layers pushed in any order.
    stack = ChipStack()
    stack.materials[:silicon] = Material(;
        conductivity=150, density=2330, specific_heat=700
    )
    stack.materials[:copper] = Material(; conductivity=400, density=8960, specific_heat=385)
    stack.materials[:tim_paste] = Material(;
        conductivity=5, density=2600, specific_heat=800
    )
    paste = Interface(:bottom; material=:tim_paste, thickness=0.1)
    push!(
        stack,
        Layer(:LID; material=:copper, thickness=1, on=:DIE_0, interfaces=[paste]),
        Layer(:SUBSTRATE; material=:silicon, thickness=1, below=:DIE_0),
        Layer(:DIE_0; material=:silicon, thickness=0.7, datum=true),
        Layer(:DIE_1; material=:silicon, thickness=0.7, datum=true),
    )

    description = ChipDescription(vocabulary, tree, stack)

    @testset "the tree holds every node added, in pre-order, and not the root" begin
        nodes = descendants(tree)
        @test length(nodes) == 10
        @test nodes[1] === socket_0
        @test nodes[2] === ccd_0
        @test nodes[3:5] == [core_0, core_1, l3_0]
        @test nodes[6] === iod
        @test nodes[end] === core_0_of_socket_1
    end

    @testset "a failed add_node! is refused and leaves the tree as it was" begin
        before = length(descendants(tree))
        # reversed nesting: a chiplet inside a block
        @test_throws ArgumentError add_node!(tree, core_0, :X, :chiplet)
        # a name used twice among siblings
        @test_throws ArgumentError add_node!(tree, ccd_0, :CORE_0, :block)
        # an undeclared name under a strict vocabulary
        @test_throws ArgumentError add_node!(
            tree, ccd_0, :GPU_0, :block; attributes=Dict(:class => Class(:gpu))
        )
        # a name holding pattern syntax
        @test_throws ArgumentError add_node!(tree, ccd_0, Symbol("CORE*"), :block)
        @test length(descendants(tree)) == before
    end

    @testset "a relative path from the tree reads from the root, like an absolute one" begin
        @test resolve_node(tree, "SOCKET_0/CCD_0") === ccd_0
        @test resolve_node(tree, "/SOCKET_0/CCD_0") === ccd_0
        @test resolve_node(tree, NodePath("/SOCKET_0/CCD_0/L3_0")) === l3_0
    end

    @testset "a relative path from a node reads from it; an absolute one ignores it" begin
        @test resolve_node(ccd_0, "CORE_1") === core_1
        @test resolve_node(ccd_0, "/SOCKET_0/IOD") === iod
        @test resolve_node(ccd_0, "/SOCKET_1/CCD_0/CORE_0") === core_0_of_socket_1
    end

    @testset "one name under two sockets is two nodes, told apart by their paths" begin
        @test ccd_0 !== ccd_0_of_socket_1
        @test NodePath(ccd_0) == NodePath("/SOCKET_0/CCD_0")
        @test NodePath(ccd_0_of_socket_1) == NodePath("/SOCKET_1/CCD_0")
        @test resolve_node(tree, "SOCKET_1/CCD_0/CORE_0") !== core_0
    end

    @testset "a path that leads nowhere is an error" begin
        @test_throws ArgumentError resolve_node(tree, "SOCKET_0/CCD_9")
    end

    @testset "a leaf is a node with no children, whatever its kind" begin
        @test isleaf(core_0)
        @test isleaf(phy_0)
        @test !isleaf(ccd_0)
        @test !isleaf(socket_1)
    end

    @testset "attributes inherit from the nearest ancestor that sets them" begin
        @test resolved_attribute(core_0, :power_model) == PowerModel(:cmos_7nm)
        @test resolved_attribute(core_0_of_socket_1, :power_model) == PowerModel(:cmos_7nm)
        @test resolved_attribute(core_1, :clock_domain) == ClockDomain(:CLK_CORE)
        @test resolved_attribute(core_0, :subdivision) == Subdivision(:grid_2x2)
    end

    @testset "a value set on the node beats the one it would inherit" begin
        @test resolved_attribute(l3_0, :power_model) == PowerModel(:sram_7nm)
        @test resolved_attribute(ccd_0, :power_model) == PowerModel(:cmos_7nm)
    end

    @testset "own attributes are only those set on the node itself" begin
        @test own_attributes(core_0) ==
            Dict(:class => Class(:core), :subdivision => Subdivision(:grid_2x2))
        @test own_attributes(core_0_of_socket_1) == Dict(:class => Class(:core))
        @test !haskey(own_attributes(core_0), :power_model)
    end

    @testset "an attribute set nowhere above throws, or gives the default asked for" begin
        @test_throws ArgumentError resolved_attribute(socket_0, :class)
        @test resolved_attribute(socket_0, :class, nothing) === nothing
        @test resolved_attribute(phy_0, :subdivision, :none) === :none
    end

    @testset "a selection names nodes by pattern and conditions, in pre-order" begin
        cores = select(tree, Selection("**"; kind=:block, attributes=Dict(:class => :core)))
        @test cores == [core_0, core_1, core_0_of_socket_1]
        @test select(tree, Selection("SOCKET_0/*")) == [ccd_0, iod]
    end

    @testset "`**` matches zero segments, so a subtree pattern includes its top" begin
        subtree = select(tree, "SOCKET_0/CCD_0/**")
        @test subtree == [ccd_0, core_0, core_1, l3_0]
        @test select(tree, Selection("SOCKET_0/CCD_0/**"; kind=:block)) ==
            [core_0, core_1, l3_0]
    end

    @testset "an attribute condition counts an inherited value" begin
        on_cmos = select(tree, Selection("**"; attributes=Dict(:power_model => :cmos_7nm)))
        @test core_0 in on_cmos
        @test core_0_of_socket_1 in on_cmos
        @test !(l3_0 in on_cmos)
    end

    @testset "selections join with `|`" begin
        both = select(tree, Selection("**/L3_0") | Selection("**/PHY_0"))
        @test both == [l3_0, phy_0]
    end

    @testset "a selection matching nothing throws unless empty is allowed" begin
        @test_throws ArgumentError select(tree, Selection("**/HBM_*"))
        @test isempty(select(tree, Selection("**/HBM_*"); allow_empty=true))
    end

    @testset "membership puts nodes in a domain across both sockets" begin
        @test voltage_domain(tree, core_0) == VoltageDomain(:VC_CORE)
        @test voltage_domain(tree, "SOCKET_1/CCD_0/CORE_0") == VoltageDomain(:VC_CORE)
        @test voltage_domain(tree, l3_0) == VoltageDomain(:VC_SOC)
        @test domain_members(tree, VoltageDomain, :VC_CORE) ==
            [core_0, core_1, core_0_of_socket_1]
    end

    @testset "a domain attribute covers its node and every node below it" begin
        @test voltage_domain(tree, iod) == VoltageDomain(:VC_SOC)
        @test voltage_domain(tree, phy_0) == VoltageDomain(:VC_SOC)
        # membership only: the attribute does not make the chiplet a member
        @test domain_members(tree, VoltageDomain, :VC_SOC) == [l3_0]
        @test clock_domain(tree, core_1) == ClockDomain(:CLK_CORE)
        @test clock_domain(tree, "SOCKET_1/CCD_0") == ClockDomain(:CLK_CORE)
    end

    @testset "a node on no domain reports nothing, not an error" begin
        @test voltage_domain(tree, socket_0) === nothing
        @test voltage_domain(tree, ccd_0) === nothing
        @test clock_domain(tree, socket_1) === nothing
        @test clock_domain(tree, iod) === nothing
    end

    @testset "a layer's elevation is found from what it rests on" begin
        @test elevation(stack, :DIE_0) == 0
        @test elevation(stack, :DIE_1) == 0
        @test elevation(stack, :LID) ≈ 0.7
        @test elevation(stack, :SUBSTRATE) ≈ -1
        @test validate_stack(stack) === stack
    end

    @testset "a description holds the vocabulary, the tree and the stack it was given" begin
        @test description.vocabulary === vocabulary
        @test description.tree === tree
        @test description.stack === stack
        @test ChipDescription(tree, stack) == description
        @test declared_symbols(description.vocabulary, Class) == [:cache, :core, :phy]
    end

    @testset "a tree built against another vocabulary object is refused" begin
        @test_throws ArgumentError ChipDescription(ChipVocabulary(), tree, stack)
    end

    # ------------------------------------------------------------------------------------
    # Write it out, and read it back.
    # ------------------------------------------------------------------------------------

    text = emit_config(description)

    @testset "the written document has every section, in a fixed order" begin
        @test text isa String
        sections = [
            "vocabulary:",
            "materials:",
            "stack:",
            "voltage_domains:",
            "clock_domains:",
            "tree:",
            "overrides:",
        ]
        @test written_in_order(text, ["\n" * s for s in sections[2:end]])
        @test startswith(text, "vocabulary:")
    end

    @testset "defaults are written out, though the chip never set them" begin
        @test occursin("strict: true", text)
        @test occursin("warn_conflicts: true", text)
        @test occursin("kinds: [socket, chiplet, cluster, component, block]", text)
        @test occursin("clock_domains:\n  {}", text)
        @test occursin("overrides:\n  {}", text)
    end

    @testset "materials are written sorted by name" begin
        @test written_in_order(text, ["  copper: {", "  silicon: {", "  tim_paste: {"])
    end

    @testset "the stack is written from the highest layer down, then by name" begin
        @test written_in_order(
            text, ["layer: LID\n", "layer: DIE_0\n", "layer: DIE_1\n", "layer: SUBSTRATE\n"]
        )
        @test occursin("datum: true", text)
        @test occursin("below: DIE_0", text)
    end

    @testset "a whole number is written as one" begin
        @test occursin("thickness: 1\n", text)
        @test !occursin("thickness: 1.0", text)
        @test occursin("thickness: 0.7", text)
    end

    @testset "only own attributes are written, so inheritance is not repeated" begin
        @test count_of(text, "power_model: cmos_7nm") == 2
        @test count_of(text, "clock_domain: CLK_CORE") == 2
        @test count_of(text, "voltage_domain: VC_SOC") == 1
    end

    @testset "children keep the order they were added in; domains are sorted by name" begin
        @test written_in_order(text, ["socket: SOCKET_0", "socket: SOCKET_1"])
        @test written_in_order(text, ["chiplet: CCD_0", "chiplet: IOD"])
        @test written_in_order(text, ["block: CORE_0", "block: CORE_1", "block: L3_0"])
        @test written_in_order(text, ["  VC_CORE:", "  VC_SOC:"])
    end

    @testset "what is written reads back to an equal description" begin
        read_back = parse_config(text)
        @test read_back == description
        # the canonical form of an equal description is the same text
        @test emit_config(read_back) == text
    end

    @testset "a file written with the text loads to an equal description" begin
        mktempdir() do dir
            path = joinpath(dir, "chip.yaml")
            write(path, text)
            loaded = load_config(path)
            @test loaded == description
            @test voltage_domain(loaded.tree, "SOCKET_0/CCD_0/L3_0") ==
                VoltageDomain(:VC_SOC)
            @test resolved_attribute(
                resolve_node(loaded.tree, "SOCKET_1/CCD_0/CORE_0"), :power_model
            ) == PowerModel(:cmos_7nm)
            @test elevation(loaded.stack, :SUBSTRATE) ≈ -1
        end
    end

    # ------------------------------------------------------------------------------------
    # Part 2: the other way in. A chip document written as YAML, read, and queried.
    # ------------------------------------------------------------------------------------

    yaml = """
    # sections may come in any order; this comment does not survive writing
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      copper: {conductivity: 400, density: 8960, specific_heat: 385}
    stack:
      - layer: LID
        material: copper
        thickness: 1
        on: DIE
      - layer: DIE
        material: silicon
        thickness: 0.5
        datum: true
    overrides:
      /SOCKET_0/CCD_0/CORE_1: {clock_domain: CLK_TEST}
    tree:
      - socket: SOCKET_0
        power_model: cmos_5nm
        clock_domain: CLK_MAIN
        contains:
          - chiplet: CCD_0
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
          - chiplet: IOD
            contains:
              - block: PHY_0
                class: phy
      - socket: SOCKET_1
        power_model: cmos_5nm
        contains:
          - block: CORE_0
            class: core
    voltage_domains:
      VC_CORE:
        - path: "**"
          class: core
      VC_IO:
        matching:
          - path: "SOCKET_0/IOD/**"
            kind: block
    vocabulary:
      voltage_domains: [VC_CORE, VC_IO]
      clock_domains: [CLK_MAIN, CLK_TEST]
      classes: [core, phy]
      power_models: [cmos_5nm]
    """

    from_yaml = parse_config(yaml)
    yaml_tree = from_yaml.tree

    @testset "a document read from YAML answers the same queries" begin
        @test resolve_node(yaml_tree, "SOCKET_1/CORE_0") isa CalvanaEngine.Tree.Node
        @test length(descendants(yaml_tree)) == 8
        block = resolve_node(yaml_tree, "/SOCKET_1/CORE_0")
        @test resolved_attribute(block, :power_model) == PowerModel(:cmos_5nm)
        @test elevation(from_yaml.stack, :LID) ≈ 0.5
    end

    @testset "a level may be skipped: a block straight under a socket" begin
        socket = resolve_node(yaml_tree, "SOCKET_1")
        @test resolve_node(socket, "CORE_0") === only(descendants(socket))
    end

    @testset "an override sets the attribute on the node it names" begin
        core_1 = resolve_node(yaml_tree, "SOCKET_0/CCD_0/CORE_1")
        @test clock_domain(yaml_tree, core_1) == ClockDomain(:CLK_TEST)
        @test own_attributes(core_1)[:clock_domain] == ClockDomain(:CLK_TEST)
        @test clock_domain(yaml_tree, "SOCKET_0/CCD_0/CORE_0") == ClockDomain(:CLK_MAIN)
        @test clock_domain(yaml_tree, "SOCKET_1/CORE_0") === nothing
    end

    @testset "a domain written as a bare list is a selection like any other" begin
        @test voltage_domain(yaml_tree, "SOCKET_0/CCD_0/CORE_0") == VoltageDomain(:VC_CORE)
        @test voltage_domain(yaml_tree, "SOCKET_1/CORE_0") == VoltageDomain(:VC_CORE)
        @test voltage_domain(yaml_tree, "SOCKET_0/IOD/PHY_0") == VoltageDomain(:VC_IO)
        @test voltage_domain(yaml_tree, "SOCKET_0/IOD") === nothing
    end

    yaml_text = emit_config(from_yaml)

    @testset "writing it back drops the comments and normalises the document" begin
        @test !occursin('#', yaml_text)
        @test occursin("overrides:\n  {}", yaml_text)
        @test occursin("clock_domain: CLK_TEST", yaml_text)
        # the bare-list domain comes back in its full form
        vc_core = yaml_text[first(findfirst("  VC_CORE:", yaml_text)):end]
        @test occursin(r"^  VC_CORE:\n    allow_empty: false\n    matching:\n", vc_core)
        @test written_in_order(yaml_text, ["layer: LID\n", "layer: DIE\n"])
        @test written_in_order(yaml_text, ["  copper: {", "  silicon: {"])
    end

    @testset "the YAML document round-trips to an equal description" begin
        @test parse_config(yaml_text) == from_yaml
    end

    @testset "the tree beats membership, and validate_tree warns of the disagreement" begin
        # membership puts this core on VC_CORE; an attribute now says VC_IO
        set_attribute!(yaml_tree, "SOCKET_1/CORE_0", :voltage_domain, VoltageDomain(:VC_IO))
        @test (@test_logs voltage_domain(yaml_tree, "SOCKET_1/CORE_0")) ==
            VoltageDomain(:VC_IO)
        @test_logs (:warn, r"SOCKET_1/CORE_0") validate_tree(yaml_tree)
        # the writer runs the same check, and warns the same way
        conflicted = @test_logs (:warn, r"SOCKET_1/CORE_0") emit_config(from_yaml)
        # the caller may silence it when reading
        reread = @test_logs parse_config(conflicted; warn_conflicts=false)
        @test voltage_domain(reread.tree, "SOCKET_1/CORE_0") == VoltageDomain(:VC_IO)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    DOMAIN_ATTRIBUTES,
    DOMAIN_TYPES,
    Selection,
    domain_members,
    domain_properties,
    domain_property,
    power_model,
    set_attribute!,
    set_domain_property!,
    validate_tree
using CalvanaEngine.Tree: domain_of
using Test

# Conflict warnings are off here by design: most of these testsets deliberately construct a
# disagreement, and the warning itself is exercised in its own testset below.
function _domain_tree(; strict=true, warn_conflicts=false)
    vocabulary = ChipVocabulary(; strict=strict, warn_conflicts=warn_conflicts)
    for name in (:VC2, :VC3, :VC4)
        declare!(vocabulary, VoltageDomain, name)
    end
    for name in (:CD1, :CD2)
        declare!(vocabulary, ClockDomain, name)
    end
    for name in (:core, :cache, :phy)
        declare!(vocabulary, Class, name)
    end
    tree = ChipTree(vocabulary)
    socket = add_node!(tree, "", :SOCKET_1, :socket)
    compute = add_node!(tree, socket, :COMPUTE, :chiplet)
    west = add_node!(tree, compute, :West_Compute, :component)
    add_node!(tree, west, :TOP_ROW, :block; attributes=Dict(:class => Class(:core)))
    add_node!(tree, west, :BOT_ROW, :block; attributes=Dict(:class => Class(:core)))
    add_node!(tree, west, :L2, :block; attributes=Dict(:class => Class(:cache)))
    io = add_node!(tree, socket, :IO, :chiplet)
    add_node!(tree, io, :PHY_WEST, :block; attributes=Dict(:class => Class(:phy)))
    return tree
end

@testset "domains by selection" begin
    tree = _domain_tree()
    cores = Selection(
        "SOCKET_1/COMPUTE/**"; kind=:block, attributes=Dict(:class => Class(:core))
    )
    phy = Selection("SOCKET_1/IO/PHY_WEST")
    define_domain!(tree, VoltageDomain, :VC2, cores | phy)

    @testset "membership is the selection's result" begin
        @test _names(domain_members(tree, VoltageDomain, :VC2)) ==
            ["TOP_ROW", "BOT_ROW", "PHY_WEST"]
    end

    @testset "a node's domain is looked up from membership" begin
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") ==
            VoltageDomain(:VC2)
        @test voltage_domain(tree, "SOCKET_1/IO/PHY_WEST") == VoltageDomain(:VC2)
    end

    @testset "a node in no domain gets nothing, not an error" begin
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/L2") === nothing
    end

    @testset "domains cut across the hierarchy" begin
        # VC2 spans two chiplets, which containment-based inheritance could not express.
        members = domain_members(tree, VoltageDomain, :VC2)
        parents = unique(String(node.parent.name) for node in members)
        @test length(parents) == 2
    end

    @testset "domains are not inherited down the tree" begin
        # The component above the cores is not itself in VC2.
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute") === nothing
    end

    @testset "an undeclared domain is rejected at definition" begin
        @test_throws "undeclared VoltageDomain `:VC9`" define_domain!(
            tree, VoltageDomain, :VC9, Selection("SOCKET_1/**")
        )
    end

    @testset "an undefined domain names what is defined" begin
        @test_throws "no VoltageDomain named `:VC3`" domain_members(
            tree, VoltageDomain, :VC3
        )
        @test_throws "defined are `:VC2`" domain_members(tree, VoltageDomain, :VC3)
    end

    @testset "a type that is not a domain is named as the caller writes it" begin
        node = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test_throws "`Class` is not a domain type" domain_of(tree, Class, node)
    end
end

@testset "per-node override" begin
    tree = _domain_tree()
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
    top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")

    @testset "an explicit attribute beats the selection" begin
        @test voltage_domain(tree, top) == VoltageDomain(:VC2)
        set_attribute!(tree, top, :voltage_domain, VoltageDomain(:VC3))
        @test voltage_domain(tree, top) == VoltageDomain(:VC3)
        # Its siblings still come from the selection.
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/BOT_ROW") ==
            VoltageDomain(:VC2)
    end

    @testset "the override inherits, so a component assigns its subtree" begin
        other = _domain_tree()
        west = resolve_node(other, "SOCKET_1/COMPUTE/West_Compute")
        set_attribute!(other, west, :voltage_domain, VoltageDomain(:VC2))
        @test voltage_domain(other, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") ==
            VoltageDomain(:VC2)
        @test voltage_domain(other, "SOCKET_1/COMPUTE/West_Compute/L2") ==
            VoltageDomain(:VC2)
        @test voltage_domain(other, "SOCKET_1/IO/PHY_WEST") === nothing
    end

    @testset "the override attribute is the declared one" begin
        @test DOMAIN_ATTRIBUTES[VoltageDomain] === :voltage_domain
        @test DOMAIN_ATTRIBUTES[ClockDomain] === :clock_domain
    end
end

@testset "a node in two voltage domains is an error" begin
    tree = _domain_tree()
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
    define_domain!(
        tree,
        VoltageDomain,
        :VC3,
        Selection("SOCKET_1/COMPUTE/**"; attributes=Dict(:class => Class(:core))),
    )
    top = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")

    @test_throws ArgumentError voltage_domain(tree, top)
    @test_throws "`/SOCKET_1/COMPUTE/West_Compute/TOP_ROW` is claimed by 2 VoltageDomain selections" voltage_domain(
        tree, top
    )
    @test_throws "`:VC2` by `SOCKET_1/** where kind == block`, `:VC3` by " *
        "`SOCKET_1/COMPUTE/** where class == :core`" voltage_domain(tree, top)
    @test_throws "belongs to at most one" voltage_domain(tree, top)

    @testset "the override resolves the clash" begin
        set_attribute!(tree, top, :voltage_domain, VoltageDomain(:VC3))
        @test voltage_domain(tree, top) == VoltageDomain(:VC3)
    end

    @testset "validate_tree finds it without being asked about a node" begin
        clash = _domain_tree()
        define_domain!(clash, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        define_domain!(clash, VoltageDomain, :VC3, Selection("SOCKET_1/**"; kind=:block))
        @test_throws "is claimed by 2 VoltageDomain selections" validate_tree(clash)
    end
end

@testset "precedence: assign, then the tree, then membership" begin
    @testset "the tree beats membership, inherited included" begin
        tree = _domain_tree()
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        chiplet = resolve_node(tree, "SOCKET_1/COMPUTE")
        set_attribute!(tree, chiplet, :voltage_domain, VoltageDomain(:VC3))
        # Inherited from the chiplet, and it still outranks the selection that matched.
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") ==
            VoltageDomain(:VC3)
        # A block outside that subtree is untouched, so membership still fills in.
        @test voltage_domain(tree, "SOCKET_1/IO/PHY_WEST") == VoltageDomain(:VC2)
    end

    @testset "within the tree, a child beats its parent" begin
        tree = _domain_tree()
        chiplet = resolve_node(tree, "SOCKET_1/COMPUTE")
        block = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        set_attribute!(tree, chiplet, :voltage_domain, VoltageDomain(:VC2))
        set_attribute!(tree, block, :voltage_domain, VoltageDomain(:VC3))
        @test voltage_domain(tree, block) == VoltageDomain(:VC3)
        @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/BOT_ROW") ==
            VoltageDomain(:VC2)
    end

    @testset "membership fills in only what the tree did not say" begin
        tree = _domain_tree()
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        l2 = resolve_node(tree, "SOCKET_1/COMPUTE/West_Compute/L2")
        @test voltage_domain(tree, l2) == VoltageDomain(:VC2)
        set_attribute!(tree, l2, :voltage_domain, VoltageDomain(:VC3))
        @test voltage_domain(tree, l2) == VoltageDomain(:VC3)
    end
end

@testset "a node whose membership disagrees with its own attribute" begin
    function _conflicted()
        tree = _domain_tree(; warn_conflicts=true)
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        return tree
    end
    top_row = "SOCKET_1/COMPUTE/West_Compute/TOP_ROW"

    @testset "validate_tree warns, naming both sides and which won" begin
        tree = _conflicted()
        set_attribute!(tree, top_row, :voltage_domain, VoltageDomain(:VC3))
        logger = Test.TestLogger()
        Base.CoreLogging.with_logger(logger) do
            validate_tree(tree)
        end
        message = only(logger.logs).message
        @test occursin("/SOCKET_1/COMPUTE/West_Compute/TOP_ROW", message)
        @test occursin("attribute says `:VC3` (set here)", message)
        @test occursin("VoltageDomain membership selects `:VC2`", message)
        @test occursin("the tree outranks membership", message)
        @test occursin("warn_conflicts: false", message)
        # Both spellings: the warning reaches YAML authors and Julia callers alike.
        @test occursin("warn_conflicts=false", message)
    end

    @testset "a query answers without warning" begin
        tree = _conflicted()
        set_attribute!(tree, top_row, :voltage_domain, VoltageDomain(:VC3))
        @test_logs voltage_domain(tree, top_row)
        @test voltage_domain(tree, top_row) == VoltageDomain(:VC3)
    end

    @testset "silent when the two agree" begin
        tree = _conflicted()
        set_attribute!(tree, top_row, :voltage_domain, VoltageDomain(:VC2))
        @test_logs validate_tree(tree)
    end

    @testset "silent when membership has no opinion" begin
        tree = _domain_tree(; warn_conflicts=true)
        set_attribute!(tree, top_row, :voltage_domain, VoltageDomain(:VC3))
        @test_logs validate_tree(tree)
    end

    @testset "an inherited attribute says where it came from" begin
        tree = _conflicted()
        set_attribute!(tree, "SOCKET_1/COMPUTE", :voltage_domain, VoltageDomain(:VC3))
        @test_logs(
            (:warn, r"TOP_ROW`.*inherited from `/SOCKET_1/COMPUTE`"),
            (:warn, r"BOT_ROW`.*inherited from `/SOCKET_1/COMPUTE`"),
            (:warn, r"L2`.*inherited from `/SOCKET_1/COMPUTE`"),
            validate_tree(tree)
        )
    end

    @testset "warn_conflicts=false silences it" begin
        tree = _domain_tree(; warn_conflicts=false)
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        set_attribute!(tree, top_row, :voltage_domain, VoltageDomain(:VC3))
        @test_logs validate_tree(tree)
    end

    @testset "an attribute still resolves a two-selection clash without erroring" begin
        # The documented remedy for the ambiguity is the attribute, so reporting the
        # disagreement must not turn that remedy into a failure.
        tree = _domain_tree(; warn_conflicts=true)
        define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
        define_domain!(tree, VoltageDomain, :VC3, Selection("SOCKET_1/**"; kind=:block))
        for path in ("SOCKET_1/COMPUTE", "SOCKET_1/IO")
            set_attribute!(tree, path, :voltage_domain, VoltageDomain(:VC3))
        end
        @test voltage_domain(tree, top_row) == VoltageDomain(:VC3)
        logger = Test.TestLogger()
        Base.CoreLogging.with_logger(logger) do
            validate_tree(tree)
        end
        @test !isempty(logger.logs)
        @test all(
            log -> occursin("membership selects `:VC2`, `:VC3`", log.message), logger.logs
        )
    end
end

@testset "a conflict warned about once went silent after it changed" begin
    # Queries used to remember which conflicts they had warned about, keyed by node, so a
    # second and different disagreement on the same node was never reported.
    tree = _domain_tree(; warn_conflicts=true)
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
    top = "SOCKET_1/COMPUTE/West_Compute/TOP_ROW"
    set_attribute!(tree, top, :voltage_domain, VoltageDomain(:VC3))
    @test_logs (:warn, r"says `:VC3`") validate_tree(tree)
    @test_logs (:warn, r"says `:VC3`") validate_tree(tree)   # every call, not once per tree

    define_domain!(tree, VoltageDomain, :VC4, Selection("SOCKET_1/COMPUTE/**"; kind=:block))
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/IO/**"; kind=:block))
    @test_logs (:warn, r"says `:VC3`.*selects `:VC4`") validate_tree(tree)

    # Warning never changes the tree: two trees built alike stay equal after either warns.
    twin = _domain_tree(; warn_conflicts=true)
    define_domain!(twin, VoltageDomain, :VC4, Selection("SOCKET_1/COMPUTE/**"; kind=:block))
    define_domain!(twin, VoltageDomain, :VC2, Selection("SOCKET_1/IO/**"; kind=:block))
    set_attribute!(twin, top, :voltage_domain, VoltageDomain(:VC3))
    @test twin == tree
    @test !hasfield(ChipTree, :warned)
end

@testset "clock domains behave the same way" begin
    tree = _domain_tree()
    define_domain!(
        tree,
        ClockDomain,
        :CD1,
        Selection("SOCKET_1/COMPUTE/**"; attributes=Dict(:class => Class(:core))),
    )
    @test clock_domain(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") == ClockDomain(:CD1)
    @test clock_domain(tree, "SOCKET_1/IO/PHY_WEST") === nothing
    # A voltage clash does not touch clocks and the other way round.
    @test voltage_domain(tree, "SOCKET_1/COMPUTE/West_Compute/TOP_ROW") === nothing
end

@testset "a zero-match domain is an error, naming the domain" begin
    tree = _domain_tree()
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/NOPE/**"))
    @test_throws "the VoltageDomain `:VC2` selects no node" domain_members(
        tree, VoltageDomain, :VC2
    )
    @test_throws "`allow_empty: true`" validate_tree(tree)

    @testset "allow_empty opts out explicitly" begin
        other = _domain_tree()
        define_domain!(
            other, VoltageDomain, :VC2, Selection("SOCKET_1/NOPE/**"); allow_empty=true
        )
        @test domain_members(other, VoltageDomain, :VC2) == []
        @test validate_tree(other) === other
    end
end

using CalvanaEngine.Vocabulary: Class, declared_symbols
using CalvanaEngine.Tree: Selection

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "`define_domain!` declared the name before failing on a non-domain type" begin
    vocabulary = ChipVocabulary(; strict=false)
    tree = ChipTree(vocabulary)
    add_node!(tree, "", :S0, :socket)
    @test_throws ArgumentError define_domain!(tree, Class, :core, Selection("S0"))
    # The failed call must leave nothing behind.
    @test isempty(CalvanaEngine.Vocabulary.declared_symbols(vocabulary, Class))
end

@testset "`domain_of` threw `KeyError` for a type that is not a domain" begin
    tree = ChipTree(ChipVocabulary())
    node = add_node!(tree, "", :S0, :socket)
    @test_throws ArgumentError domain_of(tree, Class, node)
end

@testset "a wrongly typed domain attribute reported a bare `TypeError`" begin
    vocabulary = ChipVocabulary()
    tree = ChipTree(vocabulary)
    node = add_node!(tree, "", :S0, :socket)
    # Reach past `set_attribute!` the way only internal code can.
    node.attributes[:voltage_domain] = ClockDomain(:CD1)
    exception = try
        domain_of(tree, VoltageDomain, node)
        nothing
    catch caught
        caught
    end
    @test exception isa ArgumentError
    @test occursin("voltage_domain", sprint(showerror, exception))
    @test occursin("S0", sprint(showerror, exception))
end

@testset "a node claimed twice named the domains, not the selections that claimed it" begin
    tree = _domain_tree()
    define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block))
    define_domain!(tree, VoltageDomain, :VC3, Selection("**/TOP_ROW"))
    @test_throws "`:VC2` by `SOCKET_1/** where kind == block`, `:VC3` by `**/TOP_ROW`" validate_tree(
        tree
    )
end

@testset "the power model is a domain, read like the two rails" begin
    vocabulary = ChipVocabulary(; warn_conflicts=false)
    declare!(vocabulary, PowerModelType, :cmos)
    declare!(vocabulary, PowerModelType, :sram)
    tree = ChipTree(vocabulary)
    socket = add_node!(tree, "", :S0, :socket)
    core = add_node!(tree, socket, :CORE_0, :block)
    cache = add_node!(tree, socket, :L2, :block)
    define_domain!(tree, PowerModelType, :cmos, Selection("S0/*"))
    set_attribute!(tree, cache, :power_model, PowerModelType(:sram))
    @test power_model(tree, core) == PowerModelType(:cmos)
    @test power_model(tree, cache) == PowerModelType(:sram)    # the attribute wins
    @test DOMAIN_ATTRIBUTES[PowerModelType] === :power_model
    @test DOMAIN_TYPES == (VoltageDomain, ClockDomain, PowerModelType)
end

@testset "a domain's properties, kept apart from its membership" begin
    @testset "each domain type names the properties it carries" begin
        @test domain_properties(VoltageDomain) == (:nominal,)
        @test domain_properties(ClockDomain) == (:nominal,)
        @test domain_properties(PowerModelType) == (:file,)
        @test_throws "`Class` is not a domain type" domain_properties(Class)
    end

    @testset "a name given properties alone, with no membership, carries them" begin
        tree = _domain_tree()
        @test set_domain_property!(tree, ClockDomain, :CD1; nominal=2e9) == (nominal=2e9,)
        @test domain_property(tree, ClockDomain, :CD1, :nominal) === 2.0e9
        @test isempty(tree.clock_domains)
        declare!(tree.vocabulary, PowerModelType, :cmos_7nm)
        set_domain_property!(tree, PowerModelType, :cmos_7nm; file="models/cmos.yaml")
        @test domain_property(tree, PowerModelType, :cmos_7nm, :file) == "models/cmos.yaml"
    end

    @testset "a name given none has none: its nominal value is unknown" begin
        @test domain_property(_domain_tree(), VoltageDomain, :VC2, :nominal) === nothing
    end

    @testset "setting them again replaces them" begin
        tree = _domain_tree()
        set_domain_property!(tree, VoltageDomain, :VC2; nominal=0.8)
        set_domain_property!(tree, VoltageDomain, :VC2; nominal=0.9)
        @test domain_property(tree, VoltageDomain, :VC2, :nominal) == 0.9
    end

    @testset "a property the type does not carry, or one missing, is refused" begin
        tree = _domain_tree()
        refused = "a ClockDomain carries the properties `nominal`; got `file`"
        @test_throws refused set_domain_property!(tree, ClockDomain, :CD1; file="x.yaml")
        @test_throws "got none" set_domain_property!(tree, ClockDomain, :CD1)
        @test isempty(tree.clock_properties)
        @test_throws "`file` is not one" domain_property(tree, ClockDomain, :CD1, :file)
    end

    @testset "a nominal value not finite and above 0 is refused, naming the domain" begin
        tree = _domain_tree()
        for bad in (0.0, -0.8, Inf, NaN)
            refused = "the nominal value of the VoltageDomain `:VC2` is $(bad)"
            @test_throws refused set_domain_property!(
                tree, VoltageDomain, :VC2; nominal=bad
            )
        end
        @test_throws "in Hz" set_domain_property!(tree, ClockDomain, :CD1; nominal=-1)
        @test isempty(tree.voltage_properties) && isempty(tree.clock_properties)
        # Refused before the name is resolved: a non-strict vocabulary declares nothing.
        loose = _domain_tree(; strict=false)
        @test_throws "nominal" set_domain_property!(loose, VoltageDomain, :VC9; nominal=0)
        @test !CalvanaEngine.Vocabulary.isdeclared(loose.vocabulary, VoltageDomain, :VC9)
    end

    @testset "an empty file path is refused, naming the power model" begin
        refused = "the file of the PowerModelType `:sram` is an empty path"
        @test_throws refused parse_config("""
        vocabulary:
          power_models: [sram]
        power_models:
          sram: {file: ""}
        """)
        tree = parse_config("vocabulary: {power_models: [sram]}").tree
        @test_throws refused set_domain_property!(tree, PowerModelType, :sram; file="")
        @test isempty(tree.power_model_properties)
        set_domain_property!(tree, PowerModelType, :sram; file="missing.yaml")
        @test domain_property(tree, PowerModelType, :sram, :file) == "missing.yaml"
    end

    @testset "the name is resolved against the vocabulary, as for membership" begin
        @test_throws "VoltageDomain" set_domain_property!(
            _domain_tree(), VoltageDomain, :VC9; nominal=0.8
        )
        tree = _domain_tree(; strict=false)
        @test_logs (:warn,) set_domain_property!(tree, VoltageDomain, :VC9; nominal=0.8)
        @test CalvanaEngine.Vocabulary.isdeclared(tree.vocabulary, VoltageDomain, :VC9)
    end
end

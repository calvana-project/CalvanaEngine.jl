# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    DEFAULT_KIND_TABLE,
    KindTable,
    Node,
    NodeKind,
    add_node!,
    resolved_attribute,
    can_contain,
    hasattribute,
    haskind,
    kind_names,
    descendants,
    own_attributes,
    path_segments,
    resolve_kind,
    resolve_node,
    set_attribute!,
    tryresolve_node
using CalvanaEngine.Vocabulary: ChipVocabulary
using Test

const TABLE = DEFAULT_KIND_TABLE

@testset "tree construction" begin
    @testset "builds Socket/Chiplet/Component/Block" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        chiplet = add_node!(tree, socket, :COMPUTE, :chiplet)
        component = add_node!(tree, chiplet, :West_Compute, :component)
        block = add_node!(tree, component, :TOP_ROW, :block)
        @test string(NodePath(block)) == "/SOCKET_1/COMPUTE/West_Compute/TOP_ROW"
        @test path_segments(block) == [:SOCKET_1, :COMPUTE, :West_Compute, :TOP_ROW]
        @test length(descendants(tree)) == 4
    end

    @testset "a skipped level is legal: Socket/Chiplet/HBM" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        chiplet = add_node!(tree, socket, :COMPUTE, :chiplet)
        hbm = add_node!(tree, chiplet, :HBM, :block)
        @test string(NodePath(hbm)) == "/SOCKET_1/COMPUTE/HBM"
    end

    @testset "out-of-order nesting is rejected, naming the path" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        block = add_node!(tree, socket, :TOP_ROW, :block)
        @test_throws ArgumentError add_node!(tree, block, :West_Compute, :component)
        @test_throws "under `/SOCKET_1/TOP_ROW`" add_node!(
            tree, block, :West_Compute, :component
        )
        @test_throws "(level 4) must be deeper than" add_node!(
            tree, block, :West_Compute, :component
        )
        @test_throws "must be deeper than" add_node!(tree, block, :West_Compute, :component)
    end

    @testset "a leaf is a node with no children, whatever its kind" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        @test CalvanaEngine.Tree.isleaf(socket)
        add_node!(tree, socket, :CORE_0, :block)
        @test !CalvanaEngine.Tree.isleaf(socket)
    end

    @testset "sibling names must be unique" begin
        tree = ChipTree(ChipVocabulary())
        socket = add_node!(tree, "", :SOCKET_1, :socket)
        add_node!(tree, socket, :COMPUTE, :chiplet)
        @test_throws "already has a child named `COMPUTE`" add_node!(
            tree, socket, :COMPUTE, :chiplet
        )
    end

    @testset "the same name under different parents is fine" begin
        tree = ChipTree(ChipVocabulary())
        left = add_node!(tree, "", :SOCKET_1, :socket)
        right = add_node!(tree, "", :SOCKET_2, :socket)
        add_node!(tree, left, :COMPUTE, :chiplet)
        add_node!(tree, right, :COMPUTE, :chiplet)
        @test string(NodePath(resolve_node(tree, "SOCKET_2/COMPUTE"))) ==
            "/SOCKET_2/COMPUTE"
    end

    @testset "the description layer never learns an index" begin
        # Nodes are addressed by path only. Guarded structurally: no integer identifier may
        # appear on a node, because compile is what assigns indices.
        @test !any(T -> T <: Integer, fieldtypes(Node))
    end
end

@testset "attributes and inheritance" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, PowerModelType, :cmos)
    declare!(vocabulary, PowerModelType, :finfet)
    tree = ChipTree(vocabulary)
    socket = add_node!(
        tree, "", :SOCKET_1, :socket; attributes=Dict(:power_model => PowerModelType(:cmos))
    )
    chiplet = add_node!(tree, socket, :COMPUTE, :chiplet)
    component = add_node!(tree, chiplet, :West_Compute, :component)
    top = add_node!(tree, component, :TOP_ROW, :block)
    bot = add_node!(
        tree,
        component,
        :BOT_ROW,
        :block;
        attributes=Dict(:power_model => PowerModelType(:finfet)),
    )

    @testset "resolves from an ancestor" begin
        @test resolved_attribute(top, :power_model) === PowerModelType(:cmos)
        @test resolved_attribute(component, :power_model) === PowerModelType(:cmos)
        @test hasattribute(top, :power_model)
    end

    @testset "a deeper node overrides" begin
        @test resolved_attribute(bot, :power_model) === PowerModelType(:finfet)
        @test resolved_attribute(top, :power_model) === PowerModelType(:cmos)    # the sibling is unaffected
        @test own_attributes(top) == Dict{Symbol,Any}()
        @test own_attributes(bot) ==
            Dict{Symbol,Any}(:power_model => PowerModelType(:finfet))
    end

    @testset "setting on a descendant overrides later" begin
        declare!(vocabulary, PowerModelType, :sram)
        set_attribute!(tree, top, :power_model, PowerModelType(:sram))
        @test resolved_attribute(top, :power_model) === PowerModelType(:sram)
        @test resolved_attribute(component, :power_model) === PowerModelType(:cmos)
    end

    @testset "an unset attribute names the node and the key" begin
        @test_throws ArgumentError resolved_attribute(top, :clock_domain)
        @test_throws "no attribute `clock_domain` at `/SOCKET_1/COMPUTE/West_Compute/TOP_ROW`" resolved_attribute(
            top, :clock_domain
        )
        @test resolved_attribute(top, :clock_domain, ClockDomain(:CLK)) == ClockDomain(:CLK)
        @test !hasattribute(top, :clock_domain)
    end

    @testset "an unknown attribute key is rejected at the node" begin
        @test_throws "at `/SOCKET_1/COMPUTE/West_Compute/TOP_ROW`" set_attribute!(
            tree, top, :powr_model, PowerModelType(:cmos)
        )
        @test_throws "unknown attribute `powr_model`" set_attribute!(
            tree, top, :powr_model, PowerModelType(:cmos)
        )
    end

    @testset "a wrongly typed value is rejected at the node" begin
        @test_throws "expects a value of type `Class`" set_attribute!(
            tree, top, :class, "four"
        )
        # A symbol of the wrong kind is the mistake this catches: the type is what tells a
        # power model from a class, since both are a bare name in the file.
        @test_throws "expects a value of type `Class`" set_attribute!(
            tree, top, :class, PowerModelType(:cmos)
        )
    end

    @testset "a wrongly typed value is shown as the caller writes it" begin
        @test_throws "got `:cmos` of type `PowerModelType`" set_attribute!(
            tree, top, :class, PowerModelType(:cmos)
        )
    end

    @testset "an undeclared value is rejected under a strict vocabulary" begin
        # The reach `strict` gains from every attribute value being a declared symbol: a typo
        # in a power model is caught exactly as a typo in a voltage domain is.
        @test_throws "undeclared PowerModelType `:cmsos`" set_attribute!(
            tree, top, :power_model, PowerModelType(:cmsos)
        )
    end
end

using CalvanaEngine.Tree: ChipTree, resolve_node

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "`own_attributes` handed out live storage, letting a caller skip validation" begin
    vocabulary = ChipVocabulary()
    tree = ChipTree(vocabulary)
    node = add_node!(tree, "", :S0, :socket)
    attributes = own_attributes(node)
    attributes[:not_an_attribute] = 1
    @test !haskey(own_attributes(node), :not_an_attribute)
end

@testset "a node name that a path cannot carry was accepted" begin
    tree = ChipTree(ChipVocabulary())
    @test_throws ArgumentError add_node!(tree, "", Symbol(""), :socket)
    @test_throws ArgumentError add_node!(tree, "", Symbol("A/B"), :socket)
    @test_throws ArgumentError add_node!(tree, "", Symbol("A*"), :socket)
    @test_throws ArgumentError add_node!(tree, "", Symbol("A?"), :socket)
    @test_throws ArgumentError add_node!(tree, "", Symbol("A[0]"), :socket)
end

@testset "equal trees and nodes collapsed in a Set: `==` was defined without `hash`" begin
    tree = ChipTree(ChipVocabulary())
    add_node!(tree, "", :S0, :socket)
    other = ChipTree(ChipVocabulary())
    add_node!(other, "", :S0, :socket)
    @test length(Set([tree, other])) == 1
    @test length(Set([resolve_node(tree, "S0"), resolve_node(other, "S0")])) == 1
end

@testset "a rejected attribute left the new node in the tree" begin
    tree = ChipTree(ChipVocabulary())
    socket = add_node!(tree, "", :S0, :socket)
    @test_throws ArgumentError add_node!(
        tree, socket, :C0, :chiplet; attributes=Dict(:nonsense => :value)
    )
    @test isempty(socket.children)
    @test tryresolve_node(tree, "S0/C0") === nothing
    @test isempty(filter(n -> n.name === :C0, descendants(tree)))
end

@testset "a parent from another tree was accepted, and the node landed in that tree" begin
    a = ChipTree(ChipVocabulary())
    b = ChipTree(ChipVocabulary())
    socket = add_node!(a, "", :S0, :socket)
    @test_throws "is not a node of `tree`" add_node!(b, socket, :C0, :chiplet)
    @test isempty(socket.children)
    @test isempty(descendants(b))
end

@testset "a detached node was accepted as a parent" begin
    tree = ChipTree(ChipVocabulary())
    detached = Node(:LOOSE, NodeKind(:socket), nothing, Node[], Dict{Symbol,Any}())
    @test_throws "is not a node of `tree`" add_node!(tree, detached, :C0, :chiplet)
end

@testset "a node not yet added counted as a tree's root" begin
    tree = ChipTree(ChipVocabulary())
    @test CalvanaEngine.Tree.isroot(tree.root)
    @test !CalvanaEngine.Tree.isroot(Node(:X, NodeKind(:socket)))
    socket = add_node!(tree, "", :SOCKET_1, :socket)
    @test !CalvanaEngine.Tree.isroot(socket)
end

@testset "attribute keys mixing `String` and `Symbol` threw a `MethodError` while sorting" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, Class, :core)
    declare!(vocabulary, PowerModelType, :cmos)
    tree = ChipTree(vocabulary)
    socket = add_node!(tree, "", :S0, :socket)
    mixed = Dict{Any,Any}(:class => Class(:core), "power_model" => PowerModelType(:cmos))
    node = add_node!(tree, socket, :C0, :chiplet; attributes=mixed)
    @test own_attributes(node) ==
        Dict{Symbol,Any}(:class => Class(:core), :power_model => PowerModelType(:cmos))
end

@testset "one key given as both `:class` and `\"class\"` was set twice, the last silently winning" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, Class, :core)
    declare!(vocabulary, Class, :io)
    tree = ChipTree(vocabulary)
    both = Dict{Any,Any}(:class => Class(:core), "class" => Class(:io))
    @test_throws "attribute `class` is given twice" add_node!(
        tree, "", :S0, :socket; attributes=both
    )
    @test isempty(tree.root.children)
end

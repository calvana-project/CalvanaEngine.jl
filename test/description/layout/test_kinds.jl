# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Layout:
    DEFAULT_TREE_KINDS,
    DEFAULT_KIND_TABLE,
    DEFAULT_PACKAGE_KINDS,
    KindTable,
    Node,
    add_node!,
    resolved_attribute,
    can_contain,
    hasattribute,
    haspackagekind,
    haskind,
    isclosed,
    kind_names,
    level,
    nodes,
    own_attributes,
    path,
    path_segments,
    resolve_kind,
    resolve_node,
    set_attribute!,
    tryresolve_node
using CalvanaEngine.Vocabulary: ChipVocabulary
using Test

const TABLE = DEFAULT_KIND_TABLE

@testset "node kinds" begin
    @testset "a kind means nothing without a table" begin
        # Construction validates nothing; the table is the checked door.
        @test NodeKind(:block) == NodeKind(:block)
        @test NodeKind(:anything_at_all) isa NodeKind
        @test_throws "unknown node kind `:core`" resolve_kind(TABLE, :core)
        # A class is not a kind, and the message says so rather than only rejecting.
        @test_throws "write it as the `class` attribute" resolve_kind(TABLE, :core)
        @test_throws "add the kind to `vocabulary.tree_kinds`" resolve_kind(TABLE, :core)
    end

    @testset "the default order carries a cluster level" begin
        @test DEFAULT_TREE_KINDS == [:socket, :chiplet, :cluster, :component, :block]
        @test DEFAULT_PACKAGE_KINDS == [:heatsink, :tim, :lid, :substrate]
        @test kind_names(TABLE) == vcat(DEFAULT_TREE_KINDS, DEFAULT_PACKAGE_KINDS)
        @test !haskind(TABLE, :root)          # the implicit root can never be authored
        @test haskind(TABLE, :cluster)
    end

    @testset "position in the list is the level" begin
        for (index, name) in enumerate(DEFAULT_TREE_KINDS)
            @test level(TABLE, NodeKind(name)) == index
        end
        @test level(TABLE, NodeKind(:socket)) < level(TABLE, NodeKind(:chiplet))
        @test level(TABLE, NodeKind(:chiplet)) < level(TABLE, NodeKind(:cluster))
        @test level(TABLE, NodeKind(:cluster)) < level(TABLE, NodeKind(:component))
        @test level(TABLE, NodeKind(:component)) < level(TABLE, NodeKind(:block))
    end

    @testset "package kinds are closed siblings of a socket" begin
        for kind in DEFAULT_PACKAGE_KINDS
            @test isclosed(TABLE, NodeKind(kind))
            @test haspackagekind(TABLE, kind)
            @test level(TABLE, NodeKind(kind)) == level(TABLE, NodeKind(:socket))
            @test !can_contain(TABLE, NodeKind(kind), NodeKind(:block))
        end
        @test !isclosed(TABLE, NodeKind(:block))
        @test !haspackagekind(TABLE, :block)
    end

    @testset "containment follows the order, skipping allowed" begin
        @test can_contain(TABLE, NodeKind(:socket), NodeKind(:chiplet))
        @test can_contain(TABLE, NodeKind(:socket), NodeKind(:block))     # skipped levels
        @test !can_contain(TABLE, NodeKind(:block), NodeKind(:component)) # not reversed
        @test !can_contain(TABLE, NodeKind(:chiplet), NodeKind(:chiplet)) # not repeated
    end
end

@testset "a project declares its own kinds" begin
    @testset "an arbitrary list, ordered by position" begin
        table = KindTable([:die, :tier, :cell], [:carrier])
        @test level(table, NodeKind(:die)) == 1
        @test level(table, NodeKind(:cell)) == 3
        @test level(table, NodeKind(:carrier)) == 1
        @test isclosed(table, NodeKind(:carrier))
        @test !haskind(table, :socket)
        @test_throws "this description declares `:die`, `:tier`, `:cell`, `:carrier`" resolve_kind(
            table, :socket
        )
    end

    @testset "a tree can be built on a level the default does not have" begin
        tree = ChipTree(ChipVocabulary(); kinds=KindTable([:die, :tier, :cell], Symbol[]))
        die = add_node!(tree, "", :D0, :die)
        tier = add_node!(tree, die, :T0, :tier)
        @test string(path(add_node!(tree, tier, :C0, :cell))) == "/D0/T0/C0"
        @test_throws "unknown node kind `:socket`" add_node!(tree, "", :S0, :socket)
    end

    @testset "the vocabulary is checked against itself, naming both sides" begin
        # An attribute key and a kind are both written `name: value` on a node, so they
        # cannot be told apart — which is why this is caught at declaration, not at use.
        @test_throws "is also the attribute `class`" KindTable([:socket, :class], Symbol[])
        @test_throws "cannot be told apart" KindTable([:socket, :class], Symbol[])
        @test_throws "reserved structural word" KindTable([:socket, :contains], Symbol[])
        @test_throws "reserved structural word" KindTable([:root], Symbol[])
        @test_throws "listed twice in `tree_kinds`" KindTable([:socket, :socket], Symbol[])
        @test_throws "listed in both `tree_kinds` and `package_kinds`" KindTable(
            [:socket], [:socket]
        )
    end

    @testset "every clash is reported together, not one per run" begin
        message = try
            KindTable([:socket, :class, :contains], Symbol[])
            ""
        catch exception
            exception.msg
        end
        @test occursin("`class`", message)
        @test occursin("`contains`", message)
    end
end

using CalvanaEngine.Layout: NodeKind

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "`level` threw a bare `KeyError` for an undeclared kind" begin
    table = KindTable([:socket, :block], Symbol[])
    @test_throws ArgumentError level(table, NodeKind(:nonesuch))
end

@testset "a duplicated reserved kind reported the same clash twice" begin
    message = try
        KindTable([:contains, :contains], Symbol[])
        ""
    catch exception
        sprint(showerror, exception)
    end
    @test count(!isnothing, findall("is a reserved structural word", message)) == 1
end

@testset "equal kind tables collapsed in a Set: `==` was defined without `hash`" begin
    table = KindTable([:socket, :block], Symbol[])
    @test length(Set([table, KindTable([:socket, :block], Symbol[])])) == 1
end

@testset "a kind listed three times reported the same problem twice" begin
    problem = "`socket` is listed twice in `tree_kinds`"
    message = try
        KindTable([:socket, :socket, :socket], [:lid])
        ""
    catch exception
        exception.msg
    end
    @test occursin(problem, message)
    @test length(findall(problem, message)) == 1
end

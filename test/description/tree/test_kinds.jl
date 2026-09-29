# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    DEFAULT_KINDS,
    KindTable,
    NodeKind,
    add_node!,
    can_contain,
    haskind,
    kind_names,
    resolve_kind
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Vocabulary: ChipVocabulary
using Test

const TABLE = CalvanaEngine.Tree.DEFAULT_KIND_TABLE
const kind_level = CalvanaEngine.Tree.kind_level

@testset "node kinds" begin
    @testset "a kind means nothing without a table" begin
        # Construction validates nothing; the table is the checked door.
        @test NodeKind(:block) == NodeKind(:block)
        @test NodeKind(:anything_at_all) isa NodeKind
        @test_throws "unknown node kind `:core`" resolve_kind(TABLE, :core)
        # A class is not a kind, and the message says so rather than only rejecting.
        @test_throws "write it as the `class` attribute" resolve_kind(TABLE, :core)
        @test_throws "add the kind to `vocabulary: kinds:`" resolve_kind(TABLE, :core)
    end

    @testset "the default order carries a cluster level" begin
        @test DEFAULT_KINDS == [:socket, :chiplet, :cluster, :component, :block]
        @test kind_names(TABLE) == DEFAULT_KINDS
        @test !haskind(TABLE, :root)          # the implicit root can never be written
        @test haskind(TABLE, :cluster)
    end

    @testset "position in the list is the level" begin
        for (index, name) in enumerate(DEFAULT_KINDS)
            @test kind_level(TABLE, NodeKind(name)) == index
        end
        @test kind_level(TABLE, CalvanaEngine.Tree.ROOT_KIND) == 0
    end

    @testset "containment follows the order, skipping allowed" begin
        @test can_contain(TABLE, NodeKind(:socket), NodeKind(:chiplet))
        @test can_contain(TABLE, NodeKind(:socket), NodeKind(:block))     # skipped levels
        @test !can_contain(TABLE, NodeKind(:block), NodeKind(:component)) # not reversed
        @test !can_contain(TABLE, NodeKind(:chiplet), NodeKind(:chiplet)) # not repeated
        @test can_contain(TABLE, CalvanaEngine.Tree.ROOT_KIND, NodeKind(:block))
    end

    @testset "the kind list handed back is a copy" begin
        names = kind_names(TABLE)
        push!(names, :extra)
        @test !haskind(TABLE, :extra)
    end
end

@testset "a project declares its own kinds" begin
    @testset "an arbitrary list, ordered by position" begin
        table = KindTable([:die, :tier, :cell])
        @test kind_level(table, NodeKind(:die)) == 1
        @test kind_level(table, NodeKind(:cell)) == 3
        @test !haskind(table, :socket)
        @test_throws "this description declares `:die`, `:tier`, `:cell`" resolve_kind(
            table, :socket
        )
        @test KindTable(; kinds=["die", "tier"]) == KindTable([:die, :tier])
    end

    @testset "an empty list builds a table on which nothing can be added" begin
        tree = ChipTree(ChipVocabulary(); kinds=KindTable(Symbol[]))
        @test_throws "unknown node kind `:socket`" add_node!(tree, "", :S0, :socket)
    end

    @testset "a tree can be built on a level the default does not have" begin
        tree = ChipTree(ChipVocabulary(); kinds=KindTable([:die, :tier, :cell]))
        die = add_node!(tree, "", :D0, :die)
        tier = add_node!(tree, die, :T0, :tier)
        @test string(NodePath(add_node!(tree, tier, :C0, :cell))) == "/D0/T0/C0"
        @test_throws "unknown node kind `:socket`" add_node!(tree, "", :S0, :socket)
    end

    @testset "the kinds are checked against themselves and the other namespaces" begin
        # An attribute key and a kind are both written `name: value` on a node, so they
        # cannot be told apart, which is why this is caught at declaration, not at use.
        @test_throws "is also an attribute" KindTable([:socket, :class])
        @test_throws "cannot be told apart" KindTable([:socket, :class])
        @test_throws "reserved structural word" KindTable([:socket, :contains])
        @test_throws "reserved structural word" KindTable([:root])
        @test_throws "reserved structural word" KindTable([:kinds])
        @test_throws "`socket` is listed twice" KindTable([:socket, :socket])
    end

    @testset "every clash is reported together, not one per run" begin
        message = try
            KindTable([:socket, :class, :contains])
            ""
        catch exception
            exception.msg
        end
        @test occursin("`class`", message)
        @test occursin("`contains`", message)
    end
end

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "a kind's level threw a bare `KeyError` for an undeclared kind" begin
    table = KindTable([:socket, :block])
    @test_throws ArgumentError kind_level(table, NodeKind(:nonesuch))
end

@testset "a duplicated reserved kind reported the same clash twice" begin
    message = try
        KindTable([:contains, :contains])
        ""
    catch exception
        sprint(showerror, exception)
    end
    @test count(!isnothing, findall("is a reserved structural word", message)) == 1
end

@testset "equal kind tables collapsed in a Set: `==` was defined without `hash`" begin
    table = KindTable([:socket, :block])
    @test length(Set([table, KindTable([:socket, :block])])) == 1
end

@testset "a kind listed three times reported the same problem twice" begin
    problem = "`socket` is listed twice"
    message = try
        KindTable([:socket, :socket, :socket])
        ""
    catch exception
        exception.msg
    end
    @test occursin(problem, message)
    @test length(findall(problem, message)) == 1
end

@testset "a kind table could be built from a vector without being checked" begin
    # Without its validating constructor, the generated one would accept a
    # `Vector{Symbol}` as the field, clashes included.
    @test_throws "reserved structural word" KindTable(Symbol[:tree])
end

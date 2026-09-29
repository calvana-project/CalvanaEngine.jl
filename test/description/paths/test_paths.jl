# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    DEFAULT_KIND_TABLE,
    KindTable,
    Node,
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
using CalvanaEngine.Paths: NodePath
using Test

const TABLE = DEFAULT_KIND_TABLE

@testset "paths" begin
    tree = ChipTree(ChipVocabulary())
    socket = add_node!(tree, "", :SOCKET_1, :socket)
    chiplet = add_node!(tree, socket, :COMPUTE, :chiplet)
    component = add_node!(tree, chiplet, :West_Compute, :component)
    block = add_node!(tree, component, :TOP_ROW, :block)
    add_node!(tree, socket, :HBM, :chiplet)

    @testset "parsing" begin
        @test NodePath("A/B").segments == [:A, :B]
        @test !NodePath("A/B").absolute
        @test NodePath("/A/B").absolute
        @test NodePath("/A/B").segments == [:A, :B]
        @test NodePath(:A, :B) == NodePath("A/B")
        @test string(NodePath("/A/B")) == "/A/B"
        @test string(NodePath("A/B")) == "A/B"
        @test_throws "empty segment at position 2" NodePath("A//B")
    end

    @testset "absolute resolution from the tree" begin
        @test resolve_node(tree, "SOCKET_1/COMPUTE") === chiplet
        @test resolve_node(tree, "/SOCKET_1/COMPUTE") === chiplet
        @test resolve_node(tree, "") === tree.root
    end

    @testset "relative paths resolve from the node given" begin
        # This is what a floorplan fragment needs: paths inside it name no ancestor.
        @test resolve_node(chiplet, "West_Compute/TOP_ROW") === block
        @test resolve_node(component, "TOP_ROW") === block
        # An absolute path ignores where it is resolved from.
        @test resolve_node(component, "/SOCKET_1/HBM") ===
            resolve_node(tree, "SOCKET_1/HBM")
    end

    @testset "a fragment's paths resolve at every placement point" begin
        other = add_node!(tree, socket, :EAST, :chiplet)
        east_component = add_node!(tree, other, :West_Compute, :component)
        add_node!(tree, east_component, :TOP_ROW, :block)
        fragment = NodePath("West_Compute/TOP_ROW")
        @test resolve_node(chiplet, fragment) !== resolve_node(other, fragment)
        @test string(NodePath(resolve_node(other, fragment))) ==
            "/SOCKET_1/EAST/West_Compute/TOP_ROW"
    end

    @testset "a missing node reports where the path went wrong" begin
        @test_throws ArgumentError resolve_node(tree, "SOCKET_1/COMPUTE/NOPE")
        @test_throws "no node `NOPE` under `/SOCKET_1/COMPUTE`" resolve_node(
            tree, "SOCKET_1/COMPUTE/NOPE"
        )
        @test_throws "resolved as far as `SOCKET_1/COMPUTE`" resolve_node(
            tree, "SOCKET_1/COMPUTE/NOPE"
        )
        @test_throws "available children are `West_Compute`" resolve_node(
            tree, "SOCKET_1/COMPUTE/NOPE"
        )
    end

    @testset "tryresolve_node returns nothing instead of throwing" begin
        @test tryresolve_node(tree, "SOCKET_1/NOPE") === nothing
        @test tryresolve_node(tree, "SOCKET_1/COMPUTE") === chiplet
    end
end

@testset "a Symbol segment holding `/` built a path that could never resolve" begin
    @test_throws "holds a `/`" NodePath(Symbol("S0/C0"))
    @test_throws "`NodePath(:S0, :C0)`" NodePath(Symbol("S0/C0"))
    @test_throws "cannot be empty" NodePath(:S0, Symbol(""))
    @test NodePath(:S0, :C0) == NodePath("S0/C0")
end

@testset "`NodePath` answered `length` but could not be iterated" begin
    path = NodePath(:A, :B)
    @test collect(path) == [:A, :B]
    @test eltype(NodePath) === Symbol
    @test [segment for segment in path] == [:A, :B]
end

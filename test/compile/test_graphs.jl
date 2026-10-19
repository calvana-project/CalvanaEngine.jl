# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Compile: TileGraph, edges, neighbors, ntiles
using Test

# Two kinds of row, shaped as the rows the adjacency functions return: one for a contact
# between planes, one for a facing within a plane.
const _Overlap = @NamedTuple{a::Int, b::Int, shared::Float64}
const _Facing = @NamedTuple{a::Int, b::Int, span::Float64, gap::Float64}

@testset "TileGraph" begin
    @testset "an empty graph has every Tile and no row" begin
        graph = TileGraph{_Overlap}(11)
        @test ntiles(graph) == 11
        @test isempty(edges(graph))
        @test neighbors(graph, 11) == Int[]
        @test sprint(show, graph) == "TileGraph: 11 Tiles, 0 edges"
    end

    @testset "one generic type gives a distinct type per kind of row" begin
        @test TileGraph{_Overlap} !== TileGraph{_Facing}
        @test eltype(edges(TileGraph{_Facing}(2))) === _Facing
    end

    @testset "rows are built over time and kept in the order added" begin
        graph = TileGraph{_Overlap}(11)
        @test push!(graph, (a=6, b=8, shared=28.0)) === graph
        @test append!(graph, [(a=1, b=7, shared=16.0), (a=1, b=9, shared=8.0)]) === graph
        @test [(row.a, row.b) for row in edges(graph)] == [(6, 8), (1, 7), (1, 9)]
    end

    @testset "several rows may join one pair, and each is kept" begin
        # One facing seen in two parts past a blocker is two rows, not one.
        graph = TileGraph{_Facing}(3)
        append!(graph, [(a=1, b=3, span=1.0, gap=2.0), (a=1, b=3, span=1.5, gap=2.0)])
        @test length(edges(graph, 1)) == 2
        @test neighbors(graph, 1) == [3]
    end

    @testset "a row is stored once and found from either end" begin
        graph = TileGraph{_Overlap}(11)
        push!(graph, (a=1, b=7, shared=16.0))
        @test edges(graph, 1) == edges(graph, 7) == [(a=1, b=7, shared=16.0)]
        @test length(edges(graph)) == 1
    end

    @testset "the rows of one Tile come in the order added, from both ends" begin
        graph = TileGraph{_Overlap}(11)
        append!(
            graph,
            [(a=2, b=7, shared=6.0), (a=1, b=7, shared=16.0), (a=7, b=11, shared=50.0)],
        )
        @test [(row.a, row.b) for row in edges(graph, 7)] == [(2, 7), (1, 7), (7, 11)]
    end

    @testset "neighbours are sorted and unique" begin
        graph = TileGraph{_Overlap}(11)
        append!(
            graph,
            [
                (a=9, b=1, shared=1.0),
                (a=1, b=7, shared=1.0),
                (a=1, b=7, shared=2.0),
                (a=4, b=1, shared=1.0),
            ],
        )
        @test neighbors(graph, 1) == [4, 7, 9]
    end

    @testset "a row naming no Tile of the graph is refused, the graph unchanged" begin
        graph = TileGraph{_Overlap}(11)
        @test_throws ArgumentError push!(graph, (a=1, b=12, shared=1.0))
        @test_throws ArgumentError push!(graph, (a=0, b=3, shared=1.0))
        @test isempty(edges(graph))
    end

    @testset "a row joining a Tile to itself is refused" begin
        @test_throws ArgumentError push!(TileGraph{_Overlap}(3), (a=2, b=2, shared=1.0))
    end

    @testset "append! keeps the rows before the one refused" begin
        graph = TileGraph{_Overlap}(3)
        @test_throws ArgumentError append!(
            graph, [(a=1, b=2, shared=1.0), (a=1, b=4, shared=1.0)]
        )
        @test length(edges(graph)) == 1
    end

    @testset "a row of another kind is refused" begin
        @test_throws MethodError push!(TileGraph{_Overlap}(3), (a=1, b=2))
    end

    @testset "asking about a number that is no Tile throws BoundsError" begin
        graph = TileGraph{_Overlap}(3)
        @test_throws BoundsError neighbors(graph, 4)
        @test_throws BoundsError edges(graph, 0)
    end

    @testset "a row type needs to be concrete, with fields a and b" begin
        @test_throws ArgumentError TileGraph{@NamedTuple{from::Int,to::Int}}(3)
        @test_throws ArgumentError TileGraph{NamedTuple}(3)
        @test_throws ArgumentError TileGraph{_Overlap}(-1)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Stack: ChipStack, Layer, Material
using CalvanaEngine.Vocabulary: ChipVocabulary
using Test

@testset "chip description" begin
    @testset "a description holds the vocabulary, the tree and the stack" begin
        vocabulary = ChipVocabulary()
        tree = ChipTree(vocabulary)
        stack = ChipStack()
        description = ChipDescription(vocabulary, tree, stack)
        @test description.vocabulary === vocabulary
        @test description.tree === tree
        @test description.stack === stack
    end

    @testset "from a tree alone, the vocabulary is the tree's and the stack empty" begin
        tree = ChipTree(ChipVocabulary())
        description = ChipDescription(tree)
        @test description.vocabulary === tree.vocabulary
        @test isempty(description.stack.layers)
    end

    @testset "a tree built against another vocabulary object is refused" begin
        # Equal is not enough: a non-strict declaration would reach only one of the two.
        tree = ChipTree(ChipVocabulary())
        @test_throws "another vocabulary object" ChipDescription(
            ChipVocabulary(), tree, ChipStack()
        )
    end

    @testset "equal descriptions are equal and hash alike" begin
        text = """
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
        stack:
          - layer: DIE
            material: silicon
            thickness: 0.7
            datum: true
        tree:
          - socket: S0
        """
        @test parse_config(text) == parse_config(text)
        @test hash(parse_config(text)) == hash(parse_config(text))
        @test parse_config(text) != parse_config(replace(text, "0.7" => "0.8"))
        @test parse_config(text) != parse_config(replace(text, "S0" => "S1"))
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree: NodeKind
using Test

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

"""
    _symbol_literals(expression) -> Vector{Symbol}

Return every quoted `Symbol` written in `expression`, in the order they appear. A field name
after a dot, as in `NODE.contains`, is a reference rather than a spelling, and is skipped.
"""
function _symbol_literals(expression)
    found = Symbol[]
    walk(node::QuoteNode) = node.value isa Symbol && push!(found, node.value)
    walk(node::Expr) = foreach(walk, node.head === :. ? node.args[1:1] : node.args)
    walk(_) = nothing
    walk(expression)
    return found
end

@testset "a word was spelled in two places, so renaming it took two edits" begin
    source = joinpath(pkgdir(CalvanaEngine), "src", "description", "grammar", "Grammar.jl")
    words = _symbol_literals(Meta.parseall(read(source, String)))
    @test !isempty(words)
    @test allunique(words)
end

@testset "a key is read by its role, whatever it is spelled" begin
    @test CalvanaEngine.Grammar.PLACEMENT.target === :of
    @test CalvanaEngine.Grammar.SITE.template === :from
    @test map(String, CalvanaEngine.Grammar.SITE).template == "from"
    # A word two groups share is one value, so the groups cannot drift apart.
    @test CalvanaEngine.Grammar.LAYER.contains === CalvanaEngine.Grammar.NODE.contains
    @test CalvanaEngine.Grammar.VOCABULARY.voltage_domains ===
        CalvanaEngine.Grammar.DOCUMENT.voltage_domains
end

@testset "the root kind was spelled out in Tree instead of taken from Grammar" begin
    @test CalvanaEngine.Tree.ROOT_KIND == NodeKind(CalvanaEngine.Grammar.ROOT)
end

@testset "a layer's name was spelled once per document, so the two could drift apart" begin
    @test CalvanaEngine.Grammar.LAYER.name === CalvanaEngine.Grammar.STACK_LAYER.name
    @test CalvanaEngine.Grammar.INTERFACE.material ===
        CalvanaEngine.Grammar.STACK_LAYER.material
end

@testset "a kind could take a word the stack spends on structure" begin
    for word in (:materials, :stack, :layer, :thickness, :datum, :interface, :conductivity)
        @test CalvanaEngine.Grammar.isreserved(word)
    end
end

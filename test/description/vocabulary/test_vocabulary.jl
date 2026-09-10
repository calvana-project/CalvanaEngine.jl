# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Vocabulary:
    ATTRIBUTE_TYPES,
    ChipVocabulary,
    Class,
    ClockDomain,
    VoltageDomain,
    attribute_keys,
    attribute_type,
    declare!,
    isattribute,
    isdeclared,
    _symbol_tag,
    resolve,
    declared_symbols,
    validate_attribute
using Test

@testset "typed symbols" begin
    @testset "one type per kind, not per instance" begin
        @test VoltageDomain(:VC2) isa VoltageDomain
        @test VoltageDomain(:VC3) isa VoltageDomain
        @test typeof(VoltageDomain(:VC2)) === typeof(VoltageDomain(:VC3))
        @test VoltageDomain(:VC2) == VoltageDomain(:VC2)
        @test VoltageDomain(:VC2) != VoltageDomain(:VC3)
    end

    @testset "the type enforces the kind" begin
        # A field typed ::VoltageDomain cannot receive a clock domain.
        @test !(ClockDomain(:CD1) isa VoltageDomain)
        @test_throws MethodError convert(VoltageDomain, ClockDomain(:CD1))
        @test eltype(VoltageDomain[VoltageDomain(:VC2)]) === VoltageDomain
    end

    @testset "layout" begin
        # These wrap a `Symbol`, which is not `isbits`, so neither are they. What the layout
        # argument actually rests on is that they are concrete and pointer-sized, which holds.
        @test isconcretetype(VoltageDomain)
        @test sizeof(VoltageDomain) == sizeof(Ptr{Nothing})
        @test fieldcount(VoltageDomain) == 1
    end

    @testset "_symbol_tag" begin
        @test _symbol_tag(VoltageDomain) === :VoltageDomain
        @test _symbol_tag(ClockDomain) === :ClockDomain
        @test _symbol_tag(Class) === :Class
    end
end

@testset "strict vocabulary" begin
    vocabulary = ChipVocabulary()
    @test vocabulary.strict
    @test vocabulary.warn_conflicts

    @testset "rejects an undeclared symbol" begin
        @test_throws ArgumentError resolve(vocabulary, VoltageDomain, :VC2)
        # The message must name the kind and the symbol, not merely fail.
        @test_throws "undeclared VoltageDomain `:VC2`" resolve(
            vocabulary, VoltageDomain, :VC2
        )
        @test_throws "declared are none" resolve(vocabulary, VoltageDomain, :VC2)
    end

    @testset "accepts a declared symbol" begin
        @test declare!(vocabulary, VoltageDomain, :VC2) == VoltageDomain(:VC2)
        @test isdeclared(vocabulary, VoltageDomain, :VC2)
        @test isdeclared(vocabulary, VoltageDomain(:VC2))
        @test resolve(vocabulary, VoltageDomain, :VC2) == VoltageDomain(:VC2)
    end

    @testset "declaring twice is a no-op" begin
        declare!(vocabulary, VoltageDomain, :VC2)
        @test declared_symbols(vocabulary, VoltageDomain) == [:VC2]
    end

    @testset "kinds are separate namespaces" begin
        @test !isdeclared(vocabulary, ClockDomain, :VC2)
        @test_throws "undeclared ClockDomain `:VC2`" resolve(vocabulary, ClockDomain, :VC2)
    end

    @testset "the message lists what is declared" begin
        declare!(vocabulary, VoltageDomain, :VC3)
        @test_throws "`:VC2`, `:VC3`" resolve(vocabulary, VoltageDomain, :VC_2)
    end
end

@testset "non-strict vocabulary" begin
    vocabulary = ChipVocabulary(; strict=false)

    @testset "registers an undeclared symbol, warning once" begin
        @test_logs (:warn, r"registering undeclared VoltageDomain `:VC2`") resolve(
            vocabulary, VoltageDomain, :VC2
        )
        @test isdeclared(vocabulary, VoltageDomain, :VC2)
        # Second use of the same symbol is silent: the warning is per symbol registered.
        @test_logs resolve(vocabulary, VoltageDomain, :VC2)
        @test_logs resolve(vocabulary, VoltageDomain, :VC2)
    end

    @testset "a different symbol warns again" begin
        @test_logs (:warn, r"registering undeclared VoltageDomain `:VC_2`") resolve(
            vocabulary, VoltageDomain, :VC_2
        )
        # This is the typo case the warning exists for: both now exist.
        @test declared_symbols(vocabulary, VoltageDomain) == [:VC2, :VC_2]
    end

    @testset "each kind warns independently" begin
        @test_logs (:warn, r"registering undeclared ClockDomain `:VC2`") resolve(
            vocabulary, ClockDomain, :VC2
        )
    end
end

@testset "the attribute namespace belongs to the engine" begin
    vocabulary = ChipVocabulary()

    @testset "every key is built in, with its value type" begin
        @test attribute_type(:class) === Class
        @test attribute_type(:voltage_domain) === VoltageDomain
        @test attribute_type(:clock_domain) === ClockDomain
        @test attribute_type(:power_model) === PowerModel
        @test attribute_type(:subdivision) === Subdivision
        @test attribute_keys() == sort!(collect(keys(ATTRIBUTE_TYPES)))
    end

    @testset "an unrecognised key is a typo, not a new attribute" begin
        @test_throws "unknown attribute `powr_model`" attribute_type(:powr_model)
        @test_throws "`:power_model`" attribute_type(:powr_model)
        @test_throws "not declarable" attribute_type(:powr_model)
    end

    @testset "validates values against the built-in type" begin
        declare!(vocabulary, Class, :core)
        @test validate_attribute(vocabulary, :class, Class(:core)) == Class(:core)
        @test_throws "expects a value of type `$(Class)`" validate_attribute(
            vocabulary, :class, :core
        )
    end

    @testset "a typed-symbol value is checked against the vocabulary too" begin
        # An attribute must not be able to smuggle in an undeclared symbol.
        @test_throws "undeclared Class `:cache`" validate_attribute(
            vocabulary, :class, Class(:cache)
        )
    end
end

@testset "the vocabulary's own namespaces are disjoint" begin
    # Item 14 rests on this: kinds are checked against these two sets, so the two sets had
    # better not overlap each other either.
    @test isempty(intersect(keys(ATTRIBUTE_TYPES), Grammar.RESERVED_WORDS))

    # Every attribute value is a declared symbol. A key whose value were a bare `Symbol` or
    # `Int` would be the one place a typo could pass under `strict`, which is the failure the
    # vocabulary exists to prevent.
    @test all(T -> T <: AbstractTypedSymbol, values(ATTRIBUTE_TYPES))
    @test Grammar.isreserved(:contains)
    @test Grammar.isreserved(:tree)
    @test Grammar.isreserved(:root)
    @test !Grammar.isreserved(:chiplet)

    # The grammar is written once and the reserved set is derived from it. If a key were ever
    # added to one of the lists and forgotten in the set, the format would accept a word the
    # kind check still believed was free — silently, until a description collided with it.
    @test all(in(Grammar.RESERVED_WORDS), Grammar.DOCUMENT_SECTIONS)
    @test all(in(Grammar.RESERVED_WORDS), Grammar.VOCABULARY_KEYS)
    @test all(in(Grammar.RESERVED_WORDS), Grammar.NODE_KEYS)
    @test all(in(Grammar.RESERVED_WORDS), Grammar.DOMAIN_KEYS)
    @test all(in(Grammar.RESERVED_WORDS), Grammar.SELECTION_KEYS)

    # The format reader's `String` views must be exactly the grammar, not a second copy.
    @test Format.DOCUMENT_SECTIONS == String.(Grammar.DOCUMENT_SECTIONS)
    @test Format.VOCABULARY_KEYS == String.(Grammar.VOCABULARY_KEYS)
    @test Format.SELECTION_KEYS == Set(String.(Grammar.SELECTION_KEYS))
    @test Format.CONTAINS_KEY == String(Grammar.CONTAINS)
    @test Format.MATCHING_KEY == String(Grammar.MATCHING)
    @test isattribute(:class)
    @test !isattribute(:chiplet)
end

@testset "two vocabularies with identical declarations compared unequal" begin
    a = ChipVocabulary()
    b = ChipVocabulary()
    declare!(a, VoltageDomain, :VC2)
    declare!(b, VoltageDomain, :VC2)
    @test a == b
    @test length(Set([a, b])) == 1

    declare!(b, VoltageDomain, :VC3)
    @test a != b
    @test ChipVocabulary(; strict=false) != ChipVocabulary(; strict=true)
    @test ChipVocabulary(; warn_conflicts=false) != ChipVocabulary(; warn_conflicts=true)
end

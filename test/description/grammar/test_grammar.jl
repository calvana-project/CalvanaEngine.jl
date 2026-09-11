# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Layout: NodeKind
using CalvanaEngine.Vocabulary: ClockDomain, VoltageDomain
using Test

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "the reader and the key check could disagree if a section were renamed" begin
    # Both sides must come from `Grammar`, so a rename moves them together.
    @test CalvanaEngine.Format.PACKAGE_SECTION == String(CalvanaEngine.Grammar.PACKAGE)
    @test CalvanaEngine.Format.TREE_SECTION == String(CalvanaEngine.Grammar.TREE)
    @test CalvanaEngine.Format.PATH_KEY == String(CalvanaEngine.Grammar.PATH)
    @test CalvanaEngine.Format.KIND_KEY == String(CalvanaEngine.Grammar.KIND)
    @test all(
        section in CalvanaEngine.Format.DOCUMENT_SECTIONS for section in (
            CalvanaEngine.Format.PACKAGE_SECTION,
            CalvanaEngine.Format.TREE_SECTION,
            CalvanaEngine.Format.OVERRIDES_SECTION,
        )
    )
end

@testset "`vocabulary:` keys were checked against Grammar but read by hardcoded string" begin
    # Every key the check accepts must have a derived reader-side view, or a rename in
    # `Grammar` leaves the section validated and silently unread.
    views = Dict(
        CalvanaEngine.Grammar.STRICT => CalvanaEngine.Format.STRICT_KEY,
        CalvanaEngine.Grammar.WARN_CONFLICTS => CalvanaEngine.Format.WARN_CONFLICTS_KEY,
        CalvanaEngine.Grammar.TREE_KINDS => CalvanaEngine.Format.TREE_KINDS_KEY,
        CalvanaEngine.Grammar.PACKAGE_KINDS => CalvanaEngine.Format.PACKAGE_KINDS_KEY,
        CalvanaEngine.Grammar.CLASSES => CalvanaEngine.Format.CLASSES_KEY,
        CalvanaEngine.Grammar.POWER_MODELS => CalvanaEngine.Format.POWER_MODELS_KEY,
        CalvanaEngine.Grammar.SUBDIVISIONS => CalvanaEngine.Format.SUBDIVISIONS_KEY,
        CalvanaEngine.Grammar.VOLTAGE_DOMAINS =>
            CalvanaEngine.Format._domain_section(VoltageDomain),
        CalvanaEngine.Grammar.CLOCK_DOMAINS =>
            CalvanaEngine.Format._domain_section(ClockDomain),
    )
    @test Set(keys(views)) == Set(CalvanaEngine.Grammar.VOCABULARY_KEYS)
    @test all(String(key) == view for (key, view) in views)
    @test CalvanaEngine.Format.VOCABULARY_SECTION ==
        String(CalvanaEngine.Grammar.VOCABULARY)
end

@testset "the root kind was spelled out in Layout instead of taken from Grammar" begin
    @test CalvanaEngine.Layout.ROOT_KIND == NodeKind(CalvanaEngine.Grammar.ROOT)
end

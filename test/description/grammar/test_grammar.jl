# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Layout: NodeKind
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

@testset "the root kind was spelled out in Layout instead of taken from Grammar" begin
    @test CalvanaEngine.Layout.ROOT_KIND == NodeKind(CalvanaEngine.Grammar.ROOT)
end

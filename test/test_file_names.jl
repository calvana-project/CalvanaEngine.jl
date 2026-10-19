# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test

@testset "file names" begin
    # On the default filesystems of Windows and macOS, two names that differ only in case
    # are one file, so a checkout keeps one of them. A Linux run never notices, hence a test.
    @testset "no two paths in the package differ only in case" begin
        root = pkgdir(CalvanaEngine)
        skipped = Set([joinpath(root, ".git"), joinpath(root, "docs", "build")])
        paths = String[]
        for (dir, subdirs, files) in walkdir(root)
            filter!(sub -> joinpath(dir, sub) ∉ skipped, subdirs)
            for name in [subdirs; files]
                push!(paths, relpath(joinpath(dir, name), root))
            end
        end
        by_folded = Dict{String,Vector{String}}()
        for path in paths
            push!(get!(Vector{String}, by_folded, lowercase(path)), path)
        end
        @test isempty([group for group in values(by_folded) if length(group) > 1])
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine.Utilities: _as_written
using CalvanaEngine.Thermal.Conductance: PathToBoundary
using Test

@testset "a type or a value is shown as the caller writes it, whatever they imported" begin
    @testset "a package type by its short name, parameters kept" begin
        @test _as_written(CalvanaEngine.Vocabulary.Class) == "Class"
        @test _as_written(Vector{Int}) == "Vector{Int64}"
        @test _as_written(Union{Int,String}) == "Union{Int64, String}"
    end
    @testset "a value with its fields, from its type's own module" begin
        @test _as_written(PathToBoundary(0.5, 0.5)) == "PathToBoundary(0.5, 0.5)"
        @test _as_written((0, 3)) == "(0, 3)"
        @test _as_written("four") == "\"four\""
    end
    @testset "a Typed symbol by its name" begin
        @test _as_written(CalvanaEngine.Vocabulary.Class(:core)) == ":core"
    end
end

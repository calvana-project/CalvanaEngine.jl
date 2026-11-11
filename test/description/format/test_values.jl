# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, HANDLES, ORIENTATIONS, Point
using CalvanaEngine.Format: _emit, _parse_yaml, _read
using CalvanaEngine.Paths: NodePath
using Test

"""Return `value` written by `_emit` and read back as a `T` through YAML."""
_round_trip(T, value) = _read(T, _parse_yaml("value: $(_emit(value))\n")["value"], "a test")

@testset "values" begin
    @testset "every value written reads back as itself" begin
        for orientation in ORIENTATIONS
            @test _round_trip(typeof(orientation), orientation) === orientation
        end
        for handle in HANDLES
            @test _read(typeof(handle), String(Symbol(handle)), "a test") === handle
        end
        for path in (NodePath("/S0/C0"), NodePath("C0"), NodePath("/"))
            @test _round_trip(NodePath, path) == path
        end
        for name in (Class(:core), VoltageDomain(:NO), PowerModelType(:true_))
            @test _round_trip(typeof(name), name) == name
        end
        @test _round_trip(Point, Point(6, 1.5)) == Point(6, 1.5)
        @test _round_trip(AARect, AARect(0, 0.5, 3, 5)) == AARect(0, 0.5, 3, 5)
        for region in
            (AARegion(), _box(0, 0, 3, 5), AARect(0, 0, 2, 6) ∪ AARect(2, 0, 8, 8))
            @test _round_trip(AARegion, region) == region
        end
        for flag in (true, false)
            @test _round_trip(Bool, flag) === flag
        end
    end

    @testset "a name YAML would read as something else is quoted" begin
        for word in ("NO", "true", "off", "~", "1abc", "*glob")
            @test _round_trip(String, word) == word
        end
    end

    @testset "an error names where the value was written" begin
        @test_throws "the `origin:` of `A`" _read(Point, [1], "the `origin:` of `A`")
        @test_throws "is the boolean `true`, not a number" _read(Real, true, "x")
        @test_throws "is the boolean `true`, not a name" _read(String, true, "x")
    end
end

# Tests below are named for the defect they pin.

@testset "an infinity was written as `Inf`, which YAML reads back as a string" begin
    @test _emit(Inf) == ".inf"
    @test _round_trip(Real, Inf) == Inf
    @test _round_trip(Real, -Inf) == -Inf
    @test isnan(_round_trip(Real, NaN))
end

@testset "a whole number too large for an `Int` was converted to one, which threw" begin
    @test _round_trip(Real, 1e20) == 1e20
    @test _emit(6.0) == "6"
    @test _emit(2.0^53) == "9007199254740992"
end

@testset "a bare number was read as a name, so `socket: 010` named the node `8`" begin
    @test_throws "is the number `8`, not a name" parse_config("tree:\n  - socket: 010\n")
    @test_throws "is the number `4.5`, not a name" _read(String, 4.5, "x")
    @test parse_config("tree:\n  - socket: \"010\"\n").tree.root.children[1].name ===
        Symbol("010")
    @test _round_trip(String, "8") == "8"
end

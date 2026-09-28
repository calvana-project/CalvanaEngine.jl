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
        for name in (Class(:core), VoltageDomain(:NO), PowerModel(:true_))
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

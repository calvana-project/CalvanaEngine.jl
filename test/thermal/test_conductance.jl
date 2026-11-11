# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine.Geometry: Coincident, Y_AXIS
using CalvanaEngine.Thermal.Conductance:
    AbstractConductanceModel, OneDimensional, PathToBoundary, validate_conductance_model
using Test

import CalvanaEngine.Thermal.Conductance: lateral_conductance, vertical_conductance

"""A conductance model with no methods."""
struct _Unfinished <: AbstractConductanceModel end

"""A conductance model answering in an integer."""
struct _Counting <: AbstractConductanceModel end
lateral_conductance(::_Counting, edge, a, b) = 1
vertical_conductance(::_Counting, edge, a, b, interface) = 1

"""One *Tile* as a conductance model is passed it, in SI."""
function _model_tile(;
    centroid=(0.0, 0.0), thickness=1e-3, conductivity=100.0, coupling=1.0, boundary=false
)
    return (;
        centroid,
        area=1e-6,
        thickness,
        conductivity,
        density=1.0,
        specific_heat=1.0,
        coupling,
        boundary,
    )
end

@testset "conductance models" begin
    @testset "the default model passes its own check" begin
        @test validate_conductance_model(OneDimensional()) === OneDimensional()
    end

    @testset "PathToBoundary passes the check, and refuses weights it cannot use" begin
        @test validate_conductance_model(PathToBoundary()) === PathToBoundary()
        @test PathToBoundary() === PathToBoundary(1.0, 0.0)
        @test_throws "`origin` is -1" PathToBoundary(; origin=-1)
        @test_throws "`destination` is Inf" PathToBoundary(; destination=Inf)
        @test_throws "both zero" PathToBoundary(; origin=0)
    end

    @testset "PathToBoundary: the lower Tile is the origin, unless it is fixed" begin
        lower = _model_tile(; thickness=2e-3)
        upper = _model_tile(; thickness=4e-3)
        fixed_below = _model_tile(; thickness=1.0, boundary=true)
        edge = (; a=1, b=2, shared=1e-6)
        @test vertical_conductance(PathToBoundary(), edge, lower, upper, nothing) ≈
            1e-6 / (2e-3 / 100)
        @test vertical_conductance(PathToBoundary(), edge, fixed_below, upper, nothing) ≈
            1e-6 / (4e-3 / 100)
    end

    @testset "PathToBoundary: a coupling of 0 conducts nothing, and gives no NaN" begin
        lower = _model_tile(; thickness=2e-3)
        cut = _model_tile(; thickness=4e-3, coupling=0.0)
        edge = (; a=1, b=2, shared=1e-6)
        # the upper Tile, weighed 0: its infinite resistance takes no part
        @test vertical_conductance(PathToBoundary(), edge, lower, cut, nothing) ≈
            1e-6 / (2e-3 / 100)
        # the lower Tile, the origin: nothing passes
        @test vertical_conductance(PathToBoundary(), edge, cut, lower, nothing) == 0
        @test vertical_conductance(OneDimensional(), edge, lower, cut, nothing) == 0
    end

    @testset "a model with no methods is refused, naming the method to add" begin
        @test_throws "`_Unfinished` has no method of `lateral_conductance`" validate_conductance_model(
            _Unfinished()
        )
    end

    @testset "a conductance that is not a Float64 is refused" begin
        @test_throws "`lateral_conductance` returned 1 W/K for `_Counting()`" validate_conductance_model(
            _Counting()
        )
    end

    @testset "lateral: from centroid to Face, across the gap, to the other centroid" begin
        # Two Tiles 2 mm wide, facing over 1 mm across a gap of 1 mm, along y.
        a = _model_tile(; centroid=(0.0, 1e-3))
        b = _model_tile(; centroid=(0.0, 4e-3))
        edge = (; a=1, b=2, axis=Y_AXIS, at=2e-3, span=1e-3, gap=1e-3, label=Coincident)
        @test lateral_conductance(OneDimensional(), edge, a, b) ≈ 100 * 1e-3 * 1e-3 / 3e-3
    end

    @testset "vertical: a fixed temperature is held at its Face" begin
        a = _model_tile(; thickness=2e-3)
        ambient = _model_tile(; thickness=1.0, boundary=true)
        edge = (; a=1, b=2, shared=1e-6)
        @test vertical_conductance(OneDimensional(), edge, a, ambient, nothing) ≈
            1e-6 / (1e-3 / 100)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Catalog: align
using CalvanaEngine.Compile: nstates, ntiles
using CalvanaEngine.Power:
    AbstractStaticModel,
    CMOSActivity,
    CMOSDynamic,
    ExponentialStaticLaw,
    NoStatic,
    PowerModel,
    dynamic_map,
    dynamic_power!,
    static_map,
    static_power!
using CalvanaEngine.Thermal: ChipThermal, steady_state
using CalvanaEngine.Vocabulary: ClockDomain, VoltageDomain
using SparseArrays: sparse, spzeros
using Test

import CalvanaEngine.Power: static_voltage!, static_power!

include("simulation_setup.jl")

# A static power falling as its Tile warms, steeply enough that undamped passes overshoot
# and swing between two temperatures for ever: 0.5 W less per K, per Channel, down to 0.
struct _Falling <: AbstractStaticModel end
static_voltage!(model::_Falling, V) = model
function static_power!(s, ::_Falling, T)
    for i in eachindex(s, T)
        s[i] = max(0.0, 2.0 - 0.5 * (T[i] - 300.0))
    end
    return s
end

# A leakage flat while cold and steep past 330 K, a shape no single exponential has.
struct _Knee <: AbstractStaticModel end
static_voltage!(model::_Knee, V) = model
function static_power!(s, ::_Knee, T)
    for i in eachindex(s, T)
        s[i] = 0.05 * (1 + exp((T[i] - 330.0) / 3.0))
    end
    return s
end

# A leakage of 1e308 W on every Channel: finite, but the heat it brings overflows the solve.
struct _Huge <: AbstractStaticModel end
static_voltage!(model::_Huge, V) = model
static_power!(s, ::_Huge, T) = fill!(s, 1e308)

# A static model that returns no number.
struct _NaNStatic <: AbstractStaticModel end
static_voltage!(model::_NaNStatic, V) = model
static_power!(s, ::_NaNStatic, T) = fill!(s, NaN)

# Leakage on the last Channel only, steep past a knee, so that one Tile moves most.
struct _Last <: AbstractStaticModel end
static_voltage!(model::_Last, V) = model
function static_power!(s, ::_Last, T)
    fill!(s, 0.0)
    s[end] = 0.05 * (1 + exp((T[end] - 330.0) / 3.0))
    return s
end

"""
The stacked chip of `k × k` cores, every core's power model `static` beside `CMOSDynamic`.
"""
function _stacked_with(k, static)
    fixture = _stacked(k)
    library = Dict{Symbol,PowerModel}(:default => PowerModel(CMOSDynamic(), static))
    models = CalvanaEngine.Catalog.align_power_models(fixture.catalog, library)
    return (; fixture..., chip_power=build_power(fixture.chip, models))
end

"""
Every dynamic *Channel* of `chip_power` busy at the same *Activity*.
"""
_busy(chip_power) = (fill(CMOSActivity(1e-9, 0.0, 0.0), size(dynamic_map(chip_power), 2)),)

@testset "steady_state with the static power" begin
    (; chip, catalog, thermal, chip_power) = _stacked(2)
    n, N = nstates(chip), ntiles(chip)
    busy = _busy(chip_power)

    @testset "a converged T is a steady state of the power it causes" begin
        for T_b in (223.15, 318.15), V in (0.6, 1.0, 1.2)
            r = steady_state(thermal, chip_power, 2e9, V, busy, T_b)
            @test r.status === :converged
            @test r.T[(n + 1):end] == fill(T_b, N - n)
            # The power at r.T, held, gives r.T back, to within what the last pass moved.
            p = dynamic_power!(chip_power, [V], [2e9], busy)
            P = dynamic_map(chip_power) * p + static_map(chip_power) * r.static
            @test maximum(abs, steady_state(thermal, P, T_b) - r.T) < 1e-5
            @test r.static == static_power!(chip_power, r.T)
        end
    end

    @testset "with no static power, the steady state of the dynamic power alone" begin
        f = _stacked_with(2, NoStatic())
        r = steady_state(f.thermal, f.chip_power, 2e9, 1.0, _busy(f.chip_power), 318.15)
        p = dynamic_power!(f.chip_power, [1.0], [2e9], _busy(f.chip_power))
        @test r.status === :converged
        @test r.T ≈ steady_state(f.thermal, dynamic_map(f.chip_power) * p, 318.15)
        @test all(iszero, r.static)
    end

    @testset "the leakage only warms: no Tile cooler than under the dynamic power alone" begin
        r = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15)
        p = dynamic_power!(chip_power, [1.2], [2e9], busy)
        cool = steady_state(thermal, dynamic_map(chip_power) * p, 318.15)
        @test all(r.T .>= cool)
        @test maximum(r.T - cool) > 1   # and the leakage matters here
    end

    @testset "the form taking the dynamic power gives what the form taking F does" begin
        r = steady_state(thermal, chip_power, 2e9, 1.0, busy, 318.15)
        p = copy(dynamic_power!(chip_power, [1.0], [2e9], busy))
        @test steady_state(thermal, chip_power, p, 1.0, 318.15) == r
    end

    @testset "F and V by name, aligned, give what one number does" begin
        r = steady_state(thermal, chip_power, 2e9, 1.0, busy, 318.15)
        F = align(catalog, ClockDomain, (CLK=2e9,))
        V = align(catalog, VoltageDomain, (VDD=1.0,))
        @test steady_state(thermal, chip_power, F, V, busy, 318.15) == r
        @test steady_state(thermal, chip_power, F, 1.0, busy, fill(318.15, N - n)) == r
    end

    @testset "a leakage outrunning the cooling is a runaway, its T finite" begin
        r = steady_state(thermal, chip_power, 2e9, 2.0, busy, 318.15)
        @test r.status === :runaway
        @test all(isfinite, r.T)
        @test r.iterations >= 1
        @test any(isinf, r.static) || maximum(r.T) > 1e3
    end

    @testset "a leakage flat while cold and steep past a knee" begin
        f = _stacked_with(2, _Knee())
        cold = steady_state(f.thermal, f.chip_power, 2e9, 1.0, _busy(f.chip_power), 223.15)
        @test cold.status === :converged
        hot = steady_state(f.thermal, f.chip_power, 2e9, 1.2, _busy(f.chip_power), 318.15)
        @test hot.status === :runaway
    end

    @testset "overshooting passes end oscillating; damped, they settle" begin
        f = _stacked_with(2, _Falling())
        values = _busy(f.chip_power)
        r = steady_state(f.thermal, f.chip_power, 2e9, 1.0, values, 223.15; maxiter=200)
        @test r.status === :oscillating
        @test r.iterations == 200
        damped = steady_state(
            f.thermal, f.chip_power, 2e9, 1.0, values, 223.15; relaxation=0.1
        )
        @test damped.status === :converged
    end

    @testset "still climbing at the cap, in one direction, is :max_iterations" begin
        r = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15; maxiter=2)
        @test r.status === :max_iterations
        @test r.iterations == 2
    end

    @testset "a looser tol stops sooner" begin
        tight = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15)
        loose = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15; tol=1e-2)
        @test loose.status === :converged
        @test loose.iterations < tight.iterations
    end

    @testset "steady_state at a constant power takes the boundary as one number" begin
        P = collect(range(0.0, 1.0; length=N))
        @test steady_state(thermal, P, 300.0) ==
            steady_state(thermal, P, fill(300.0, N - n))
    end

    @testset "the start is the steady state of the dynamic power alone" begin
        r = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15; maxiter=1)
        P_dynamic = dynamic_map(chip_power) * dynamic_power!(chip_power, [1.2], [2e9], busy)
        start = steady_state(thermal, P_dynamic, 318.15)
        static_voltage!(chip_power, [1.2])
        P = P_dynamic + static_map(chip_power) * static_power!(chip_power, start)
        @test r.T ≈ steady_state(thermal, P, 318.15)
    end

    @testset "static is a copy the result owns" begin
        r = steady_state(thermal, chip_power, 2e9, 1.0, busy, 318.15)
        kept = copy(r.static)
        steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15)
        @test r.static == kept
    end

    @testset "tol bounds the largest change of any Tile, not of the first" begin
        f = _stacked_with(2, _Last())
        values = _busy(f.chip_power)
        run(maxiter) = steady_state(
            f.thermal, f.chip_power, 2e9, 1.0, values, 318.15; tol=1e-3, maxiter
        )
        r = run(1000)
        @test r.status === :converged
        @test maximum(abs, r.T - run(r.iterations - 1).T) < 1e-3
        @test maximum(abs, run(r.iterations - 1).T - run(r.iterations - 2).T) >= 1e-3
    end

    @testset "a frequency and a voltage of 0, and one pass, are accepted" begin
        @test steady_state(thermal, chip_power, 0.0, 1.0, busy, 318.15).status ===
            :converged
        @test steady_state(thermal, chip_power, 2e9, 0.0, busy, 318.15).status ===
            :converged
        r = steady_state(thermal, chip_power, 2e9, 1.2, busy, 318.15; maxiter=1)
        @test (r.status, r.iterations) === (:max_iterations, 1)
    end

    @testset "a domain no Tile has, nothing in the aligned F, is held unread" begin
        spare = _stacked(2; spare_clock=true)
        F = align(spare.catalog, ClockDomain, (CLK=2e9,))
        @test F[1] === nothing    # AUX, sorted first, which no block uses
        values = _busy(spare.chip_power)
        @test steady_state(spare.thermal, spare.chip_power, F, 1.0, values, 318.15) ==
            steady_state(thermal, chip_power, 2e9, 1.0, busy, 318.15)
    end

    @testset "a finite leakage whose heat overflows is a runaway, its T finite" begin
        f = _stacked_with(2, _Huge())
        r = steady_state(f.thermal, f.chip_power, 2e9, 1.0, _busy(f.chip_power), 318.15)
        @test r.status === :runaway
        @test all(isfinite, r.T)
    end

    @testset "damped passes alternating in direction still converge" begin
        f = _stacked_with(2, _Falling())
        for relaxation in (0.3, 0.4, 0.5)
            r = steady_state(
                f.thermal, f.chip_power, 2e9, 1.0, _busy(f.chip_power), 223.15; relaxation
            )
            @test r.status === :converged
        end
    end

    @testset "a NaN is an error where it first appears, never a runaway" begin
        f = _stacked_with(2, _NaNStatic())
        @test_throws "static Channel 1's power is NaN" steady_state(
            f.thermal, f.chip_power, 2e9, 1.0, _busy(f.chip_power), 318.15
        )
        unknown = (fill(CMOSActivity(NaN, 0.0, 0.0), size(dynamic_map(chip_power), 2)),)
        @test_throws "dynamic Channel 1's power is NaN" steady_state(
            thermal, chip_power, 2e9, 1.0, unknown, 318.15
        )
    end

    @testset "a call refused for its arguments writes nothing into chip_power" begin
        fresh = _stacked(2)
        static_voltage!(fresh.chip_power, [0.7])
        p_before = copy(
            dynamic_power!(fresh.chip_power, [0.7], [1e9], _busy(fresh.chip_power))
        )
        s_before = copy(static_power!(fresh.chip_power, fill(330.0, N)))
        values = _busy(fresh.chip_power)
        for refused in (
            () ->
                steady_state(fresh.thermal, fresh.chip_power, 2e9, 1.0, values, [1.0, 2.0]),
            () -> steady_state(fresh.thermal, fresh.chip_power, 2e9, 1.0, values, NaN),
            () -> steady_state(fresh.thermal, fresh.chip_power, 2e9, 1.0, (), 318.15),
            () -> steady_state(fresh.thermal, fresh.chip_power, [-1.0], 1.0, 318.15),
        )
            @test_throws Exception refused()
            @test fresh.chip_power.p == p_before
            @test static_power!(fresh.chip_power, fill(330.0, N)) == s_before
        end
    end

    @testset "refuses what it cannot use" begin
        other = _stacked(2)
        @test_throws "were built for different chips" steady_state(
            other.thermal, chip_power, 2e9, 1.0, busy, 318.15
        )
        @test_throws "`F` takes one number, or the values by name" steady_state(
            thermal, chip_power, [2e9], 1.0, busy, 318.15
        )
        @test_throws "`V` takes one number, or the values by name" steady_state(
            thermal, chip_power, 2e9, [1.0], busy, 318.15
        )
        @test_throws "`V` takes one number, or the values by name" steady_state(
            thermal, chip_power, zeros(size(dynamic_map(chip_power), 2)), [1.0], 318.15
        )
        @test_throws "`F` was aligned for another chip" steady_state(
            thermal,
            chip_power,
            align(other.catalog, ClockDomain, (CLK=2e9,)),
            1.0,
            busy,
            318.15,
        )
        @test_throws "`F` was aligned for the VoltageDomain names" steady_state(
            thermal,
            chip_power,
            align(catalog, VoltageDomain, (VDD=1.0,)),
            1.0,
            busy,
            318.15,
        )
        for bad in (-1.0, NaN, Inf)
            @test_throws DomainError steady_state(
                thermal, chip_power, bad, 1.0, busy, 318.15
            )
            @test_throws DomainError steady_state(
                thermal, chip_power, 2e9, bad, busy, 318.15
            )
        end
        @test_throws "`V` for domain 1 must be finite" steady_state(
            thermal,
            chip_power,
            2e9,
            align(catalog, VoltageDomain, (VDD=-1.0,)),
            busy,
            318.15,
        )
        for tol in (0.0, -1.0, NaN)
            @test_throws DomainError steady_state(
                thermal, chip_power, 2e9, 1.0, busy, 318.15; tol
            )
        end
        @test_throws DomainError steady_state(
            thermal, chip_power, 2e9, 1.0, busy, 318.15; maxiter=0
        )
        for relaxation in (0.0, 1.5, NaN)
            @test_throws DomainError steady_state(
                thermal, chip_power, 2e9, 1.0, busy, 318.15; relaxation
            )
        end
        channels = size(dynamic_map(chip_power), 2)
        @test_throws "`p_dynamic` holds $(channels + 1) powers" steady_state(
            thermal, chip_power, ones(channels + 1), 1.0, 318.15
        )
        @test_throws "`T_boundary` holds 2 temperatures" steady_state(
            thermal, chip_power, 2e9, 1.0, busy, [318.15, 318.15]
        )
        @test_throws "`T_boundary` holds 0 temperatures" steady_state(
            thermal, chip_power, 2e9, 1.0, busy, Float64[]
        )
        @test_throws "`p_dynamic` holds 0 powers" steady_state(
            thermal, chip_power, Float64[], 1.0, 318.15
        )
        for bad in (0.0, -10.0, NaN, Inf)
            @test_throws "`T_boundary` must be finite and above 0 K" steady_state(
                thermal, chip_power, 2e9, 1.0, busy, bad
            )
        end
        for bad in (-1.0, NaN, Inf)
            @test_throws "`p_dynamic` for dynamic Channel 1 must be finite" steady_state(
                thermal, chip_power, [bad], 1.0, 318.15
            )
        end
        @test_throws "`values` holds 2 vectors of Activity values" steady_state(
            thermal, chip_power, 2e9, 1.0, (busy[1], busy[1]), 318.15
        )
        @test_throws "`values` holds 0 Activity values for model 1" steady_state(
            thermal, chip_power, 2e9, 1.0, (CMOSActivity[],), 318.15
        )
        @test_throws "`values` for model 1 must be a vector of CMOSActivity" steady_state(
            thermal, chip_power, 2e9, 1.0, ([1.0],), 318.15
        )
        # Two states joined to each other and to nothing else: their heat has nowhere to go.
        closed = ChipThermal(
            sparse([-1.0 1.0; 1.0 -1.0]),
            sparse([1.0 0.0; 0.0 1.0]),
            spzeros(2, 0),
            [1.0, 1.0],
            chip,
        )
        @test_throws "the chip has no Boundary Tile" steady_state(
            closed, chip_power, 2e9, 1.0, busy, Float64[]
        )
    end
end

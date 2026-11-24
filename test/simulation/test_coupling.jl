# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Compile: nstates, ntiles
using CalvanaEngine.Power: dynamic_map, static_power!, static_voltage!
using CalvanaEngine.Simulation:
    CrankNicolson, ExplicitCoupling, ForwardEuler, ThetaCoupling, ZeroOrderHold, discretize
using CalvanaEngine.Simulation: _Blend, _advance!, _couple!, _held_input!, _largest_change
using LinearAlgebra: norm
using Random: Xoshiro
using Test

include("simulation_setup.jl")

@testset "coupling" begin
    (; chip, thermal, chip_power) = _stacked(2)
    n, N = nstates(chip), ntiles(chip)
    static_voltage!(chip_power, [0.9])
    rng = Xoshiro(2)
    p = rand(rng, size(dynamic_map(chip_power), 2))
    # hot, so that leakage changes much within a step
    T = vcat(358.15 .+ 40 .* rand(rng, n), fill(318.15, N - n))
    work() = (zeros(n), zeros(n), zeros(n))

    for method in (CrankNicolson(), ForwardEuler(), ZeroOrderHold(; mask=true))
        discrete = discretize(thermal, chip_power, 1e-3; method)
        u = _held_input!(zeros(n), discrete, p, T[(n + 1):end])
        x = T[1:n]
        step(s) = _advance!(zeros(n), discrete, x, u, s, zeros(n))
        at(states) = vcat(states, T[(n + 1):end])
        couple(coupling) = (
            x_next=first(work());
            s=copy(_couple!(x_next, coupling, discrete, chip_power, T, u, work()[2:3]...));
            (; x_next, s)
        )

        @testset "ExplicitCoupling takes the power at the step's start, $method" begin
            (; x_next, s) = couple(ExplicitCoupling())
            @test s == static_power!(chip_power, T)
            @test x_next == step(s)
        end

        @testset "ThetaCoupling with θ = 0 is the explicit step, $method" begin
            @test couple(ThetaCoupling(0; passes=3)).x_next ==
                couple(ExplicitCoupling()).x_next
        end

        @testset "one midpoint pass takes the power halfway to the predicted end, $method" begin
            predicted = couple(ExplicitCoupling()).x_next
            s = copy(static_power!(chip_power, at((x + predicted) / 2)))
            got = couple(ThetaCoupling(0.5))
            @test got.s ≈ s rtol = 1e-14
            @test got.x_next ≈ step(s) rtol = 1e-14
        end

        @testset "the passes converge to the step's own fixed point, $method" begin
            (; x_next, s) = couple(ThetaCoupling(0.5; passes=50, tol=1e-12))
            again = step(static_power!(chip_power, at((x + x_next) / 2)))
            @test norm(again - x_next, Inf) < 1e-12    # the tol it was given
            @test x_next == step(s)    # the power returned is the one the step used
        end

        @testset "a pass that changes nothing by tol ends the corrections, $method" begin
            @test couple(ThetaCoupling(0.5; passes=5, tol=Inf)).x_next ==
                couple(ThetaCoupling(0.5; passes=1)).x_next
            @test couple(ThetaCoupling(0.5; passes=5)).x_next !=
                couple(ThetaCoupling(0.5; passes=1)).x_next
            # a tol between the second and the third pass's change stops after the third
            x_after(passes) = couple(ThetaCoupling(0.5; passes)).x_next
            change(k) = _largest_change(x_after(k), x_after(k - 1))
            tol = sqrt(change(2) * change(3))
            @test couple(ThetaCoupling(0.5; passes=10, tol)).x_next == x_after(3)
        end
    end

    # The local error of one step falls as dt² for the explicit coupling and as dt³ for the
    # midpoint, so halving dt divides it by 4 and by 8; measured 3.99 and 8.00 at 1e-5.
    @testset "each coupling's one-step error falls with dt as its order says" begin
        converged = ThetaCoupling(0.5; passes=50, tol=1e-13)
        function stepped(coupling, dt; parts=1)
            discrete = discretize(thermal, chip_power, dt / parts; method=ZeroOrderHold())
            u = _held_input!(zeros(n), discrete, p, T[(n + 1):end])
            Tk, x_next = copy(T), zeros(n)
            for _ in 1:parts
                _couple!(x_next, coupling, discrete, chip_power, Tk, u, zeros(n), zeros(n))
                Tk[1:n] .= x_next
            end
            return x_next
        end
        # against the converged midpoint over the same step cut in 64
        one_step_error(coupling, dt) =
            norm(stepped(coupling, dt) - stepped(converged, dt; parts=64), Inf)
        for (coupling, ratio) in ((ExplicitCoupling(), 4), (ThetaCoupling(0.5), 8))
            halved = one_step_error(coupling, 1e-5) / one_step_error(coupling, 5e-6)
            @test halved ≈ ratio rtol = 0.025
        end
    end

    @testset "the blend leaves the Boundary Tiles' temperatures as they are" begin
        y = 400 .+ rand(rng, n)
        blend = _Blend(T, y, 0.25)
        @test length(blend) == N
        @test blend[1:n] ≈ 0.75 .* T[1:n] .+ 0.25 .* y
        @test blend[(n + 1):end] == T[(n + 1):end]
    end

    @testset "a coupled step leaves the temperatures it is given as they were" begin
        discrete = discretize(thermal, chip_power, 1e-3; method=CrankNicolson())
        u = _held_input!(zeros(n), discrete, p, T[(n + 1):end])
        before = copy(T)
        _couple!(
            zeros(n),
            ThetaCoupling(0.5; passes=2),
            discrete,
            chip_power,
            T,
            u,
            work()[2:3]...,
        )
        @test T == before
    end

    @testset "a coupled step allocates nothing" begin
        x_next, w, y = work()
        for method in (CrankNicolson(), ForwardEuler(), ZeroOrderHold(; mask=true))
            discrete = discretize(thermal, chip_power, 1e-3; method)
            u = _held_input!(zeros(n), discrete, p, T[(n + 1):end])
            for coupling in (ExplicitCoupling(), ThetaCoupling(0.5; passes=3, tol=1e-9))
                _couple!(x_next, coupling, discrete, chip_power, T, u, w, y)
                @test (@allocated _couple!(
                    x_next, coupling, discrete, chip_power, T, u, w, y
                )) == 0
            end
        end
    end

    @testset "a θ outside the step, and a negative passes or tol, are refused" begin
        for θ in (-0.1, 1.1, NaN)
            @test_throws "`θ` must be in [0, 1]" ThetaCoupling(θ)
        end
        @test_throws "`passes` must not be negative" ThetaCoupling(0.5; passes=-1)
        for tol in (-1e-9, NaN)
            @test_throws "`tol` must not be negative" ThetaCoupling(0.5; tol)
        end
        # the edges of each domain are accepted
        @test ThetaCoupling(0; passes=0).passes == 0
        @test ThetaCoupling(1; tol=Inf).tol == Inf
    end

    @testset "show" begin
        @test repr(ExplicitCoupling()) == "ExplicitCoupling()"
        @test repr(ThetaCoupling(0.5; passes=2)) == "ThetaCoupling(0.5; passes=2, tol=0.0)"
        # what it prints builds the same coupling
        @test eval(Meta.parse(repr(ThetaCoupling(0.25; passes=3, tol=1e-6)))) ==
            ThetaCoupling(0.25; passes=3, tol=1e-6)
    end
end

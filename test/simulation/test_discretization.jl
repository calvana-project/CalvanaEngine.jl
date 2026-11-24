# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Catalog: align_power_models
using CalvanaEngine.Compile: compile_chip, nstates, ntiles
using CalvanaEngine.Power: NoStatic, PowerModel, dynamic_map, static_map
using CalvanaEngine.Thermal: ChipThermal, build_thermal, steady_state
using CalvanaEngine.Simulation:
    BackwardEuler,
    AutoDiscretization,
    CrankNicolson,
    ForwardEuler,
    ZeroOrderHold,
    discretize
using CalvanaEngine.Simulation: _advance!, _gershgorin, _held_input!
using LinearAlgebra: Diagonal, eigvals, norm
using SparseArrays: SparseMatrixCSC
using Random: Xoshiro
using Test

# A die of `k × k` cores, each cut in four, on a copper sink through a paste, the sink cut in
# four, the air above it at a fixed temperature: stiff, the die fast and the sink slow.
function _stacked(k)
    blocks = join(
        ("      - {block: C_$(i)_$(j), activity: COMPUTE}" for i in 1:k for j in 1:k), "\n"
    )
    sites = join(
        (
            "      - {path: /S0/C_$(i)_$(j), footprint: [$(2i - 2), $(2j - 2), $(2i), " *
            "$(2j)], subdivision: grid_2x2}" for i in 1:k for j in 1:k
        ),
        "\n",
    )
    description = parse_config("""
        vocabulary:
          voltage_domains: [VDD]
          clock_domains: [CLK]
          power_models: [default]
          activities: [COMPUTE]
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
          paste: {conductivity: 5, density: 2600, specific_heat: 800}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        stack:
          - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
          - layer: SINK
            material: copper
            thickness: 5
            on: DIE
            interface: [{face: bottom, material: paste, thickness: 0.05}]
          - {layer: DIE, material: silicon, thickness: 0.15, datum: true}
        voltage_domains: {VDD: "**"}
        clock_domains: {CLK: "**"}
        power_models: {default: "**"}
        tree:
          - socket: S0
            contains:
        $(blocks)
        """)
    floorplan = parse_floorplan("""
        floorplan:
          - {layer: AMBIENT, extent: [0, 0, $(2k), $(2k)]}
          - {layer: SINK, extent: [0, 0, $(2k), $(2k)], subdivision: grid_2x2}
          - layer: DIE
            extent: [0, 0, $(2k), $(2k)]
            contains:
        $(sites)
        """)
    (; chip, catalog) = compile_chip(description, floorplan)
    chip_power = build_power(chip, align_power_models(catalog, power_model_library()))
    return (; chip, catalog, thermal=build_thermal(chip), chip_power)
end

"""The exact step of `thermal` at `dt`, from the exponential of the augmented matrix."""
function _exact(thermal, dt)
    (; A, B_power, B_boundary) = thermal
    B = Matrix([B_power B_boundary])
    n, m = size(B)
    M = zeros(n + m, n + m)
    M[1:n, 1:n] .= Matrix(A)
    M[1:n, (n + 1):end] .= B
    E = exp(M .* dt)
    return E[1:n, 1:n], E[1:n, (n + 1):end]
end

"""One step of `discrete` from `x`, with `p`, `s` and the boundary held at `T_b`."""
function _step(discrete, x, p, s, T_b)
    u, w, x_next = similar(x), similar(x), similar(x)
    _held_input!(u, discrete, p, T_b)
    return _advance!(x_next, discrete, x, u, s, w)
end

"""The bytes the two step functions allocate, after a warm-up."""
function _allocated(discrete, x, p, s, T_b)
    u, w, x_next = similar(x), similar(x), similar(x)
    _held_input!(u, discrete, p, T_b)
    _advance!(x_next, discrete, x, u, s, w)
    return (@allocated _held_input!(u, discrete, p, T_b)) +
           (@allocated _advance!(x_next, discrete, x, u, s, w))
end

# Every bound below is the figure measured times one margin of 10, on 2026-11-23: ZOH against
# the exponential 9.7e-13; each sparse method against its formula 2.3e-13 at most; masked ZOH
# on a uniform temperature 9.1e-13; a step from the steady state 8.5e-13 at most; and on
# 2026-11-24: masked, a step from the steady state 3.7e-6; the heat a masked step loses or
# gains, against the largest capacity, 2.0e-16.
const HEAT_KEPT = 2.0e-15

@testset "discretization" begin
    (; chip, catalog, thermal, chip_power) = _stacked(2)
    n, N = nstates(chip), ntiles(chip)
    D, S = dynamic_map(chip_power), static_map(chip_power)
    rng = Xoshiro(1)
    p, s = rand(rng, size(D, 2)), rand(rng, size(S, 2))
    T_b = fill(318.15, N - n)
    x = 318.15 .+ 20 .* rand(rng, n)
    methods = (
        ZeroOrderHold(),
        ZeroOrderHold(; mask=true),
        ForwardEuler(),
        BackwardEuler(),
        CrankNicolson(),
    )

    @testset "ZeroOrderHold's step is the exponential of the augmented matrix" begin
        Ad, Bd = _exact(thermal, 1e-4)
        expected = Ad * x + Bd * [D * p + S * s; T_b]
        got = _step(
            discretize(thermal, chip_power, 1e-4; method=ZeroOrderHold()), x, p, s, T_b
        )
        @test norm(got - expected, Inf) < 9.7e-12
    end

    @testset "each sparse method takes the step its formula says" begin
        dt = 1e-4
        P = D * p + S * s
        (; A, B_power, B_boundary, capacity) = thermal
        B = [B_power B_boundary]
        Θ = capacity
        Γ = -(capacity .* A)
        u = [P; T_b]
        expected = Dict(
            ForwardEuler() => x + dt * (A * x + B * u),
            BackwardEuler() =>
                (Matrix(Γ) * dt + Diagonal(Θ)) \ (Θ .* x + dt * Θ .* (B * u)),
            CrankNicolson() =>
                (Matrix(Γ) * dt / 2 + Diagonal(Θ)) \
                ((Diagonal(Θ) - Matrix(Γ) * dt / 2) * x + dt * Θ .* (B * u)),
        )
        for (method, step) in expected
            got = _step(discretize(thermal, chip_power, dt; method), x, p, s, T_b)
            @test norm(got - step, Inf) < 2.3e-12
        end
    end

    @testset "every method keeps the steady state at a constant power, masked to within its drop" begin
        T = steady_state(thermal, D * p + S * s, T_b)
        for method in methods
            discrete = discretize(thermal, chip_power, 1e-4; method)
            moved = norm(_step(discrete, T[1:n], p, s, T_b) - T[1:n], Inf)
            @test moved < (method == ZeroOrderHold(; mask=true) ? 3.7e-5 : 8.5e-12)
        end
    end

    @testset "masked ZeroOrderHold keeps a uniform temperature uniform with no power" begin
        discrete = discretize(thermal, chip_power, 1e-5; method=ZeroOrderHold(; mask=true))
        uniform = fill(318.15, n)
        @test norm(_step(discrete, uniform, zero(p), zero(s), T_b) - uniform, Inf) < 9.1e-12
    end

    @testset "masked ZeroOrderHold stores its step sparse, every conducting pair kept" begin
        # A tolerance of half the diagonal drops every entry the rule allows to drop, so what
        # stays besides the diagonal is the conducting pairs, kept below it.
        discrete = discretize(
            thermal, chip_power, 1e-4; method=ZeroOrderHold(; mask=true, rtol=0.5)
        )
        R = parent(discrete.R)
        @test R isa SparseMatrixCSC
        @test length(R.nzval) < n^2
        A = thermal.A
        @test all(!iszero(discrete.R[i, j]) for i in 1:n, j in 1:n if !iszero(A[i, j]))
    end

    @testset "masked ZeroOrderHold drops the two entries of a pair together, keeping the heat" begin
        exact = discretize(thermal, chip_power, 1e-4; method=ZeroOrderHold())
        for rtol in (1e-7, 0.5)
            masked = discretize(
                thermal, chip_power, 1e-4; method=ZeroOrderHold(; mask=true, rtol)
            )
            R = Matrix(masked.R)
            @test all(iszero(R[i, j]) == iszero(R[j, i]) for i in 1:n, j in 1:n)
            # Σᵢ Cᵢ R[i, j], the heat one kelvin on state j leaves in the chip after a step
            C = thermal.capacity
            @test norm(transpose(C) * R - transpose(C) * Matrix(exact.R), Inf) <
                HEAT_KEPT * maximum(C)
        end
    end

    @testset "masked ZeroOrderHold stores the power sparse, each watt leaving the same heat" begin
        exact = discretize(thermal, chip_power, 1e-4; method=ZeroOrderHold())
        masked = discretize(
            thermal, chip_power, 1e-4; method=ZeroOrderHold(; mask=true, rtol=0.5)
        )
        # One static Channel a Tile, so each column of G_static is one Tile's masked column;
        # the fixture's one dynamic Channel spans every die Tile, so G_dynamic stays full.
        @test parent(masked.G_static) isa SparseMatrixCSC
        @test length(parent(masked.G_static).nzval) < length(masked.G_static)
        C = thermal.capacity
        heat(G) = transpose(C) * Matrix(G)
        for field in (:G_static, :G_dynamic)
            @test norm(heat(getfield(masked, field)) - heat(getfield(exact, field)), Inf) <
                HEAT_KEPT * maximum(C)
        end
    end

    # A method of order k errs by dt^(k+1) in one step, so halving dt divides the error by 4
    # for the Euler steps and by 8 for Crank–Nicolson; measured 3.99 to 4.00 and 8.00.
    @testset "each method's one-step error falls with dt as its order says" begin
        exact(dt) =
            _step(discretize(thermal, chip_power, dt; method=ZeroOrderHold()), x, p, s, T_b)
        error(method, dt) = norm(
            _step(discretize(thermal, chip_power, dt; method), x, p, s, T_b) - exact(dt),
            Inf,
        )
        for (method, ratio) in
            ((ForwardEuler(), 4), (BackwardEuler(), 4), (CrankNicolson(), 8))
            @test error(method, 2e-6) / error(method, 1e-6) ≈ ratio rtol = 0.025
        end
    end

    @testset "the Gershgorin bound is never below the fastest rate" begin
        @test _gershgorin(thermal) >= maximum(-real(eigvals(Matrix(thermal.A))))
    end

    @testset "AutoDiscretization picks by the states, and by dt either side of the bound" begin
        @test discretize(thermal, chip_power, 1e-4).method == ZeroOrderHold(; mask=true)
        sparse_only = AutoDiscretization(; dense_states=0)
        chosen(dt) = discretize(thermal, chip_power, dt; method=sparse_only).method
        bound = 2 / maximum(sum(abs, thermal.A; dims=2))
        @test chosen(0.99 * 0.01 * bound) == ForwardEuler()
        @test chosen(1.01 * 0.01 * bound) == CrankNicolson()
        @test chosen(0.99 * bound) == CrankNicolson()
        @test chosen(1.01 * bound) == BackwardEuler()
    end

    @testset "a step past the bound is warned of, for the methods it harms" begin
        @test_logs (:warn, r"may grow instead of decaying") discretize(
            thermal, chip_power, 1.0; method=ForwardEuler()
        )
        @test_logs (:warn, r"may oscillate as they decay") discretize(
            thermal, chip_power, 1.0; method=CrankNicolson()
        )
        @test_logs discretize(thermal, chip_power, 1e-7; method=ForwardEuler())
        @test_logs discretize(thermal, chip_power, 1e-7; method=CrankNicolson())
        @test_logs discretize(thermal, chip_power, 1.0; method=BackwardEuler())
        @test_logs discretize(thermal, chip_power, 1.0; method=ZeroOrderHold())
    end

    @testset "the step functions allocate nothing" begin
        for method in methods
            discrete = discretize(thermal, chip_power, 1e-4; method)
            @test _allocated(discrete, x, p, s, T_b) == 0
        end
    end

    @testset "the fingerprint follows what was discretized, not which objects" begin
        fingerprint(method=CrankNicolson(); dt=1e-4, t=thermal, c=chip_power) =
            discretize(t, c, dt; method).fingerprint
        a = fingerprint()
        @test length(a) == 64
        rebuilt = _stacked(2)
        @test a == fingerprint(; t=rebuilt.thermal, c=rebuilt.chip_power)
        @test a != fingerprint(; dt=2e-4)
        @test a != fingerprint(BackwardEuler())
        @test fingerprint(ZeroOrderHold()) != fingerprint(ZeroOrderHold(; mask=true))
        heavier = ChipThermal(
            thermal.A, thermal.B_power, thermal.B_boundary, 1.01 .* thermal.capacity, chip
        )
        @test a != fingerprint(; t=heavier)
        cmos = power_model_library()[:default]
        library = Dict{Symbol,PowerModel}(:default => PowerModel(cmos.dynamic, NoStatic()))
        no_leakage = build_power(chip, align_power_models(catalog, library))
        @test a != fingerprint(; c=no_leakage)
    end

    @testset "the step functions leave the model as it was, so simulations may share it" begin
        discrete = discretize(thermal, chip_power, 1e-4; method=CrankNicolson())
        before = deepcopy((
            discrete.R, discrete.G_dynamic, discrete.G_static, discrete.G_boundary
        ))
        _step(discrete, x, p, s, T_b)
        @test before ==
            (discrete.R, discrete.G_dynamic, discrete.G_static, discrete.G_boundary)
    end

    @testset "a step and a method's numbers outside their domain are refused" begin
        for dt in (0.0, -1e-4, NaN, Inf)
            @test_throws DomainError discretize(thermal, chip_power, dt)
        end
        @test_throws "finite step above zero" discretize(thermal, chip_power, 0)
        @test_throws "`rtol` must be finite" ZeroOrderHold(; rtol=-1e-7)
        @test_throws "`atol` must be finite" ZeroOrderHold(; atol=NaN)
        @test_throws "`dense_states` must not be negative" AutoDiscretization(;
            dense_states=-1
        )
        for share in (-0.1, 1.5, NaN)
            @test_throws "`euler_share` must be in [0, 1]" AutoDiscretization(;
                euler_share=share
            )
        end
        # the edges of each domain are accepted
        @test ZeroOrderHold(; rtol=0, atol=0).rtol == 0
        never_euler = AutoDiscretization(; dense_states=0, euler_share=0)
        @test discretize(thermal, chip_power, 1e-9; method=never_euler).method ==
            CrankNicolson()
        @test AutoDiscretization(; euler_share=1).euler_share == 1
    end

    @testset "a thermal model and a power of different chips are refused" begin
        other = _stacked(2)
        @test_throws "built for different chips" discretize(thermal, other.chip_power, 1e-4)
    end

    @testset "show" begin
        @test sprint(show, discretize(thermal, chip_power, 1e-4; method=CrankNicolson())) ==
            "DiscreteThermal: 20 states, dt = 0.0001 s, CrankNicolson()"
        @test repr(ZeroOrderHold(; mask=true)) ==
            "ZeroOrderHold(mask=true, rtol=1.0e-7, atol=1.0e-9)"
    end
end

@testset "a ZeroOrderHold past 2,000 states is warned of" begin
    (; thermal, chip_power) = _stacked(23)
    @test nstates(thermal.chip) > 2_000
    @test_logs (:warn, r"dense matrices") match_mode = :any discretize(
        thermal, chip_power, 1e-4; method=ZeroOrderHold()
    )
end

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
using CalvanaEngine.Simulation:
    DENSE_COLUMNS,
    DENSE_FILL,
    _advance!,
    _gershgorin,
    _masked_power,
    _masked_states,
    _stored
using LinearAlgebra: Diagonal, Transpose, eigvals, norm
using SparseArrays: SparseMatrixCSC, nnz, sparse
using Random: Xoshiro
using Test

include("simulation_setup.jl")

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

"""The bytes the step functions a call runs allocate, after a warm-up."""
function _allocated(discrete, x, p, s, T_b)
    u, u_b, w, x_next = similar(x), similar(x), similar(x), similar(x)
    steps() = (
        _boundary_input!(u_b, discrete, T_b);
        _event_input!(u, discrete, p, u_b);
        _advance!(x_next, discrete, x, u, s, w)
    )
    steps()
    return @allocated steps()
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

    @testset "the mask drops every pair it may, keeping every conducting one" begin
        # A tolerance of half the diagonal drops every entry the rule allows to drop, so what
        # stays besides the diagonal is the conducting pairs, kept below it.
        discrete = discretize(
            thermal, chip_power, 1e-4; method=ZeroOrderHold(; mask=true, rtol=0.5)
        )
        A = thermal.A
        @test all(!iszero(discrete.R[i, j]) for i in 1:n, j in 1:n if !iszero(A[i, j]))
        @test all(
            iszero(discrete.R[i, j]) for i in 1:n, j in 1:n if i != j && iszero(A[i, j])
        )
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

    @testset "the mask drops power entries, each watt leaving the same heat" begin
        exact = discretize(thermal, chip_power, 1e-4; method=ZeroOrderHold())
        masked = discretize(
            thermal, chip_power, 1e-4; method=ZeroOrderHold(; mask=true, rtol=0.5)
        )
        # One static Channel a Tile, so each column of G_static is one Tile's masked column;
        # the fixture's one dynamic Channel spans every die Tile, so G_dynamic stays full.
        @test count(iszero, Matrix(masked.G_static)) > count(iszero, Matrix(exact.G_static))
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
        # the last two are finite and above zero until converted to Float64
        for dt in (0.0, -1e-4, NaN, Inf, BigFloat("1e400"), BigFloat("1e-400"))
            @test_throws DomainError discretize(thermal, chip_power, dt)
        end
        @test_throws "finite step above zero" discretize(thermal, chip_power, 0)
        @test_throws "`rtol` must be finite" ZeroOrderHold(; rtol=-1e-7)
        @test_throws "`atol` must be finite" ZeroOrderHold(; atol=NaN)
        @test_throws "`rtol` must be finite" ZeroOrderHold(; rtol=Inf)
        @test_throws "`dense_states` must not be negative" AutoDiscretization(;
            dense_states=-1
        )
        for share in (-0.1, 1.0, 1.5, NaN)
            @test_throws "`euler_share` must be in [0, 1)" AutoDiscretization(;
                euler_share=share
            )
        end
        # the edges of each domain are accepted
        @test ZeroOrderHold(; rtol=0, atol=0).rtol == 0
        never_euler = AutoDiscretization(; dense_states=0, euler_share=0)
        @test discretize(thermal, chip_power, 1e-9; method=never_euler).method ==
            CrankNicolson()
        @test AutoDiscretization(; euler_share=prevfloat(1.0)).euler_share < 1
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

# Four states in a chain, 1–2–3–4, so that 1–3, 1–4 and 2–4 touch through no conductance.
const _CHAIN = sparse(
    [1, 2, 2, 3, 3, 4, 1, 2, 3, 4], [2, 1, 3, 2, 4, 3, 1, 2, 3, 4], fill(-1.0, 10), 4, 4
)

@testset "the mask on the states judges a pair by its geometric mean" begin
    Ad = [
        1.0 0.01 4e-7 3e-7
        0.01 1.0 0.01 0.0
        1e-8 0.01 1.0 1e-12
        5e-8 0.0 1e-12 1.0
    ]
    # 1–3: the geometric mean 6.3e-8 is below 1e-7, though 4e-7 alone is not: both go, each
    # to its own row's diagonal. 1–4: 1.2e-7, though 5e-8 alone is below: both stay. 3–4
    # touch, so stay however small.
    expected = copy(Ad)
    expected[1, 3] = expected[3, 1] = 0.0
    expected[1, 1] += 4e-7
    expected[3, 3] += 1e-8
    masked = _masked_states(Ad, _CHAIN, ZeroOrderHold(; mask=true, rtol=1e-7, atol=0.0))
    @test Matrix(masked) == expected
end

@testset "the mask on the power judges an entry by its heat, and returns it to its Tile" begin
    capacity = [1.0, 1.0, 1000.0, 1.0]
    G = [
        1.0 0.1 0.0 1e-3 1e-9
        1e-6 1.0 0.1 1e-3 1e-9
        1e-4 0.1 1.0 0.1 1e-9
        1e-3 0.0 0.1 1.0 0.5
    ]
    # Column 1: state 3's entry is small in kelvin but carries 0.1 J a watt, kept; state 2's
    # touches Tile 1, kept; state 4's 1e-3 J goes to Tile 1. Column 4: the largest heat is
    # state 3's, 100 J, so states 1 and 2 go, their 2e-3 J to Tile 4. Columns 2 and 3 drop
    # only zeros. The last column, a Boundary Tile's temperature, is kept whole.
    expected = copy(G)
    expected[4, 1] = 0.0
    expected[1, 1] += 1e-3
    expected[1:2, 4] .= 0.0
    expected[4, 4] += 2e-3
    masked = _masked_power(G, _CHAIN, capacity, ZeroOrderHold(; mask=true, rtol=0.05))
    @test Matrix(masked) == expected
    # each watt's heat kept, measured to 1.4e-14 J, times 10
    @test norm(
        transpose(capacity) * Matrix(masked)[:, 1:4] - transpose(capacity) * G[:, 1:4], Inf
    ) < 1.4e-13
end

@testset "a step matrix is stored dense past a share of nonzero entries, else by rows" begin
    n = 100
    below = sparse(1:n, 1:n, ones(n), n, n)             # a fill of 0.01
    above = sparse(ones(n, n))
    @test _stored(below) isa Transpose{Float64,<:SparseMatrixCSC}
    @test _stored(above) isa Matrix{Float64}
    for M in (below, above)
        @test _stored(M) == M
    end
    edge = sparse([i for i in 1:n for _ in 1:15], [j for _ in 1:n for j in 1:15], 1.0, n, n)
    @test nnz(edge) == DENSE_FILL * n^2 && _stored(edge) isa Transpose
    # a fill between the share and full, and fills of matrices that are not square
    third = sparse(
        [i for i in 1:n for _ in 1:30], [j for _ in 1:n for j in 1:30], 1.0, n, n
    )
    @test _stored(third) isa Matrix
    wide = sparse(1:n, [mod1(i, 20) for i in 1:n], 1.0, n, 20)  # a fill of 0.05
    @test _stored(wide) isa Transpose
    # up to DENSE_COLUMNS columns, dense whatever the fill
    one_a_row(m) = sparse(1:n, [mod1(i, m) for i in 1:n], 1.0, n, m)
    @test _stored(one_a_row(DENSE_COLUMNS)) isa Matrix
    @test _stored(one_a_row(DENSE_COLUMNS + 1)) isa Transpose
end

@testset "discretize stores each step matrix by its fill" begin
    # 68 states: forward Euler's step and its static matrix are mostly zeros; the boundary
    # matrix has one column, and the one dynamic Channel's matrix is one column too.
    (; thermal, chip_power) = _stacked(4)
    discrete = discretize(thermal, chip_power, 1e-5; method=ForwardEuler())
    @test discrete.R isa Transpose
    @test discrete.G_static isa Transpose
    @test discrete.G_boundary isa Matrix
    @test discrete.G_dynamic isa Matrix
end

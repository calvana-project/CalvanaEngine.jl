# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: compile_chip, nstates, ntiles
using CalvanaEngine.Geometry: Super, X_AXIS
using CalvanaEngine.Thermal: ChipThermal, build_thermal, steady_state, time_constants
using CalvanaEngine.Thermal.Conductance:
    AbstractConductanceModel, OneDimensional, PathToBoundary
using LinearAlgebra: Diagonal, issymmetric
using SparseArrays: nonzeros, sparse, spzeros
using Random: Xoshiro
using Test

import CalvanaEngine.Thermal.Conductance: lateral_conductance, vertical_conductance

# A die with two cores, one cut in four, and a memory stack; a copper heatsink on it through
# a paste, cut in four; an ambient above that holds it at a fixed temperature. Lengths in
# millimetres.
const _THERMAL_CHIP = """
    vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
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
        interface: [{face: bottom, material: paste, thickness: 0.1}]
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
    tree:
      - socket: S0
        voltage_domain: VDD
        clock_domain: CLK
        power_model: default
        contains:
          - chiplet: C0
            contains: [{block: CORE_0}, {block: CORE_1}]
          - block: HBM_0
    """

function _thermal_floorplan(coupling=""; sink="")
    return parse_floorplan("""
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 20, 10]}
      - {layer: SINK, extent: [0, 0, 20, 10], subdivision: grid_2x2$(sink)}
      - layer: DIE
        extent: [0, 0, 20, 10]
        $(coupling)
        contains:
          - {path: /S0/C0/CORE_0, footprint: [1, 1, 5, 7]}
          - {path: /S0/C0/CORE_1, footprint: [6, 1, 10, 7], subdivision: grid_2x2}
          - {path: /S0/HBM_0, footprint: [12, 1, 19, 9]}
    """)
end

function _thermal_example(coupling=""; sink="")
    return compile_chip(parse_config(_THERMAL_CHIP), _thermal_floorplan(coupling; sink))
end

"""The running example with a vertical coupling of 0, its warnings checked."""
function _cancelled(coupling=""; sink="")
    return @test_logs (:warn, r"cancels vertical conduction") match_mode = :any _thermal_example(
        coupling; sink
    )
end

"""The conductance between `i`, a state, and `j`, read back from the model."""
function _conductance(model, i, j)
    n = size(model.A, 1)
    j <= n && return model.capacity[i] * model.A[i, j]
    return model.capacity[i] * model.B_boundary[i, j - n]
end

"""A conductance model that records what it is passed and answers as the default does."""
struct _Recorder <: AbstractConductanceModel
    calls::Vector{Any}
end

function lateral_conductance(model::_Recorder, edge, a, b)
    push!(model.calls, (; edge, a, b))
    return lateral_conductance(OneDimensional(), edge, a, b)
end

function vertical_conductance(model::_Recorder, edge, a, b, interface)
    push!(model.calls, (; edge, a, b, interface))
    return vertical_conductance(OneDimensional(), edge, a, b, interface)
end

"""A conductance model answering each call with the next of `values`, in turn."""
struct _Scripted <: AbstractConductanceModel
    values::Vector{Float64}
    next::Base.RefValue{Int}
end

_Scripted(values) = _Scripted(values, Ref(0))

"""Return the next of `model`'s values, from the first again after the last."""
function _answer(model::_Scripted)
    model.next[] = mod1(model.next[] + 1, length(model.values))
    return model.values[model.next[]]
end

lateral_conductance(model::_Scripted, edge, a, b) = _answer(model)
vertical_conductance(model::_Scripted, edge, a, b, interface) = _answer(model)

"""Every number `build_thermal` returned, in one vector."""
function _numbers(model)
    return [
        nonzeros(model.A);
        nonzeros(model.B_power);
        nonzeros(model.B_boundary);
        model.capacity
    ]
end

"""A conductance model whose lateral conductance is negative."""
struct _Insulating <: AbstractConductanceModel end
lateral_conductance(::_Insulating, edge, a, b) = -1.0
vertical_conductance(::_Insulating, edge, a, b, interface) = 1.0

@testset "thermal" begin
    (; chip) = _thermal_example()
    model = build_thermal(chip)
    (; A, B_power, B_boundary, capacity) = model
    n, N = nstates(chip), ntiles(chip)

    @testset "one row per state, a column of power per Tile, one per Boundary Tile" begin
        @test (n, N) == (10, 11)
        @test size(A) == (10, 10)
        @test size(B_power) == (10, 11)
        @test size(B_boundary) == (10, 1)
        @test length(capacity) == 10
    end

    @testset "what a conductance model is passed, in SI" begin
        recorder = _Recorder([])
        build_thermal(chip; conductance=recorder)
        facing = only(
            c for c in recorder.calls if haskey(c, :b) &&
                c.edge ==
                (; a=1, b=2, axis=X_AXIS, at=0.005, span=0.003, gap=0.001, label=Super)
        )
        @test facing.a.centroid == (0.003, 0.004)
        @test facing.a.area ≈ 2.4e-5
        @test facing.a.thickness ≈ 7e-4
        @test facing.a.conductivity == 150
        @test facing.a.density == 2330
        @test facing.a.specific_heat == 700
        @test facing.a.coupling == 1
        @test facing.a.boundary === false
        @test facing.b.centroid == (0.007, 0.0025)
        stacked = only(
            c for
            c in recorder.calls if haskey(c, :interface) && c.edge.a == 1 && c.edge.b == 7
        )
        @test stacked.edge.shared ≈ 1.6e-5
        @test stacked.interface.thickness ≈ 1e-4
        @test stacked.interface.conductivity == 5
        @test stacked.b.thickness ≈ 5e-3
        to_ambient = only(
            c for
            c in recorder.calls if haskey(c, :interface) && (c.edge.a, c.edge.b) == (7, 11)
        )
        @test to_ambient.interface === nothing
        @test to_ambient.b.boundary === true
    end

    @testset "the default model on the running example: each Tile's whole thickness" begin
        @test round(_conductance(model, 1, 2); digits=4) == 0.0788
        @test round(_conductance(model, 1, 7); digits=3) == 0.649
        @test round(_conductance(model, 1, 9); digits=3) == 0.324
        @test _conductance(model, 7, 11) ≈ 4.0
        @test capacity[1] ≈ 2330 * 700 * 24e-6 * 0.7e-3
    end

    @testset "OneDimensional, when asked: half of each Tile's thickness" begin
        halves = build_thermal(chip; conductance=OneDimensional())
        @test round(_conductance(halves, 1, 2); digits=4) == 0.0788
        @test round(_conductance(halves, 1, 7); digits=3) == 0.560
        @test round(_conductance(halves, 1, 9); digits=3) == 0.280
        @test _conductance(halves, 7, 11) ≈ 8.0
        @test halves.capacity == capacity
    end

    @testset "PathToBoundary's weights share the two Tiles' resistances out" begin
        mixed = build_thermal(
            chip; conductance=PathToBoundary(; origin=0.8, destination=0.2)
        )
        r_die, r_sink, r_paste = 0.7e-3 / 150, 5e-3 / 400, 0.1e-3 / 5
        @test _conductance(mixed, 1, 7) ≈ 1.6e-5 / (0.8r_die + r_paste + 0.2r_sink)
        @test _conductance(mixed, 7, 11) ≈ 5e-5 / (0.8r_sink)
    end

    @testset "a coupling divides only its own Tile's resistance" begin
        coupled = build_thermal(
            _thermal_example("vertical_coupling: [{region: [1, 1, 5, 7], value: 2}]").chip
        )
        @test round(_conductance(coupled, 1, 7); digits=3) == 0.716
        @test _conductance(coupled, 2, 7) ≈ _conductance(model, 2, 7)
    end

    @testset "a coupling of 0 cancels vertical conduction, and nothing becomes NaN" begin
        # Over CORE_0: its edges to the heatsink carry nothing; its lateral edges still lead
        # to the heatsink through CORE_1.
        die = build_thermal(
            _cancelled("vertical_coupling: [{region: [1, 1, 5, 7], value: 0}]").chip
        )
        @test _conductance(die, 1, 7) == 0
        @test _conductance(die, 1, 9) == 0
        @test all(isfinite, nonzeros(die.A))
        # Over a heatsink quarter: on the die's edge, the side PathToBoundary weighs 0, so the
        # infinite resistance of a coupling of 0 takes no part; on the quarter's own edge to
        # the ambient, it is the origin, and conducts nothing.
        sink =
            _cancelled(; sink=", vertical_coupling: [{region: [0, 0, 10, 5], value: 0}]").chip
        quarter = build_thermal(sink)
        @test _conductance(quarter, 1, 7) ≈ _conductance(model, 1, 7)
        @test _conductance(quarter, 7, 11) == 0
        @test all(isfinite, nonzeros(quarter.A))
        halves = build_thermal(sink; conductance=OneDimensional())
        @test _conductance(halves, 1, 7) == 0
        @test all(isfinite, nonzeros(halves.A))
    end

    @testset "a coupling of 0 that strands Tiles is refused, naming them" begin
        sealed = _cancelled(;
            sink=", vertical_coupling: [{region: [0, 0, 20, 10], value: 0}]"
        )
        @test_throws "Tiles 1, 2, 3, 4, 5, 6, 7, 8, 9 and 10 reach no Tile held at a fixed" build_thermal(
            sealed.chip
        )
    end

    @testset "the conductances are symmetric and each row of Γ sums to zero" begin
        Γ_ss = -(Diagonal(capacity) * A)
        @test issymmetric(round.(Γ_ss; digits=12))
        @test all(abs.(A * ones(n) + B_boundary * ones(N - n)) .< 1e-9)
    end

    @testset "a hotter Boundary Tile warms the chip" begin
        @test all(>=(0), B_boundary)
        x = -(Matrix(A) \ (B_boundary * [1.0]))
        @test all(≈(1), x)
    end

    @testset "power on a Tile warms it, and power on a Boundary Tile warms nothing" begin
        P = zeros(N)
        P[1] = 1
        x = -(Matrix(A) \ (B_power * P))
        @test round(x[1]; digits=3) == 1.015
        @test iszero(B_power[:, N])
    end

    @testset "the model is a ChipThermal of its chip" begin
        @test model isa ChipThermal
        @test model.chip === chip
        @test sprint(show, model) == "ChipThermal: 10 states, 1 Boundary Tile"
    end

    @testset "steady_state: the states settled at a constant power, the boundaries as given" begin
        P = zeros(N)
        P[1] = 1
        T = steady_state(model, P, [298.15])
        @test length(T) == N
        @test T[N] == 298.15
        # Settled, every watt on a state leaves through the Boundary Tiles: the conductance of
        # state i to boundary b is capacity[i] * B_boundary[i, b].
        outflow = sum(
            capacity[i] * B_boundary[i, b] * (T[i] - T[n + b]) for i in 1:n, b in 1:(N - n)
        )
        @test outflow ≈ sum(P[1:n])
        @test T[1] > T[2] > 298.15
        @test steady_state(model, zeros(N), [300.0]) ≈ fill(300.0, N)
    end

    @testset "steady_state refuses a power or a boundary of the wrong length" begin
        @test_throws DimensionMismatch(
            "`P` holds 10 powers; the chip has 11 Tiles, one power each"
        ) steady_state(model, zeros(N - 1), [298.15])
        @test_throws DimensionMismatch(
            "`T_boundary` holds 2 temperatures; the chip has 1 Boundary Tiles, one temperature each",
        ) steady_state(model, zeros(N), [298.15, 298.15])
    end

    @testset "steady_state has none to give where no Tile is held at a fixed temperature" begin
        # Two states joined to each other and to nothing else: their heat has nowhere to go.
        # The fixture's chip only fills the field, which `steady_state` never reads.
        closed = ChipThermal(
            sparse([-1.0 1.0; 1.0 -1.0]),
            sparse([1.0 0.0; 0.0 1.0]),
            spzeros(2, 0),
            [1.0, 1.0],
            chip,
        )
        @test_throws "the chip has no Boundary Tile: its heat has nowhere to go" steady_state(
            closed, [1.0, 0.0], Float64[]
        )
    end

    @testset "every rate is a decay" begin
        τ = time_constants(model)
        @test length(τ) == n
        @test issorted(τ; rev=true)
        @test round(first(τ); sigdigits=3) == 0.224
        @test round(last(τ); sigdigits=3) == 0.00898
        @test time_constants(A, capacity) == τ
        @test_throws DimensionMismatch time_constants(A, capacity[1:9])
    end

    @testset "whatever a conductance model returns, the model holds no NaN" begin
        # A model is anyone's code, so this tries many: each answers from a seeded draw over
        # every magnitude a Float64 holds, zero and the extremes included. Either `build_thermal`
        # refuses, only because a zero stranded a Tile, or every number it returns is a
        # number; and finite, as long as no conductance reaches 1e300.
        rng = Xoshiro(20261021)
        special = [0.0, -0.0, nextfloat(0.0), 1e-300, 1.0, 1e300, floatmax(Float64)]
        for _ in 1:200
            values = [
                rand(rng) < 0.5 ? rand(rng, special) : 10.0^rand(rng, -300:300) for _ in 1:7
            ]
            result = try
                build_thermal(chip; conductance=_Scripted(values))
            catch problem
                problem
            end
            if result isa Exception
                @test result isa ArgumentError &&
                    occursin("reach no Tile held at a fixed temperature", result.msg)
            else
                @test !any(isnan, _numbers(result))
                maximum(values) <= 1e300 && @test all(isfinite, _numbers(result))
            end
        end
        for bad in (NaN, Inf, -Inf, -1.0, -nextfloat(0.0))
            @test_throws "a conductance must be finite and not negative" build_thermal(
                chip; conductance=_Scripted([1.0, bad])
            )
        end
    end

    @testset "a negative conductance is refused, naming the Tiles" begin
        @test_throws "`lateral_conductance` returned -1.0 W/K between Tiles 1 and 2 for `_Insulating()`" build_thermal(
            chip; conductance=_Insulating()
        )
    end
end

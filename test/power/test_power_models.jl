# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine.Power:
    CMOSActivity,
    CMOSDynamic,
    ExponentialStatic,
    ExponentialStaticLaw,
    NoActivity,
    NoDynamic,
    NoStatic,
    PowerModel,
    activity_type,
    dynamic_power!,
    instantiate,
    static_power!,
    static_voltage!
using Logging: NullLogger, with_logger
using Random: Xoshiro
using Test

"""
The leakage of `bound` for a *Channel* whose *Leaf* has *Area* `area`, at `V` and `T`, as
its formula is written: three powers.
"""
function _leakage_as_written(bound::ExponentialStatic, area, V, T)
    (; icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep) = bound.law
    return icc * area * V^vexp * vbase^((V - vnom) / vstep) * tbase^((T - tnom) / tstep)
end

"""
A leakage model built for *Channels* whose *Leaves* have *Areas* `area`, three of 1 mm²
unless given, with every constant given, for the tests that vary one or two.
"""
function _leakage(
    area=fill(1e-6, 3);
    icc=2e4,
    vexp=1.0,
    vbase=2.0,
    vnom=0.8,
    vstep=0.1,
    tbase=2.0,
    tnom=318.0,
    tstep=20.0,
)
    model = ExponentialStaticLaw(; icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep)
    return instantiate(model, (; area))
end

"""The leakage of `bound` at the voltages `V` and the temperatures `T`, written into `s`."""
_leak!(s, bound, V, T) = static_power!(s, static_voltage!(bound, V), T)

"""The bytes `f(args...)` allocates, measured after a first call has compiled it."""
function _allocations(f, args...)
    f(args...)
    return @allocated f(args...)
end

"""A draw over every magnitude a `Float64` holds, zero and the extremes included."""
function _magnitude(rng)
    special = [0.0, nextfloat(0.0), 1e-300, 1.0, 1e300, floatmax(Float64)]
    return rand(rng) < 0.3 ? rand(rng, special) : 10.0^rand(rng, -300:300)
end

@testset "power models" begin
    @testset "a power model pairs a dynamic model and a static law" begin
        leakage = _leakage().law
        model = PowerModel(CMOSDynamic(), leakage)
        @test model isa PowerModel{CMOSDynamic,ExponentialStaticLaw}
        @test model.dynamic === CMOSDynamic()
        @test model.static === leakage
    end

    @testset "instantiate builds a model for one chip, and leaves its law unchanged" begin
        @test instantiate(CMOSDynamic(), (; area=[1e-6])) === CMOSDynamic()
        leakage = _leakage().law
        small = instantiate(leakage, (; area=[1e-6, 2e-6]))
        large = instantiate(leakage, (; area=[4e-6]))
        @test small.law === leakage && large.law === leakage
        @test small.scale == [0.02, 0.04] && large.scale == [0.08]
        @test leakage == _leakage().law
    end

    @testset "a CMOSActivity is given by name too, coff and pact left at 0" begin
        @test CMOSActivity(; ceq=1e-9) == CMOSActivity(1e-9, 0.0, 0.0)
        @test CMOSActivity(; ceq=1e-9, coff=0.2, pact=0.1) == CMOSActivity(1e-9, 0.2, 0.1)
    end

    @testset "each dynamic model names the Activity values it reads" begin
        @test activity_type(CMOSDynamic()) === CMOSActivity
        @test activity_type(NoDynamic()) === NoActivity
        @test isbitstype(CMOSActivity) && isbitstype(NoActivity)
    end

    @testset "NoStatic: every Channel's static power is 0, at any voltage and temperature" begin
        model = NoStatic()
        @test static_voltage!(model, [0.5, 1.2]) === model
        s = ones(3)
        @test static_power!(s, model, [250.0, 330.0, 400.0]) === s
        @test s == zeros(3)
        @test instantiate(model, (; area=[1e-6, 2e-6, 3e-6])) === model
    end

    @testset "CMOSDynamic: V² (F C_eq + C_off) + P_act, one value per Channel" begin
        rng = Xoshiro(20261021)
        n = 50
        V, F = 0.5 .+ rand(rng, n), 1e9 .* (1 .+ rand(rng, n))
        ceq, coff, pact = 1e-9 .* rand(rng, n), 0.1 .* rand(rng, n), rand(rng, n)
        p = zeros(n)
        @test dynamic_power!(p, CMOSDynamic(), V, F, CMOSActivity.(ceq, coff, pact)) === p
        @test p ≈ (@. V^2 * (F * ceq + coff) + pact) rtol = 1e-14
    end

    @testset "CMOSDynamic: values of another Activity type are refused" begin
        @test_throws MethodError dynamic_power!(
            zeros(1), CMOSDynamic(), [0.8], [1e9], [NoActivity()]
        )
    end

    @testset "CMOSDynamic: a voltage too large to square gives P_act, not NaN" begin
        a = [CMOSActivity(1e-9, 0.0, 0.25)]
        @test dynamic_power!(zeros(1), CMOSDynamic(), [1e200], [0.0], a) == [0.25]
    end

    @testset "CMOSDynamic: no NaN over every magnitude, where F C_eq + C_off is finite" begin
        rng = Xoshiro(20261021)
        p = zeros(1)
        for _ in 1:2000
            V, F, ceq, coff, pact = (_magnitude(rng) for _ in 1:5)
            dynamic_power!(p, CMOSDynamic(), [V], [F], [CMOSActivity(ceq, coff, pact)])
            isfinite(F * ceq + coff) && @test !isnan(only(p))
        end
    end

    @testset "ExponentialStatic: the formula as written, to 1e-12" begin
        rng = Xoshiro(20261021)
        n = 50
        for _ in 1:20
            area = 1e-6 .* (0.5 .+ rand(rng, n))
            model = ExponentialStaticLaw(;
                icc=1e4 * rand(rng),
                vexp=3 * rand(rng),
                vbase=4 * rand(rng),
                vnom=0.5 + rand(rng),
                vstep=rand(rng, (-1, 1)) * (0.05 + rand(rng)),
                tbase=4 * rand(rng),
                tnom=300 + 50 * rand(rng),
                tstep=rand(rng, (-1, 1)) * (5 + 50 * rand(rng)),
            )
            bound = instantiate(model, (; area))
            V, T = 0.3 .+ 1.2 .* rand(rng, n), 250 .+ 200 .* rand(rng, n)
            s = zeros(n)
            @test _leak!(s, bound, V, T) === s
            @test s ≈ _leakage_as_written.(Ref(bound), area, V, T) rtol = 1e-12
        end
    end

    @testset "ExponentialStatic: a Channel's power follows its Leaf's Area" begin
        bound = _leakage([1e-6, 2e-6, 0.0])
        s = _leak!(zeros(3), bound, fill(0.8, 3), fill(318.0, 3))
        @test bound.scale == [0.02, 0.04, 0.0]
        @test s ≈ [0.016, 0.032, 0.0] rtol = 1e-14
    end

    @testset "ExponentialStatic: NaN until a voltage is given; each new voltage is kept" begin
        bound = _leakage([1e-6])
        @test isnan(only(static_power!(zeros(1), bound, [318.0])))
        @test _leak!(zeros(1), bound, [0.8], [318.0]) ≈ [0.016] rtol = 1e-14
        static_voltage!(bound, [0.9])
        @test static_power!(zeros(1), bound, [318.0]) ≈ [0.036] rtol = 1e-14
    end

    @testset "ExponentialStatic: a base of 0 gives 0 at every voltage and temperature" begin
        # Written as powers, 0^0 is 1 and 0 to a negative power is Inf, at a voltage or
        # temperature at or below the nominal one.
        V, T = [0.7, 0.8, 0.9], [318.0, 300.0, 340.0]
        @test _leak!(zeros(3), _leakage(; vbase=0.0), V, T) == zeros(3)
        @test _leak!(zeros(3), _leakage(; tbase=0.0), V, T) == zeros(3)
        @test _leak!(zeros(3), _leakage(; icc=0.0, tstep=1e-300), V, T) == zeros(3)
    end

    @testset "ExponentialStatic: V^vexp at a voltage of 0" begin
        one = [1e-6]
        s = _leak!(zeros(1), _leakage(one; vexp=0.0), [0.0], [318.0])
        expected = _leakage_as_written(_leakage(one; vexp=0.0), 1e-6, 0.0, 318.0)
        @test only(s) ≈ expected rtol = 1e-12
        @test _leak!(zeros(1), _leakage(one; vexp=1.0), [0.0], [318.0]) == [0.0]
    end

    @testset "ExponentialStatic: a step of 0 is read as 1, with a warning" begin
        bound = @test_logs (:warn, r"`vstep` is 0") _leakage(; vstep=0)
        @test bound.law.vstep == 1.0
        bound = @test_logs (:warn, r"`tstep` is 0") _leakage(; tstep=0.0)
        @test bound.law.tstep == 1.0
    end

    @testset "ExponentialStatic: a negative or NaN base is refused" begin
        @test_throws "`vbase` is -2.0; a base must not be negative" _leakage(; vbase=-2.0)
        @test_throws "`tbase` is NaN" _leakage(; tbase=NaN)
    end

    @testset "ExponentialStatic: no NaN over every magnitude, where nothing overflows" begin
        # NaN needs an intermediate to overflow: two terms of the voltage's exponent to
        # opposite infinities, `icc` times the Area, or the voltage's factor or the
        # temperature's `exp` to Inf where the other is 0. vexp log V alone is infinite at
        # V = 0, which gives 0 or Inf, not NaN.
        rng = Xoshiro(20261021)
        either_sign(rng) = rand(rng, (-1, 1)) * _magnitude(rng)
        s = zeros(1)
        for _ in 1:2000
            # A step drawn as 0 is read as 1, and warned about each time.
            model = with_logger(NullLogger()) do
                ExponentialStaticLaw(;
                    icc=either_sign(rng),
                    vexp=either_sign(rng),
                    vbase=_magnitude(rng),
                    vnom=either_sign(rng),
                    vstep=either_sign(rng),
                    tbase=_magnitude(rng),
                    tnom=either_sign(rng),
                    tstep=either_sign(rng),
                )
            end
            bound = instantiate(model, (; area=[_magnitude(rng)]))
            V, T = _magnitude(rng), either_sign(rng)
            _leak!(s, bound, [V], [T])
            power = iszero(model.vexp) ? 0.0 : model.vexp * log(V)
            factor = only(bound.scale) * exp(power + bound.voltage_rate * (V - model.vnom))
            heat = exp(bound.temperature_rate * (T - model.tnom))
            isfinite(factor) && isfinite(heat) && @test !isnan(only(s))
        end
    end

    @testset "neither model allocates, on views into larger buffers" begin
        n = 64
        buffer, V, F, T = zeros(2n), fill(0.8, 2n), fill(1e9, 2n), fill(330.0, 2n)
        A = fill(CMOSActivity(1e-9, 1e-10, 0.1), 2n)
        second = (n + 1):(2n)
        p, v, f, t = view(buffer, second), view(V, second), view(F, second), view(T, second)
        a = view(A, second)
        @test _allocations(dynamic_power!, p, CMOSDynamic(), v, f, a) == 0
        area = fill(1e-6, n)
        for bound in (_leakage(area), _leakage(area; vexp=0.0))
            @test _allocations(static_voltage!, bound, v) == 0
            @test _allocations(static_power!, p, bound, t) == 0
        end
    end
end

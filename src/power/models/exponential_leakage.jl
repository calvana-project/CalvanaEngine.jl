# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ExponentialLeakage(; icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep)

Leakage power growing exponentially with voltage and with temperature, in proportion to
*Area*. For a *Channel* whose *Leaf* has *Area* `a`, the leakage of the whole *Leaf*, in W,
is

    s = icc · a · V^vexp · vbase^((V − vnom) / vstep) · tbase^((T − tnom) / tstep),

with `V` in V, `a` in m², and `T` in the unit `tnom` and `tstep` are written in, usually
kelvin.

- **`icc`** is the leakage current per unit of *Area* at the nominal point, in A/m², when
  `vexp` is `1`.
- **`vexp`** is the power `V` is raised to.
- **`vbase`**, **`vnom`** and **`vstep`**: the leakage is multiplied by `vbase` for every
  `vstep` the voltage rises above `vnom`.
- **`tbase`**, **`tnom`** and **`tstep`**: the leakage is multiplied by `tbase` for every
  `tstep` the temperature rises above `tnom`.

The constants are read from the fields of the same names, and hold for any chip:
[`instantiate`](@ref) builds the model for one chip's *Channels*, as a
[`BoundExponentialLeakage`](@ref), which is what [`static_power!`](@ref) is called with. An
`icc`, `vbase` or `tbase` of `0` makes the leakage `0` at every voltage and temperature.

# Errors

Throws `ArgumentError` where `vbase` or `tbase` is negative or `NaN`. Logs a warning, and
reads the step as `1`, where `vstep` or `tstep` is `0`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: ExponentialLeakage, instantiate, static_power!

julia> leakage = ExponentialLeakage(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                      tbase=2.0, tnom=318.0, tstep=20.0);

julia> bound = instantiate(leakage, (; area=[1e-6, 1e-6, 2e-6]));    # their Leaves' Areas

julia> s = static_power!(zeros(3), bound, [0.8, 0.9, 0.8], [318.0, 318.0, 338.0]);

julia> round.(s; digits=6)    # ×2: a voltage step; ×4: a Leaf twice as large, warmer
3-element Vector{Float64}:
 0.016
 0.036
 0.064
```
"""
struct ExponentialLeakage <: AbstractStaticModel
    "The leakage current per unit of *Area* at the nominal point, in A/m²."
    icc::Float64
    "The power the voltage is raised to."
    vexp::Float64
    "The factor the leakage is multiplied by for every `vstep` of voltage."
    vbase::Float64
    "The nominal voltage, in V."
    vnom::Float64
    "The voltage step, in V."
    vstep::Float64
    "The factor the leakage is multiplied by for every `tstep` of temperature."
    tbase::Float64
    "The nominal temperature."
    tnom::Float64
    "The temperature step."
    tstep::Float64
end

function ExponentialLeakage(;
    icc::Real,
    vexp::Real,
    vbase::Real,
    vnom::Real,
    vstep::Real,
    tbase::Real,
    tnom::Real,
    tstep::Real,
)
    for (name, base) in ((:vbase, vbase), (:tbase, tbase))
        base >= 0 || throw(
            ArgumentError(
                "`$(name)` is $(base); a base must not be negative, or its power is not real",
            ),
        )
    end
    vstep, tstep = map(((:vstep, vstep), (:tstep, tstep))) do (name, step)
        iszero(step) || return Float64(step)
        @warn "`$(name)` is 0, which would divide by zero; it is read as 1"
        return 1.0
    end
    return ExponentialLeakage(icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep)
end

"""
    BoundExponentialLeakage

An [`ExponentialLeakage`](@ref) built for one chip's *Channels* by [`instantiate`](@ref): the
form [`static_power!`](@ref) is called with. Read the model it was built from from the field
`model`, and each *Channel*'s current at the nominal point, `icc` times its *Leaf*'s *Area*,
in A, from the field `scale`.
"""
struct BoundExponentialLeakage <: AbstractStaticModel
    "The model this was built from."
    model::ExponentialLeakage
    "Each *Channel*'s current at the nominal point, `icc` times its *Leaf*'s *Area*, in A."
    scale::Vector{Float64}
    "`log(vbase) / vstep`, so that `vbase^((V - vnom) / vstep)` is one `exp`."
    voltage_rate::Float64
    "`log(tbase) / tstep`, so that `tbase^((T - tnom) / tstep)` is one `exp`."
    temperature_rate::Float64
end

function instantiate(model::ExponentialLeakage, channels)
    (; icc, vbase, vstep, tbase, tstep) = model
    # Everything the hot loop would otherwise recompute at every call is computed here, once
    # for the chip. A leakage of 0 is held as a scale of 0 and rates of 0, so that no base
    # of 0 meets `log`, and no exponent can overflow and meet the 0 as `0 * Inf`, NaN.
    silent = iszero(icc) || iszero(vbase) || iszero(tbase)
    scale = silent ? zeros(length(channels.area)) : icc .* channels.area
    voltage_rate = silent ? 0.0 : log(vbase) / vstep
    temperature_rate = silent ? 0.0 : log(tbase) / tstep
    return BoundExponentialLeakage(model, scale, voltage_rate, temperature_rate)
end

function static_power!(s, bound::BoundExponentialLeakage, V, T)
    (; scale, voltage_rate, temperature_rate) = bound
    (; vexp, vnom, tnom) = bound.model
    # The three powers are folded into one `exp`: b^((x - n) / step) is exp(r (x - n)) with
    # the rate r = log(b) / step, and V^vexp is exp(vexp log V). Measured over 4,096
    # Channels, this is about seven times faster than the three powers, and agrees with them
    # to 1e-15. A sum of exponents also overflows only where one exponent does, where a
    # product of powers gives `Inf * 0`, NaN, wherever one factor overflows and another
    # underflows. The branch is taken once per call, on a constant, not per Channel:
    # `vexp log V` is NaN at V = 0 when `vexp` is 0, where V^0 is 1.
    if iszero(vexp)
        @. s = scale * exp(voltage_rate * (V - vnom) + temperature_rate * (T - tnom))
    else
        @. s =
            scale *
            exp(vexp * log(V) + voltage_rate * (V - vnom) + temperature_rate * (T - tnom))
    end
    return s
end

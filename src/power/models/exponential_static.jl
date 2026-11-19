# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ExponentialStaticLaw(; icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep)

The law of a static power, a leakage growing exponentially with voltage and with
temperature, in proportion to *Area*: its formula and constants, for any chip. For a
*Channel* whose *Leaf* has *Area* `a`, the leakage of the whole *Leaf*, in W, is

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

The constants are read from the fields of the same names. A law is not itself a static model:
[`instantiate`](@ref) builds one from it for one chip's *Channels*, an
[`ExponentialStatic`](@ref), which is what [`static_voltage!`](@ref) and
[`static_power!`](@ref) are called with. An `icc`, `vbase` or `tbase` of `0` makes the leakage
`0` at every voltage and temperature.

# Errors

Throws `ArgumentError` where `vbase` or `tbase` is negative or `NaN`. Logs a warning, and
reads the step as `1`, where `vstep` or `tstep` is `0`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power:
           ExponentialStaticLaw, instantiate, static_power!, static_voltage!

julia> law = ExponentialStaticLaw(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                    tbase=2.0, tnom=318.0, tstep=20.0);

julia> leakage = instantiate(law, (; area=[1e-6, 1e-6, 2e-6]));    # their Leaves' Areas

julia> static_voltage!(leakage, [0.8, 0.9, 0.8]);

julia> s = static_power!(zeros(3), leakage, [318.0, 318.0, 338.0]);

julia> round.(s; digits=6)    # ×2: a voltage step; ×4: a Leaf twice as large, warmer
3-element Vector{Float64}:
 0.016
 0.036
 0.064
```
"""
struct ExponentialStaticLaw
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

function ExponentialStaticLaw(;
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
    return ExponentialStaticLaw(icc, vexp, vbase, vnom, vstep, tbase, tnom, tstep)
end

# Its parameters are its fields, so both read them.
model_parameter_names(::Type{ExponentialStaticLaw}) = fieldnames(ExponentialStaticLaw)
function model_parameters(law::ExponentialStaticLaw)
    names = model_parameter_names(ExponentialStaticLaw)
    return NamedTuple{names}(map(name -> getfield(law, name), names))
end

"""
    ExponentialStatic

The static model of an [`ExponentialStaticLaw`](@ref), built for one chip's *Channels* by
[`instantiate`](@ref): what [`static_voltage!`](@ref) and [`static_power!`](@ref) are called
with. Read its law from the field `law`, and each *Channel*'s current at the nominal point,
`icc` times its *Leaf*'s *Area*, in A, from the field `scale`.

Note that it is not shared between two simulations, or two threads: `static_voltage!` writes
into it. Until `static_voltage!` is first called, `static_power!` returns `NaN`.
"""
struct ExponentialStatic <: AbstractStaticModel
    "The law this was built from."
    law::ExponentialStaticLaw
    "Each *Channel*'s current at the nominal point, `icc` times its *Leaf*'s *Area*, in A."
    scale::Vector{Float64}
    "`log(vbase) / vstep`, so that `vbase^((V - vnom) / vstep)` is one `exp`."
    voltage_rate::Float64
    "`log(tbase) / tstep`, so that `tbase^((T - tnom) / tstep)` is one `exp`."
    temperature_rate::Float64
    "Each *Channel*'s leakage at the nominal temperature and its last voltage, in W."
    factor::Vector{Float64}
end

function instantiate(law::ExponentialStaticLaw, channels)
    (; icc, vbase, vstep, tbase, tstep) = law
    # Everything the hot loop would otherwise recompute at every call is computed here, once
    # for the chip. A leakage of 0 is held as a scale of 0 and rates of 0, so that no base
    # of 0 meets `log`, and no exponent can overflow and meet the 0 as `0 * Inf`, NaN.
    silent = iszero(icc) || iszero(vbase) || iszero(tbase)
    scale = silent ? zeros(length(channels.area)) : icc .* channels.area
    voltage_rate = silent ? 0.0 : log(vbase) / vstep
    temperature_rate = silent ? 0.0 : log(tbase) / tstep
    # NaN until the first voltage is given: forgetting it shows, where 0 W would not.
    factor = fill(NaN, length(scale))
    return ExponentialStatic(law, scale, voltage_rate, temperature_rate, factor)
end

function static_voltage!(leakage::ExponentialStatic, V)
    (; scale, voltage_rate, factor) = leakage
    (; vexp, vnom) = leakage.law
    # The voltage's part, V^vexp · vbase^((V - vnom) / vstep), is fixed between voltage
    # changes, so it is computed here and not at every step: the step is then one `exp` per
    # Channel, with no `log`, and vectorizes. Measured over 4,096 and 262,144 Channels, the
    # step is five times faster than with both parts at every step. Each power is folded into
    # an `exp`: b^((x - n) / step) is exp(r (x - n)), r = log(b) / step, and V^vexp is
    # exp(vexp log V); a sum of exponents overflows only where one does, where a product of
    # powers gives `Inf * 0`, NaN, wherever one overflows and another underflows. The branch
    # is taken once per call: `vexp log V` is NaN at V = 0 when `vexp` is 0, where V^0 is 1.
    if iszero(vexp)
        @. factor = scale * exp(voltage_rate * (V - vnom))
    else
        @. factor = scale * exp(vexp * log(V) + voltage_rate * (V - vnom))
    end
    return leakage
end

function static_power!(s, leakage::ExponentialStatic, T)
    (; factor, temperature_rate) = leakage
    tnom = leakage.law.tnom
    @. s = factor * exp(temperature_rate * (T - tnom))
    return s
end

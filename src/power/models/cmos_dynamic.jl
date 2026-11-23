# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CMOSActivity(ceq, coff, pact)
    CMOSActivity(; ceq, coff=0, pact=0)

The *Activity* values [`CMOSDynamic`](@ref) reads for one *Channel*, given in order or by
name, the latter leaving `coff` and `pact` at `0`:

- **`ceq`**, `C_eq`, the capacitance switched per clock cycle, in F;
- **`coff`**, `C_off`, the power drawn per V² whatever the frequency, such as short-circuit
  current, in W/V²;
- **`pact`**, `P_act`, a power drawn whatever the voltage and the frequency, in W.
"""
struct CMOSActivity <: AbstractActivity
    "`C_eq`, the capacitance switched per clock cycle, in F."
    ceq::Float64
    "`C_off`, the power drawn per V² whatever the frequency, in W/V²."
    coff::Float64
    "`P_act`, a power drawn whatever the voltage and the frequency, in W."
    pact::Float64
end

CMOSActivity(; ceq, coff=0, pact=0) = CMOSActivity(ceq, coff, pact)

"""
    CMOSDynamic()

The dynamic power of CMOS logic switching. For each *Channel*,

    p = V² (F C_eq + C_off) + P_act,

with `V` in V, `F` in Hz, and `C_eq`, `C_off` and `P_act` the *Channel*'s
[`CMOSActivity`](@ref) values.

The model holds no constants: every value it reads comes with the *Channel*. A voltage too
large to square still gives `P_act` where `F C_eq + C_off` is `0`, never `NaN`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, CMOSDynamic, activity_type, dynamic_power!

julia> activity_type(CMOSDynamic())
CMOSActivity

julia> a = [CMOSActivity(1e-9, 0.0, 0.0),     # switching only
            CMOSActivity(0.0, 0.5, 0.1)];     # no clock: offset and activity

julia> dynamic_power!(zeros(2), CMOSDynamic(), [1.0, 0.5], [2e9, 2e9], a)
2-element Vector{Float64}:
 2.0
 0.225
```
"""
struct CMOSDynamic <: AbstractDynamicModel end

activity_type(::CMOSDynamic) = CMOSActivity
model_parameter_names(::Type{CMOSDynamic}) = ()
model_parameters(::CMOSDynamic) = (;)

function dynamic_power!(p, ::CMOSDynamic, V, F, a::AbstractVector{CMOSActivity})
    for k in eachindex(p, V, F, a)
        (; ceq, coff, pact) = a[k]
        # V (V x) rather than V² x: where `x` is 0, a voltage whose square overflows still
        # gives 0, where `Inf * 0` would give NaN.
        p[k] = V[k] * (V[k] * (F[k] * ceq + coff)) + pact
    end
    return p
end

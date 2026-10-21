# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CMOSDynamic()

The dynamic power of CMOS logic switching. For each *Channel*,

    p = V² (F C_eq + C_off) + P_act,

with `V` in V and `F` in Hz, and three trace values, in this order:

- **`ceq`**, `C_eq`, the capacitance switched per clock cycle, in F;
- **`coff`**, `C_off`, the power drawn per V² whatever the frequency, such as short-circuit
  current, in W/V²;
- **`pact`**, `P_act`, a power drawn whatever the voltage and the frequency, in W.

The model holds no constants: every value it reads comes with the *Channel*. A voltage too
large to square still gives `P_act` where `F C_eq + C_off` is `0`, never `NaN`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, dynamic_power!, trace_fields

julia> trace_fields(CMOSDynamic())
(:ceq, :coff, :pact)

julia> X = [1e-9 0.0 0.0;     # switching only
            0.0  0.5 0.1];    # no clock: offset and activity

julia> dynamic_power!(zeros(2), CMOSDynamic(), [1.0, 0.5], [2e9, 2e9], X)
2-element Vector{Float64}:
 2.0
 0.225
```
"""
struct CMOSDynamic <: AbstractDynamicModel end

trace_fields(::CMOSDynamic) = (:ceq, :coff, :pact)

function dynamic_power!(p, ::CMOSDynamic, V, F, X)
    ceq, coff, pact = view(X, :, 1), view(X, :, 2), view(X, :, 3)
    # V (V a) rather than V² a: where `a` is 0, a voltage whose square overflows still gives
    # 0, where `Inf * 0` would give NaN.
    @. p = V * (V * (F * ceq + coff)) + pact
    return p
end

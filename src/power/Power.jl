# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Power

What a power model is, and the models the engine ships. A power model is the assembly of a
dynamic model, which turns voltages, frequencies and trace values into power, and a static
model, which turns voltages and temperatures into power; each computes one value per
*Channel*, in place, and allocates nothing.

| File | Holds |
|---|---|
| `models/interface.jl` | the two families, [`AbstractDynamicModel`](@ref) and [`AbstractStaticModel`](@ref), the methods each model adds, [`dynamic_power!`](@ref), [`trace_fields`](@ref) and [`static_power!`](@ref), and [`PowerModel`](@ref), one model of each family |
| `models/cmos_dynamic.jl` | [`CMOSDynamic`](@ref), the switching power of CMOS logic |
| `models/exponential_leakage.jl` | [`ExponentialLeakage`](@ref), leakage exponential in voltage and temperature |

Nothing here is exported: qualify a name as `CalvanaEngine.Power.PowerModel`, or import it by
name.
"""
module Power

include("models/interface.jl")
include("models/cmos_dynamic.jl")
include("models/exponential_leakage.jl")

# --- what a model is ------------------------------------------------------------------------
public AbstractDynamicModel, AbstractStaticModel, PowerModel
public dynamic_power!, static_power!, trace_fields

# --- the models -----------------------------------------------------------------------------
public CMOSDynamic, ExponentialLeakage

end # module Power

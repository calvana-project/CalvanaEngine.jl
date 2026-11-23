# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NoStatic()

The static model of a power model that draws no static power: every *Channel*'s is `0`,
whatever its voltage and temperature. [`build_power`](@ref) gives the *Tiles* using it no static
*Channel*, and their static power reads `0` through the static map.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: NoStatic, static_power!, static_voltage!

julia> model = static_voltage!(NoStatic(), [0.8, 0.9]);

julia> static_power!(ones(2), model, [330.0, 350.0])
2-element Vector{Float64}:
 0.0
 0.0
```
"""
struct NoStatic <: AbstractStaticModel end

static_voltage!(model::NoStatic, V) = model
model_parameter_names(::Type{NoStatic}) = ()
model_parameters(::NoStatic) = (;)

static_power!(s, ::NoStatic, T) = fill!(s, 0.0)

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NoDynamic()

The dynamic model of a power model that draws no dynamic power: every *Channel*'s is `0`,
whatever its voltage, frequency and *Activity*. It reads [`NoActivity`](@ref) values, and
[`build_power`](@ref) does not warn about *Tiles* using it that no *Activity* drives.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: NoActivity, NoDynamic, dynamic_power!

julia> dynamic_power!(ones(2), NoDynamic(), [0.8, 0.9], [1e9, 2e9], fill(NoActivity(), 2))
2-element Vector{Float64}:
 0.0
 0.0
```
"""
struct NoDynamic <: AbstractDynamicModel end

activity_type(::NoDynamic) = NoActivity
model_parameter_names(::Type{NoDynamic}) = ()
model_parameters(::NoDynamic) = (;)

dynamic_power!(p, ::NoDynamic, V, F, a::AbstractVector{NoActivity}) = fill!(p, 0.0)

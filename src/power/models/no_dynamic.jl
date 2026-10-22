# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NoActivity()

The *Activity* values of a dynamic model that reads none, such as [`NoDynamic`](@ref): a
value with no fields.
"""
struct NoActivity <: AbstractActivity end

"""
    NoDynamic()

The dynamic model of a power model that draws no dynamic power: every *Channel*'s is `0`,
whatever its voltage, frequency and *Activity*. It reads [`NoActivity`](@ref) values, and
[`power`](@ref) does not warn about *Tiles* using it that no *Activity* drives.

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

dynamic_power!(p, ::NoDynamic, V, F, a::AbstractVector{NoActivity}) = fill!(p, 0.0)

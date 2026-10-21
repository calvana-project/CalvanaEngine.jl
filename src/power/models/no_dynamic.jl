# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NoDynamic()

The dynamic model of a power model that draws no dynamic power: every *Channel*'s is `0`,
whatever its voltage, frequency and trace. It reads no trace, and [`power`](@ref) does not
warn about a *Leaf* using it that no *Activity* drives.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: NoDynamic, dynamic_power!, trace_fields

julia> trace_fields(NoDynamic())
()

julia> dynamic_power!(ones(2), NoDynamic(), [0.8, 0.9], [1e9, 2e9], zeros(2, 0))
2-element Vector{Float64}:
 0.0
 0.0
```
"""
struct NoDynamic <: AbstractDynamicModel end

trace_fields(::NoDynamic) = ()

dynamic_power!(p, ::NoDynamic, V, F, X) = fill!(p, 0.0)

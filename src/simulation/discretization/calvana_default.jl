# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CalvanaDefault(; dense_states=2_000, euler_share=0.01)

The engine's default discretization: it picks one of the others from the chip's number of
states `n` and the step `dt`, against `b = 2 / ρ̂`, with `ρ̂` a bound on the model's fastest
rate that is never below it (so `b` never above the true limit):

- `n ≤ dense_states`: [`ZeroOrderHold`](@ref)`(; mask=true)`, exact but for the masked entries;
- otherwise, `dt ≤ euler_share · b`: [`ForwardEuler`](@ref), the cheapest step, its error small
  at so short a step;
- otherwise, `dt ≤ b`: [`CrankNicolson`](@ref);
- otherwise: [`BackwardEuler`](@ref), which neither grows nor oscillates at any `dt`.

[`discretize`](@ref) records the method it picked.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: CalvanaDefault

julia> CalvanaDefault()
CalvanaDefault(2000, 0.01)
```
"""
Base.@kwdef struct CalvanaDefault <: AbstractDiscretization
    "The largest number of states discretized densely."
    dense_states::Int = DENSE_STATES
    "The share of the bound `2 / ρ̂` up to which forward Euler is taken."
    euler_share::Float64 = 0.01
end

"""
    _chosen(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64)
        -> AbstractDiscretization

Return the method `method` stands for at `thermal` and `dt`: itself, or what
[`CalvanaDefault`](@ref) picks.
"""
_chosen(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64) = method

function _chosen(method::CalvanaDefault, thermal::ChipThermal, dt::Float64)
    size(thermal.A, 1) <= method.dense_states && return ZeroOrderHold(; mask=true)
    bound = 2 / _gershgorin(thermal)
    dt <= method.euler_share * bound && return ForwardEuler()
    dt <= bound && return CrankNicolson()
    return BackwardEuler()
end

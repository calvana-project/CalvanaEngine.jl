# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AutoDiscretization(; dense_states=$(DENSE_STATES), euler_share=0.01)

The engine's default *Discretization*: it picks one of the others from the chip's number of
states `n` and the step `dt`, against `b = 2 / ρ̂`, with `ρ̂` a bound on the model's fastest
rate `ρ` that is never below it (so `b` never above `2 / ρ`). `2 / ρ` is where a
[`ForwardEuler`](@ref) step on the fastest mode, a factor `1 − ρ dt`, starts to grow, and a
[`CrankNicolson`](@ref) one turns negative.

- `n ≤ dense_states`: [`ZeroOrderHold`](@ref)`(; mask=true)`, exact but for the masked entries;
- otherwise, `dt ≤ euler_share · b`: [`ForwardEuler`](@ref), the cheapest step, its error small
  at so short a step;
- otherwise, `dt ≤ b`: [`CrankNicolson`](@ref);
- otherwise: [`BackwardEuler`](@ref), which neither grows nor oscillates at any `dt`.

[`discretize`](@ref) records the method it picked. An `euler_share` of 0 never picks forward
Euler.

# Errors

Throws `DomainError` where `dense_states` is negative, or `euler_share` is outside `[0, 1)`.
"""
Base.@kwdef struct AutoDiscretization <: AbstractDiscretization
    "The largest number of states discretized densely."
    dense_states::Int = DENSE_STATES
    "The share of the bound `2 / ρ̂` up to which forward Euler is taken."
    euler_share::Float64 = 0.01

    # Validates: a size is not negative, and forward Euler is never taken up to its bound,
    # where the fastest mode may stop being damped, nor past it, where it grows.
    function AutoDiscretization(dense_states, euler_share)
        dense_states >= 0 ||
            throw(DomainError(dense_states, "`dense_states` must not be negative"))
        0 <= euler_share < 1 || throw(
            DomainError(
                euler_share,
                "`euler_share` must be in [0, 1): forward Euler may be undamped at the " *
                "bound and is unstable past it",
            ),
        )
        return new(dense_states, euler_share)
    end
end

"""
    _chosen(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64)
        -> AbstractDiscretization

Return the method `method` stands for at `thermal` and `dt`: itself, or what
[`AutoDiscretization`](@ref) picks.
"""
_chosen(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64) = method

function _chosen(method::AutoDiscretization, thermal::ChipThermal, dt::Float64)
    size(thermal.A, 1) <= method.dense_states && return ZeroOrderHold(; mask=true)
    bound = 2 / _gershgorin(thermal)
    dt <= method.euler_share * bound && return ForwardEuler()
    dt <= bound && return CrankNicolson()
    return BackwardEuler()
end

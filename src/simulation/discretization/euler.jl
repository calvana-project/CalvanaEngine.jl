# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ForwardEuler()

The explicit first-order step `x₊ = (I + dt A) x + dt B u`: sparse, the cheapest step, its
error proportional to `dt`. **Unstable past `2 / ρ`**, `ρ` the fastest rate of the model:
[`discretize`](@ref) warns where `dt` passes `2` over a bound on that rate, which may come a
little before the true limit.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: ForwardEuler

julia> ForwardEuler()
ForwardEuler()
```
"""
struct ForwardEuler <: AbstractDiscretization end

function _step_matrices(::ForwardEuler, thermal::ChipThermal, dt::Float64)
    (; A, B_power, B_boundary) = thermal
    return (; R=I + dt * A, G=dt * [B_power B_boundary], L=_NoSolve())
end

"""
    BackwardEuler()

The implicit first-order step `(Θ + dt Γ) x₊ = Θ x + dt Θ B u`, with `Θ` the capacities and
`Γ` the conductances: stable and free of oscillation at any `dt`, its error proportional to
`dt`. A step costs two sparse triangular solves, some four to twelve times a
[`ForwardEuler`](@ref) step.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: BackwardEuler

julia> BackwardEuler()
BackwardEuler()
```
"""
struct BackwardEuler <: AbstractDiscretization end

function _step_matrices(::BackwardEuler, thermal::ChipThermal, dt::Float64)
    (; Θ, Γ, ΘB) = _symmetric_parts(thermal)
    return (; R=Θ, G=dt * ΘB, L=_Cholesky(sparse(Θ + dt * Γ)))
end

"""
    CrankNicolson()

The implicit second-order step `(Θ + dt Γ / 2) x₊ = (Θ − dt Γ / 2) x + dt Θ B u`: far more
accurate than [`BackwardEuler`](@ref) while `dt` is below the model's fastest time constant,
at about the same cost. **Its fastest modes oscillate past `2 / ρ`**, `ρ` the fastest rate,
decaying while they do; [`discretize`](@ref) warns there.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: CrankNicolson

julia> CrankNicolson()
CrankNicolson()
```
"""
struct CrankNicolson <: AbstractDiscretization end

function _step_matrices(::CrankNicolson, thermal::ChipThermal, dt::Float64)
    (; Θ, Γ, ΘB) = _symmetric_parts(thermal)
    return (; R=Θ - dt / 2 * Γ, G=dt * ΘB, L=_Cholesky(sparse(Θ + dt / 2 * Γ)))
end

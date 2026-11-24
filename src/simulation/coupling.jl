# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractCoupling

A *Coupling*, the way a step takes the static power, which depends on the temperatures it
changes: [`ExplicitCoupling`](@ref), the power at the step's start, or
[`ThetaCoupling`](@ref), the power at a temperature between the step's start and its end.
"""
abstract type AbstractCoupling end

# A coupling prints as a constructor call that runs, unqualified, whatever the caller has
# imported: `ExplicitCoupling()`, `ThetaCoupling(0.5; passes=1, tol=0.0)`.
Base.show(io::IO, coupling::AbstractCoupling) = print(io, nameof(typeof(coupling)), "()")

"""
    ExplicitCoupling()

The *Coupling* that takes the static power at the temperatures at the step's start, held
through the step: one evaluation of the static power a step, its error over a given time
proportional to `dt`.
"""
struct ExplicitCoupling <: AbstractCoupling end

"""
    ThetaCoupling(θ; passes=1, tol=0.0)

The *Coupling* that takes the static power at `T* = (1 − θ) x + θ x₊`, between the states at
the step's start, `x`, and at its end, `x₊`, which depends on that power in turn. A step
first takes the power at `x`, as [`ExplicitCoupling`](@ref) does, then corrects `x₊` by up
to `passes` passes, each evaluating the power at `T*` from the last `x₊` and stepping again;
it stops early where a pass changes no state by `tol` K or more. Each pass costs one more
evaluation of the static power and one more step.

- `θ = 1/2`, the midpoint, errs over a given time in proportion to `dt²` from one pass on,
  under a *Discretization* of second order or exact; `θ = 0` is [`ExplicitCoupling`](@ref)
  at a greater cost.
- `tol = 0`, the default, never stops early: every pass is taken. `passes = 0` is the
  explicit step. Nothing signals passes that end before the change falls below `tol`.
- The *Boundary Tiles* keep their temperatures through the step.

# Errors

Throws `DomainError` where `θ` is outside `[0, 1]`, `passes` is negative, or `tol` is
negative; a `NaN` `θ` or `tol` is refused too.
"""
struct ThetaCoupling <: AbstractCoupling
    "Where in the step the static power is taken: 0 at its start, 1 at its end."
    θ::Float64
    "The most correcting passes a step takes."
    passes::Int
    "The change, in K, below which a pass ends the corrections."
    tol::Float64

    # Validates: the power is taken within the step, and the passes and the tolerance are
    # not negative; a NaN fails every comparison, so it is refused too.
    function ThetaCoupling(θ, passes, tol)
        0 <= θ <= 1 || throw(
            DomainError(
                θ,
                "`θ` must be in [0, 1]: where in the step the static power is taken, " *
                "from its start to its end",
            ),
        )
        passes >= 0 || throw(DomainError(passes, "`passes` must not be negative"))
        tol >= 0 || throw(DomainError(tol, "`tol` must not be negative, nor NaN"))
        return new(θ, passes, tol)
    end
end

# One corrector pass by default: it already gives the midpoint its second order, within some
# 5 % of the converged midpoint, and each further pass costs a whole step more. tol = 0 takes
# every pass asked for, so more passes are a choice the caller makes, never a default.
ThetaCoupling(θ::Real; passes::Integer=1, tol::Real=0.0) = ThetaCoupling(θ, passes, tol)

function Base.show(io::IO, coupling::ThetaCoupling)
    (; θ, passes, tol) = coupling
    print(io, "ThetaCoupling(", repr(θ), "; passes=", passes, ", tol=", repr(tol), ")")
    return nothing
end

"""
    _Blend(T, x_next, θ) <: AbstractVector{Float64}

Every *Tile*'s temperature at `θ` through a step: `(1 − θ) T[i] + θ x_next[i]` for a state
`i`, `T[i]` for a *Boundary Tile*, computed where it is read, so that no vector over every
*Tile* is written.
"""
struct _Blend{TT<:AbstractVector{Float64},TX<:AbstractVector{Float64}} <:
       AbstractVector{Float64}
    "Every *Tile*'s temperature at the step's start."
    T::TT
    "The states at the step's end."
    x_next::TX
    "Where in the step the temperature is taken."
    θ::Float64
end

Base.size(blend::_Blend) = size(blend.T)
Base.IndexStyle(::Type{<:_Blend}) = IndexLinear()

Base.@propagate_inbounds function Base.getindex(blend::_Blend, i::Int)
    (; T, x_next, θ) = blend
    return i <= length(x_next) ? (1 - θ) * T[i] + θ * x_next[i] : T[i]
end

"""
    _couple!(x_next, coupling::AbstractCoupling, discrete::DiscreteThermal,
             chip_power::ChipPower, T, u, w, y) -> Vector{Float64}

Write into `x_next` the states one step after those in `T`, every *Tile*'s temperature by
number, under the held input `u` (see [`_held_input!`](@ref)) and the static power
`coupling` takes; return that power, per static *Channel*, in the buffer of `chip_power`
that the next evaluation overwrites. `w` and `y` are work vectors of the states' length,
overwritten; `x_next`, `w`, `y` and `T` are distinct. Allocates nothing.
"""
function _couple! end

function _couple!(
    x_next, ::ExplicitCoupling, discrete::DiscreteThermal, chip_power::ChipPower, T, u, w, y
)
    s = static_power!(chip_power, T)
    _advance!(x_next, discrete, view(T, eachindex(x_next)), u, s, w)
    return s
end

function _couple!(
    x_next,
    coupling::ThetaCoupling,
    discrete::DiscreteThermal,
    chip_power::ChipPower,
    T,
    u,
    w,
    y,
)
    (; θ, passes, tol) = coupling
    x = view(T, eachindex(x_next))
    s = static_power!(chip_power, T)
    _advance!(x_next, discrete, x, u, s, w)
    for _ in 1:passes
        copyto!(y, x_next)
        s = static_power!(chip_power, _Blend(T, y, θ))
        _advance!(x_next, discrete, x, u, s, w)
        _largest_change(x_next, y) < tol && break
    end
    return s
end

"""
    _largest_change(a, b) -> Float64

Return the largest `|a[i] − b[i]|`, allocating nothing.
"""
function _largest_change(a, b)
    largest = 0.0
    for i in eachindex(a, b)
        largest = max(largest, abs(a[i] - b[i]))
    end
    return largest
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractRequirement

The supertype of how much a *Quantum* asks for, in a unit of its own, such as
[`Seconds`](@ref) or [`Cycles`](@ref): its service requirement. The time it takes follows from
its [`service_rate`](@ref) at the frequency it runs at, and the work it counts towards progress
from its [`progress_rate`](@ref).

A kind of requirement is a subtype with a method of [`amount`](@ref) and one of
`service_rate`, and of `progress_rate` where its progress is not its service. The rates depend on
the frequency and on the kind's own fields, never on the amount, which the manager counts down
as the *Quantum* is served.

# Examples
Cycles that each stall on memory for a fixed time, run at `F / (1 + s F)`:
```jldoctest
julia> import CalvanaEngine.Workload: amount, service_rate

julia> using CalvanaEngine.Workload: AbstractRequirement

julia> struct StalledCycles <: AbstractRequirement
           n::Float64    # cycles
           s::Float64    # s of stall per cycle
       end

julia> amount(r::StalledCycles) = r.n; service_rate(r::StalledCycles, F) = F / (1 + r.s * F);

julia> service_rate(StalledCycles(1e6, 1e-9), 1e9)    # half its cycles' time is stall
5.0e8
```
"""
abstract type AbstractRequirement end

"""
    Seconds(t)

A requirement of `t` seconds, whatever the frequency: a *Quantum* of a measured trace, which
lasts `t` at any clock. Its service and its progress are counted in seconds.
"""
struct Seconds <: AbstractRequirement
    "The seconds required."
    t::Float64
end

"""
    Cycles(n)

A requirement of `n` clock cycles, which last `n / F` seconds at a frequency `F`: a *Quantum* of
work that runs faster at a higher clock. Its service and its progress are counted in cycles.
"""
struct Cycles <: AbstractRequirement
    "The cycles required."
    n::Float64
end

"""
    amount(requirement::AbstractRequirement) -> Float64

Return how much `requirement` asks for, in its own unit: seconds for a [`Seconds`](@ref),
cycles for a [`Cycles`](@ref). A kind of requirement adds a method.
"""
function amount end

amount(r::Seconds) = r.t
amount(r::Cycles) = r.n

"""
    service_rate(requirement::AbstractRequirement, F) -> Float64

Return how much of `requirement`'s unit is served in one second at the frequency `F`, in Hz:
`1` for [`Seconds`](@ref), `F` for [`Cycles`](@ref). A kind of requirement adds a method. At a
rate of `0`, as for cycles at 0 Hz, a *Quantum* is never served.
"""
function service_rate end

service_rate(::Seconds, F) = 1.0
service_rate(::Cycles, F) = Float64(F)

"""
    progress_rate(requirement::AbstractRequirement, F) -> Float64

Return how much progress serving `requirement` makes in one second at the frequency `F`, in the
unit its workload model counts progress in: its [`service_rate`](@ref), unless its kind adds a
method. A kind that takes time and does no work, such as a wait counted in seconds in a model
that counts cycles, gives `0`.
"""
progress_rate(r::AbstractRequirement, F) = service_rate(r, F)

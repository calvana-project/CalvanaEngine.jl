# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A requirement is what queueing theory calls a service requirement: an amount in a unit of its
# own, served at a rate that depends on the frequency. A kind needs only its `service_rate`; the
# time a Quantum takes, what is left after a cut and the progress it makes all follow from it, in
# the manager, so a new kind runs unchanged. See `docs/src/workload/structure.md`.

"""
    AbstractRequirement

The supertype of how much a *Quantum* asks for, in a unit of its own, such as
[`Seconds`](@ref) or [`Cycles`](@ref): its service requirement. The time it takes follows from
its [`service_rate`](@ref) at the frequency it runs at, and the progress it makes from the same
rate at the nominal frequency: `τ` seconds served at `F` count as the time their service would
take at the nominal frequency, `τ · rate(F) / rate(F_nominal)`.

`Seconds` and `Cycles` are the kinds the engine is built on. Any other is a subtype with a
method of [`amount`](@ref) and one of `service_rate`, and runs unchanged: the rate depends on
the frequency and on the kind's own fields, never on the amount, which the manager counts down
as the *Quantum* is served. The roofline's [`Roofline`](@ref) is one, shipped as an add-on. A
workload model may ask for requirements of several kinds, its *Quanta* each of one.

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

A requirement of `t` seconds, whatever the frequency: a *Quantum* of a measured trace, or of
work bound by memory or a device, which lasts `t` at any clock. Its progress is `t`, whatever
the frequency serves it.
"""
struct Seconds <: AbstractRequirement
    "The seconds required."
    t::Float64
end

"""
    Cycles(n)

A requirement of `n` clock cycles, which last `n / F` seconds at a frequency `F`: a *Quantum* of
work that runs faster at a higher clock. Its progress is its time at the nominal frequency,
`n / F_nominal`, whatever the frequency serves it.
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

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ChipSimulator

What [`simulate!`](@ref) runs on: a chip's [`DiscreteThermal`](@ref), read and never
changed, so that several simulators may share it; the chip's power and workload, which hold
buffers and the workload's state, so that each simulator has its own; the *Coupling*; and
the buffers a call writes. [`build_simulator`](@ref) builds one. It holds no temperature: a
call is given them.

A caller reads its fields `discrete`, `chip_power`, `workload` and `coupling`.
"""
struct ChipSimulator{D<:DiscreteThermal,P<:ChipPower,W<:ChipWorkload,C<:AbstractCoupling}
    "The thermal model stepped at its `dt`."
    discrete::D
    "The chip's power, its buffers written by each call."
    chip_power::P
    "The chip's workload, advanced by each call."
    workload::W
    "How a step takes the static power."
    coupling::C
    "The input held through an *Event*, over the states."
    u::Vector{Float64}
    "The *Boundary Tiles*' part of that input, held through a call."
    u_boundary::Vector{Float64}
    "A work vector over the states, overwritten by every step."
    w::Vector{Float64}
    "A second work vector over the states, overwritten by every step."
    y::Vector{Float64}
end

function Base.show(io::IO, sim::ChipSimulator)
    n = length(sim.u)
    print(io, "ChipSimulator: ", n, " state", n == 1 ? "" : "s", ", dt = ", sim.discrete.dt)
    print(io, " s, ", sim.discrete.method, ", ", sim.coupling)
    return nothing
end

"""
    build_simulator(discrete::DiscreteThermal, chip_power::ChipPower, workload::ChipWorkload;
                    coupling::AbstractCoupling=ExplicitCoupling()) -> ChipSimulator

Return the [`ChipSimulator`](@ref) that runs `workload` on `chip_power` and `discrete`, its static
power taken within each step as `coupling` says. `discrete` is shared, read only;
`chip_power` and `workload` become the simulator's, which every call writes and advances.

# Errors

Throws `ArgumentError` where `discrete`, `chip_power` and `workload` were not all built for
the same chip.
"""
function build_simulator(
    discrete::DiscreteThermal,
    chip_power::ChipPower,
    workload::ChipWorkload;
    coupling::AbstractCoupling=ExplicitCoupling(),
)
    discrete.chip === chip_power.chip === workload.chip || throw(
        ArgumentError(
            "`discrete`, `chip_power` and `workload` were built for different chips; build " *
            "all three from the same `CompiledChip`",
        ),
    )
    n = size(discrete.R, 1)
    return ChipSimulator(
        discrete, chip_power, workload, coupling, zeros(n), zeros(n), zeros(n), zeros(n)
    )
end

"""
    _boundary_input!(u_boundary, discrete::DiscreteThermal, T_boundary) -> u_boundary

Write into `u_boundary` the part of a step's input the *Boundary Tiles*' temperatures
`T_boundary` give, which holds through a call. Allocates nothing.
"""
function _boundary_input!(u_boundary, discrete::DiscreteThermal, T_boundary)
    return mul!(u_boundary, discrete.G_boundary, T_boundary)
end

"""
    _event_input!(u, discrete::DiscreteThermal, p, u_boundary) -> u

Write into `u` the input held through an *Event*: the dynamic *Channels*' power `p` through
its matrix, plus the *Boundary Tiles*' part `u_boundary` (see [`_boundary_input!`](@ref)).
Allocates nothing.
"""
function _event_input!(u, discrete::DiscreteThermal, p, u_boundary)
    mul!(u, discrete.G_dynamic, p)
    u .+= u_boundary
    return u
end

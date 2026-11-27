# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Simulation

Turns a chip's thermal model into steps: [`discretize`](@ref) makes a
[`ChipThermal`](@ref CalvanaEngine.Thermal.ChipThermal) a [`DiscreteThermal`](@ref) at a fixed
step, by one of the *Discretizations* this module ships, and a *Coupling* says how a step
takes the static power, which depends on the temperatures the step changes.
[`simulate!`](@ref) runs a *Simulation* on a [`ChipSimulator`](@ref), and a
[`SimulationRecord`](@ref) keeps what it computed.

| File | Holds |
|---|---|
| `discretization/interface.jl` | [`AbstractDiscretization`](@ref), the form every step takes, and the two ways a step solves |
| `discretization/zero_order_hold.jl` | [`ZeroOrderHold`](@ref), exact, optionally masked |
| `discretization/euler.jl` | [`ForwardEuler`](@ref), [`BackwardEuler`](@ref) and [`CrankNicolson`](@ref) |
| `discretization/auto_discretization.jl` | [`AutoDiscretization`](@ref), which picks one |
| `discrete_thermal.jl` | [`DiscreteThermal`](@ref), [`discretize`](@ref), and the step functions a simulation calls |
| `coupling.jl` | [`AbstractCoupling`](@ref), [`ExplicitCoupling`](@ref) and [`ThetaCoupling`](@ref), how a step takes the static power |
| `simulator.jl` | [`ChipSimulator`](@ref) and [`build_simulator`](@ref) |
| `record.jl` | [`AbstractSimulationRecord`](@ref), [`SimulationRecord`](@ref), the seam a call records through, and the readers |
| `rows.jl` | a record's matrices read as rows, a table with Tables.jl |
| `simulate.jl` | [`simulate!`](@ref), one *Simulation*, and [`time_to_steps`](@ref), how many *Steps* a duration takes |
| `steady_state.jl` | the methods of [`steady_state`](@ref) that follow the static power to its own steady state |
| `reports.jl` | the method of [`tile_power`](@ref CalvanaEngine.Power.tile_power) that reads a record |

Nothing here is exported. Qualify a name as `CalvanaEngine.Simulation.discretize`, or import
it by name.
"""
module Simulation

using LinearAlgebra: Diagonal, I, Symmetric, cholesky, dot, eigen, mul!, transpose
using SparseArrays: SparseMatrixCSC, nnz, nonzeros, nzrange, rowvals, sparse
using SHA: SHA
using ..Description.Vocabulary: ClockDomain, VoltageDomain
using ..Compile: CompiledChip, nominal
using ..Compile.Catalog: Aligned
using ..Thermal: ChipThermal
import ..Thermal: steady_state
using ..Power:
    ChipPower,
    activity_type,
    dynamic_channels,
    dynamic_map,
    dynamic_power!,
    models,
    static_map,
    static_power!,
    static_voltage!,
    TilePower
import ..Power: tile_power
using ..Workload: ChipWorkload, activity_values, next_input!

"""
    DENSE_STATES

The largest number of states [`AutoDiscretization`](@ref) discretizes densely, and past
which [`discretize`](@ref) warns of a [`ZeroOrderHold`](@ref): a dense build there takes
seconds and its matrices some 32 MB each.
"""
const DENSE_STATES = 2_000

# Where the two forms cost the same, measured on random patterns: a fill of 0.14 at 1,028
# states, 0.17 at 256 and 0.20 at 2,000, and 0.15 for 1,028 × 64.
"""
    DENSE_FILL

The share of nonzero entries above which a step matrix is stored dense, near where a product
with the dense form and one with the sparse form take the same cycles.
"""
const DENSE_FILL = 0.15

# A sparse product pays some 4 cycles a row whatever the row holds, and a dense one some
# 0.3 a column: measured on 1,028 rows, dense was faster at every fill up to 16 columns
# (sparse 1.09 times dense at one entry a row), and sparse began to win at 20 (0.92 times).
"""
    DENSE_COLUMNS

The most columns a step matrix may have and still be stored dense whatever its fill.
"""
const DENSE_COLUMNS = 16

include("discretization/interface.jl")
include("discretization/zero_order_hold.jl")
include("discretization/euler.jl")
include("discretization/auto_discretization.jl")
include("discrete_thermal.jl")
include("coupling.jl")
include("simulator.jl")
include("record.jl")
include("rows.jl")
include("simulate.jl")
include("steady_state.jl")
include("reports.jl")

# --- the discretizations ------------------------------------------------------------------
public AbstractDiscretization, ZeroOrderHold, ForwardEuler, BackwardEuler, CrankNicolson
public AutoDiscretization

# --- a thermal model stepped --------------------------------------------------------------
public DiscreteThermal, discretize

# --- the static power within a step -------------------------------------------------------
public AbstractCoupling, ExplicitCoupling, ThetaCoupling

# --- a simulation -------------------------------------------------------------------------
public ChipSimulator, build_simulator, simulate!, time_to_steps
public AbstractSimulationRecord, SimulationRecord

# --- reading a record ---------------------------------------------------------------------
public temperatures, static_power_per_step, dynamic_power_per_event, steps_per_event
public times, event_numbers, event_per_step, dynamic_power_per_step, tile_temperatures
public temperature_rows, static_power_rows, dynamic_power_rows

# --- the steady state with the static power ---------------------------------------------
public steady_state

# --- the power on the Tiles -------------------------------------------------------------
public tile_power

end # module Simulation

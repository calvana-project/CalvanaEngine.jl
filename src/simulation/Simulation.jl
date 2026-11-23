# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Simulation

Steps a chip's thermal model, with its power and its workload: [`discretize`](@ref) turns a
[`ChipThermal`](@ref CalvanaEngine.Thermal.ChipThermal) into a [`DiscreteThermal`](@ref) at a
fixed step, by one of the discretizations this module ships.

| File | Holds |
|---|---|
| `discretization/interface.jl` | [`AbstractDiscretization`](@ref), the form every step takes, and the two ways a step solves |
| `discretization/zero_order_hold.jl` | [`ZeroOrderHold`](@ref), exact, optionally masked |
| `discretization/euler.jl` | [`ForwardEuler`](@ref), [`BackwardEuler`](@ref) and [`CrankNicolson`](@ref) |
| `discretization/calvana_default.jl` | [`CalvanaDefault`](@ref), which picks one of them |
| `discrete_thermal.jl` | [`DiscreteThermal`](@ref), [`discretize`](@ref), and the step functions a simulation calls |

Nothing here is exported. Qualify a name as `CalvanaEngine.Simulation.discretize`, or import it
by name.
"""
module Simulation

using LinearAlgebra: Diagonal, I, Symmetric, cholesky, eigen, mul!, transpose
using SparseArrays: SparseMatrixCSC, nonzeros, nzrange, rowvals, sparse
using SHA: SHA
using ..Compile: CompiledChip
using ..Thermal: ChipThermal
using ..Power: ChipPower, dynamic_map, static_map

"""
    DENSE_STATES

The largest number of states [`CalvanaDefault`](@ref) discretizes densely, and past which
[`discretize`](@ref) warns of a [`ZeroOrderHold`](@ref): 2,000, where a dense build takes
seconds and its matrices some 32 MB each.
"""
const DENSE_STATES = 2_000

include("discretization/interface.jl")
include("discretization/zero_order_hold.jl")
include("discretization/euler.jl")
include("discretization/calvana_default.jl")
include("discrete_thermal.jl")

# --- the discretizations ----------------------------------------------------------------------
public AbstractDiscretization, ZeroOrderHold, ForwardEuler, BackwardEuler, CrankNicolson
public CalvanaDefault

# --- a thermal model stepped --------------------------------------------------------------
public DiscreteThermal, discretize

end # module Simulation

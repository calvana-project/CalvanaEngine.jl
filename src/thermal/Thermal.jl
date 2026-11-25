# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Thermal

Turns a [`CompiledChip`](@ref CalvanaEngine.Compile.CompiledChip) into its continuous thermal
model, `ẋ = A x + B_power P + B_boundary T_b`, a [`ChipThermal`](@ref): [`build_thermal`](@ref)
builds it, through a conductance model that a caller may replace; [`steady_state`](@ref) gives
its temperatures at a constant power, and [`time_constants`](@ref) how fast it moves. Nothing
here discretizes the model or computes power.

| File | Holds |
|---|---|
| `model/model_arguments.jl` | what a conductance model is passed for each place two *Tiles* meet, read from the chip and converted to SI |
| `model/thermal_model.jl` | [`ChipThermal`](@ref) and [`build_thermal`](@ref), and the conductance matrix it is cut from |
| `model/steady_state.jl` | [`steady_state`](@ref) |
| `model/time_constants.jl` | [`time_constants`](@ref) |
| `conductance/` | the submodule [`Conductance`](@ref CalvanaEngine.Thermal.Conductance): what a conductance model is, and the models the engine ships |

Nothing here is exported by the module; `using CalvanaEngine` gives [`build_thermal`](@ref). Qualify
another name as `CalvanaEngine.Thermal.time_constants`, or import it by name.
"""
module Thermal

using LinearAlgebra: Diagonal, Symmetric, eigvals
using SparseArrays: SparseMatrixCSC, nonzeros, nzrange, rowvals, sparse
using ..Geometry: AARegion, area, shapes
using ..Compile:
    CompiledChip,
    edges,
    interface,
    lateral,
    layer,
    layer_properties,
    metres_per_unit,
    nstates,
    ntiles,
    region,
    vertical,
    vertical_coupling

include("conductance/Conductance.jl")

using .Conductance:
    AbstractConductanceModel, PathToBoundary, lateral_conductance, vertical_conductance
using ..Utilities: _as_written

include("model/model_arguments.jl")
include("model/thermal_model.jl")
include("model/steady_state.jl")
include("model/time_constants.jl")

# --- the model -------------------------------------------------------------------------------
public ChipThermal, build_thermal, steady_state, time_constants

# --- conductance models ----------------------------------------------------------------------
public Conductance

end # module Thermal

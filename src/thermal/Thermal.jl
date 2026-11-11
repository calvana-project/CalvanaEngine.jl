# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Thermal

Turns a [`CompiledChip`](@ref CalvanaEngine.Compile.CompiledChip) into its continuous thermal
model, `ẋ = A x + B_power P + B_boundary T_b`: [`thermal`](@ref) builds it, through a
conductance model that a caller may replace, and [`time_constants`](@ref) reads how fast it
moves. Nothing here discretizes the model or computes power.

| File | Holds |
|---|---|
| `model/model_arguments.jl` | what a conductance model is passed for each place two *Tiles* meet, read from the chip and converted to SI |
| `model/thermal_model.jl` | [`thermal`](@ref), and the conductance matrix it is cut from |
| `model/time_constants.jl` | [`time_constants`](@ref) |
| `conductance/` | the submodule [`Conductance`](@ref CalvanaEngine.Thermal.Conductance): what a conductance model is, and the models the engine ships |

Nothing here is exported: qualify a name as `CalvanaEngine.Thermal.thermal`, or import it by
name.
"""
module Thermal

using LinearAlgebra: Diagonal, Symmetric, eigvals
using SparseArrays: SparseMatrixCSC, nonzeros, nzrange, rowvals, sparse
using ..Geometry: AARegion, area, shapes
using ..Compile: CompiledChip, edges, lateral, nstates, ntiles, region, vertical

include("conductance/Conductance.jl")

using .Conductance:
    AbstractConductanceModel, PathToBoundary, lateral_conductance, vertical_conductance
# Internal, but shared: the conductance checks here and in `Conductance` show a model the
# same way in their messages.
using .Conductance: _model_as_written

include("model/model_arguments.jl")
include("model/thermal_model.jl")
include("model/time_constants.jl")

# --- the model -------------------------------------------------------------------------------
public thermal, time_constants

# --- conductance models ----------------------------------------------------------------------
public Conductance

end # module Thermal

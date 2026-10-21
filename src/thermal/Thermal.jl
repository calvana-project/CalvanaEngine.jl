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
| `conductance.jl` | [`AbstractConductanceModel`](@ref), the two methods every conductance model adds, [`lateral_conductance`](@ref) and [`vertical_conductance`](@ref), and [`validate_conductance_model`](@ref) |
| `model_arguments.jl` | what a conductance model is passed for each place two *Tiles* meet, read from the chip and converted to SI |
| `one_dimensional.jl` | [`OneDimensional`](@ref), the conductance model [`thermal`](@ref) uses unless told otherwise |
| `thermal_model.jl` | [`thermal`](@ref) and [`time_constants`](@ref) |

Nothing here is exported: qualify a name as `CalvanaEngine.Thermal.thermal`, or import it by
name.
"""
module Thermal

using LinearAlgebra: Diagonal, Symmetric, eigvals
using SparseArrays: SparseMatrixCSC, sparse
using ..Geometry: AARegion, Coincident, X_AXIS, Y_AXIS, area, shapes
using ..Compile: CompiledChip, edges, lateral, nstates, ntiles, region, vertical

include("model_arguments.jl")
include("conductance.jl")
include("one_dimensional.jl")
include("thermal_model.jl")

# --- the model -------------------------------------------------------------------------------
public thermal, time_constants

# --- conductance models ----------------------------------------------------------------------
public AbstractConductanceModel, lateral_conductance, vertical_conductance
public validate_conductance_model, OneDimensional

end

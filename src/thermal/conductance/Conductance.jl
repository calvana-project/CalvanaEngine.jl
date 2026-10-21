# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Conductance

What a conductance model is, and the models the engine ships. A conductance model turns each
place two *Tiles* meet into a conductance, and
[`thermal`](@ref CalvanaEngine.Thermal.thermal) builds its model through one. Part of
[`Thermal`](@ref CalvanaEngine.Thermal), and reachable as `CalvanaEngine.Thermal.Conductance`.

| File | Holds |
|---|---|
| `interface.jl` | [`AbstractConductanceModel`](@ref), the two methods every model adds, [`lateral_conductance`](@ref) and [`vertical_conductance`](@ref), and [`validate_conductance_model`](@ref) |
| `models/one_dimensional.jl` | [`OneDimensional`](@ref), the model `thermal` uses unless told otherwise |

Nothing here reads a chip: a model is passed numbers only. Nothing is exported: qualify a name
as `CalvanaEngine.Thermal.Conductance.OneDimensional`, or import it by name.
"""
module Conductance

using ...Geometry: Coincident, X_AXIS

include("interface.jl")
include("models/one_dimensional.jl")

# --- what a model is ------------------------------------------------------------------------
public AbstractConductanceModel, lateral_conductance, vertical_conductance
public validate_conductance_model

# --- the models -----------------------------------------------------------------------------
public OneDimensional

end # module Conductance

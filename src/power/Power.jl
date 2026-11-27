# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Power

A chip's power: what a power model is, the models the engine ships, and [`build_power`](@ref),
which sets up a compiled chip's power for a simulation to evaluate at every step. A power
model is the assembly of a dynamic model, which turns voltages, frequencies and *Activity*
values into power, and a static model, which turns voltages and temperatures into power; each
computes one value per *Channel*, in place, and allocates nothing.

| File | Holds |
|---|---|
| `activity.jl` | [`AbstractActivity`](@ref), the values a dynamic model reads and a workload writes, [`activity_type`](@ref), which names a model's, [`NoActivity`](@ref), [`combine_activities`](@ref), which combines several into one step's, and [`weighted_field_mean`](@ref), the mean field by field that it combines by default |
| `interface.jl` | the two families, [`AbstractDynamicModel`](@ref) and [`AbstractStaticModel`](@ref), the methods each model adds, [`dynamic_power!`](@ref), [`static_voltage!`](@ref) and [`static_power!`](@ref), [`instantiate`](@ref), which builds a model for one chip, and [`PowerModel`](@ref), one model of each family |
| `models/cmos_dynamic.jl` | [`CMOSDynamic`](@ref), the switching power of CMOS logic, and [`CMOSActivity`](@ref), what it reads |
| `models/roofline_dynamic.jl` | [`RooflineDynamic`](@ref), the switching power of hardware bound by its clock up to a knee and by memory above it, and [`RooflineActivity`](@ref), what it reads |
| `models/no_dynamic.jl` | [`NoDynamic`](@ref), the dynamic model of no power |
| `models/no_static.jl` | [`NoStatic`](@ref), the static model of no power |
| `models/exponential_static.jl` | [`ExponentialStaticLaw`](@ref), leakage exponential in voltage and temperature, and [`ExponentialStatic`](@ref), the static model built from it for one chip |
| `library.jl` | [`power_model_library`](@ref), the models the engine ships, and [`add_power_model!`](@ref) |
| `power_model_document.jl` | the keys a *Power model document* names each model's type by, [`DYNAMIC_MODELS`](@ref) and [`STATIC_MODELS`](@ref); a model built from a document and written back, [`parse_power_model`](@ref), [`load_power_model`](@ref) and [`emit_power_model`](@ref); and [`load_power_models`](@ref), every document a chip document binds |
| `chip_power.jl` | [`ChipPower`](@ref), a chip's power set up, its step functions and its maps |
| `power_setup.jl` | [`build_power`](@ref), which takes the *Channels* from the chip's *Drives* and builds a `ChipPower`, and [`dynamic_channels`](@ref)'s form taking the chip and the models |
| `reports.jl` | [`tile_power`](@ref), the power on every *Tile* from each *Channel*'s, which returns a [`TilePower`](@ref), and [`power_density`](@ref), per square metre |

Nothing here is exported by the module; `using CalvanaEngine` gives [`build_power`](@ref),
[`power_model_library`](@ref) and [`load_power_models`](@ref). Qualify another name as
`CalvanaEngine.Power.PowerModel`, or import it by name.
"""
module Power

using SparseArrays: SparseMatrixCSC, findnz, rowvals, sparse
using ..Geometry: area
using ..Description: ChipDescription
using ..Description.Vocabulary: ClockDomain, PowerModelType, VoltageDomain, declared_symbols
using ..Description.Tree: domain_property
using ..Description.Format:
    emit_power_model_document, load_power_model_document, parse_power_model_document
using ..Compile:
    CompiledChip,
    activity_map,
    codes,
    drive_map,
    drives,
    metres_per_unit,
    ntiles,
    power_weights,
    region,
    regions,
    used_codes
using ..Utilities: _as_written

include("activity.jl")
include("interface.jl")
include("models/cmos_dynamic.jl")
include("models/roofline_dynamic.jl")
include("models/no_dynamic.jl")
include("models/no_static.jl")
include("models/exponential_static.jl")
include("library.jl")
include("power_model_document.jl")
include("chip_power.jl")
include("power_setup.jl")
include("reports.jl")

# --- the Activity values ---------------------------------------------------------------------
public AbstractActivity, activity_type, NoActivity, combine_activities, weighted_field_mean

# --- what a model is ------------------------------------------------------------------------
public AbstractDynamicModel, AbstractStaticModel, PowerModel
public dynamic_power!, static_voltage!, static_power!, instantiate
public model_parameter_names, model_parameters

# --- the models -----------------------------------------------------------------------------
public CMOSDynamic, CMOSActivity, NoDynamic
public RooflineDynamic, RooflineActivity
public ExponentialStaticLaw, ExponentialStatic, NoStatic
public power_model_library, add_power_model!

# --- the power model document -----------------------------------------------------------------
public DYNAMIC_MODELS, STATIC_MODELS
public parse_power_model, load_power_model, emit_power_model, load_power_models

# --- the stage and its steps ------------------------------------------------------------------
public build_power, ChipPower, dynamic_map, static_map, dynamic_channels, models

# --- the reports ------------------------------------------------------------------------------
public TilePower, tile_power, power_density

end # module Power

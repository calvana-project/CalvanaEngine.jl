# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    power_model_library() -> Dict{Symbol,PowerModel}

Return the power models the engine ships, by the name a chip document gives them in
`power_model:`, as a new dictionary: add to it, directly or with
[`add_power_model!`](@ref), and align it for a chip with
[`align_power_models`](@ref CalvanaEngine.Compile.Catalog.align_power_models)`(catalog, library)`,
which [`build_power`](@ref) takes.

- **`:default`**: [`CMOSDynamic`](@ref) with [`ExponentialStaticLaw`](@ref) of `icc = 1e4`
  A/m², `vexp = 1`, doubling every `0.1` V above `0.8` V and every `25` K above `318` K.
- **`:roofline`**: [`RooflineDynamic`](@ref), for hardware bound by its clock up to a knee and
  by memory above it, with the same leakage.
- **`:none`**: [`NoDynamic`](@ref) and [`NoStatic`](@ref), a model that draws no power.

!!! warning "The leakage's constants are illustrative"
    They are orders of magnitude, about 0.8 W/cm² of leakage at 0.8 V and 45 °C, chosen so
    that examples and first tests run. They are not calibrated to any technology.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: power_model_library

julia> sort!(collect(keys(power_model_library())))
3-element Vector{Symbol}:
 :default
 :none
 :roofline
```
"""
function power_model_library()
    leakage = ExponentialStaticLaw(;
        icc=1e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=25.0
    )
    return Dict{Symbol,PowerModel}(
        :default => PowerModel(CMOSDynamic(), leakage),
        :roofline => PowerModel(RooflineDynamic(), leakage),
        :none => PowerModel(NoDynamic(), NoStatic()),
    )
end

"""
    add_power_model!(library::AbstractDict{Symbol,PowerModel}, name::Symbol, model::PowerModel)
        -> library

Add `model` to `library` under `name`, the name a chip document gives it in `power_model:`,
and return `library`. Logs a warning where `library` already holds a model of that name,
which `model` then replaces.

# Examples
```jldoctest
julia> using CalvanaEngine.Power:
           CMOSDynamic, ExponentialStaticLaw, PowerModel, add_power_model!, power_model_library

julia> sram = PowerModel(CMOSDynamic(), ExponentialStaticLaw(; icc=4e3, vexp=1.0,
                         vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=25.0));

julia> library = add_power_model!(power_model_library(), :sram, sram);

julia> sort!(collect(keys(library)))
4-element Vector{Symbol}:
 :default
 :none
 :roofline
 :sram
```
"""
function add_power_model!(
    library::AbstractDict{Symbol,PowerModel}, name::Symbol, model::PowerModel
)
    haskey(library, name) &&
        @warn "the power model `:$(name)` replaces the one the library held under that name"
    library[name] = model
    return library
end

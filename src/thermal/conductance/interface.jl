# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractConductanceModel

The supertype of a conductance model, which turns each place two *Tiles* meet into a
conductance in W/K. A model is a subtype with one method of [`lateral_conductance`](@ref),
for two *Tiles* of one *Layer* facing each other, and one of
[`vertical_conductance`](@ref), for two *Tiles* of *Layers* in *Contact*. [`thermal`](@ref CalvanaEngine.Thermal.thermal)
calls them once for each such place, and [`PathToBoundary`](@ref) is the model it uses
unless told otherwise.

Add the methods to the functions of this module, by `import` or by qualifying them: a
function of the same name defined elsewhere is a different function, and `thermal` never
calls it. [`validate_conductance_model`](@ref) checks a new model on a small case.

# Examples
```jldoctest
julia> import CalvanaEngine.Thermal.Conductance: lateral_conductance, vertical_conductance

julia> using CalvanaEngine.Thermal.Conductance:
           AbstractConductanceModel, OneDimensional, validate_conductance_model

julia> struct Scaled <: AbstractConductanceModel
           factor::Float64
       end

julia> lateral_conductance(model::Scaled, edge, a, b) =
           model.factor * lateral_conductance(OneDimensional(), edge, a, b);

julia> vertical_conductance(model::Scaled, edge, a, b, interface) =
           model.factor * vertical_conductance(OneDimensional(), edge, a, b, interface);

julia> validate_conductance_model(Scaled(2.0))
Scaled(2.0)

julia> validate_conductance_model(Scaled(-1.0))
ERROR: ArgumentError: `lateral_conductance` returned -0.0375 W/K for `Scaled(-1.0)` on two silicon Tiles 1 mm apart; a conductance must be finite and positive
[...]
```
"""
abstract type AbstractConductanceModel end

"""
    lateral_conductance(model::AbstractConductanceModel, edge, a, b) -> Float64

Return the conductance, in W/K, across `edge`, where two *Tiles* of one *Layer*, `a` and
`b`, face each other. A conductance model adds a method;
[`thermal`](@ref CalvanaEngine.Thermal.thermal) calls it once for each edge of
[`lateral`](@ref CalvanaEngine.Compile.lateral)`(chip)`, and refuses a result that is
negative, infinite or `NaN`.

Every length is in metres, every *Area* in square metres, and every property in SI.

- **`edge`** has the fields of an edge of `lateral(chip)`: `a` and `b`, the two *Tiles*'
  numbers, `a` the west or south one; `axis`, `X_AXIS` where they face across a line of
  constant `x`; `at`, the *Coordinate* of `a`'s *Face* on that axis; `span`, the length over
  which they face; `gap`, the distance between their *Faces*; and `label`, how much of each
  *Face* the span covers.
- **`a` and `b`** each describe one *Tile*: its `centroid`, an `(x, y)` pair; its `area`; its
  *Layer*'s `thickness`; its *Material*'s `conductivity`, `density` and `specific_heat`; its
  `coupling`, the floorplan's positive multiplier on vertical conduction over it; and
  `boundary`, whether it is held at a fixed temperature.

Two *Tiles* facing each other in two places past something between them give two edges,
and their conductances add.
"""
function lateral_conductance end

"""
    vertical_conductance(model::AbstractConductanceModel, edge, a, b, interface) -> Float64

Return the conductance, in W/K, across `edge`, where a *Tile* `a` of a lower *Layer* and a
*Tile* `b` of the *Layer* resting on it share an *Area*. A conductance model adds a method;
[`thermal`](@ref CalvanaEngine.Thermal.thermal) calls it once for each edge of
[`vertical`](@ref CalvanaEngine.Compile.vertical)`(chip)`, and refuses a result that is
negative, infinite or `NaN`.

- **`edge`** has the fields `a` and `b`, the two *Tiles*' numbers, and `shared`, the *Area*
  they share, in square metres.
- **`a` and `b`** describe the two *Tiles* in SI, with the fields [`lateral_conductance`](@ref)
  lists.
- **`interface`** is the *Interface* on the *Contact*, as its `thickness`, in metres, and its
  `conductivity`; `nothing` where the *Contact* has none.
"""
function vertical_conductance end

"""
    validate_conductance_model(model::AbstractConductanceModel) -> model

Check that `model` is a conductance model [`thermal`](@ref CalvanaEngine.Thermal.thermal) can use: call its
[`lateral_conductance`](@ref) on two silicon *Tiles* of 1 mm side side by side, 1 mm apart,
and its [`vertical_conductance`](@ref) on a copper *Tile* resting on one of them through a
paste, and check that each returns a `Float64` that is finite and positive. Return `model`.

Julia enforces no interface, so this is the check a new model can be run through before
`thermal` meets it on a whole chip.

# Errors

Throws `ArgumentError` where `model` has no method of either function, or where a method
returns anything but a finite, positive `Float64`. A method that throws on the small case
throws through this function unchanged.

See [`AbstractConductanceModel`](@ref) for an example.
"""
function validate_conductance_model(model::AbstractConductanceModel)
    silicon = (; conductivity=150.0, density=2330.0, specific_heat=700.0)
    tile(x, y; material=silicon, thickness=5e-4) = (;
        centroid=(x, y),
        area=1e-6,
        thickness,
        material.conductivity,
        material.density,
        material.specific_heat,
        coupling=1.0,
        boundary=false,
    )
    west, east = tile(5e-4, 5e-4), tile(2.5e-3, 5e-4)
    copper = (; conductivity=400.0, density=8960.0, specific_heat=385.0)
    above = tile(5e-4, 5e-4; material=copper, thickness=1e-3)
    facing = (; a=1, b=2, axis=X_AXIS, at=1e-3, span=1e-3, gap=1e-3, label=Coincident)
    stacked = (; a=1, b=3, shared=1e-6)
    paste = (; thickness=1e-4, conductivity=5.0)
    for (name, f, args, case) in (
        (
            :lateral_conductance,
            lateral_conductance,
            (facing, west, east),
            "two silicon Tiles 1 mm apart",
        ),
        (
            :vertical_conductance,
            vertical_conductance,
            (stacked, west, above, paste),
            "a copper Tile on a silicon Tile",
        ),
    )
        hasmethod(f, Tuple{typeof(model),map(typeof, args)...}) || throw(
            ArgumentError(
                "`$(nameof(typeof(model)))` has no method of `$(name)`; add one as " *
                "`CalvanaEngine.Thermal.Conductance.$(name)(model::$(nameof(typeof(model))), …)`",
            ),
        )
        g = f(model, args...)
        (g isa Float64 && isfinite(g) && g > 0) || throw(
            ArgumentError(
                "`$(name)` returned $(repr(g)) W/K for `$(_model_as_written(model))` on $(case); a " *
                "conductance must be finite and positive",
            ),
        )
    end
    return model
end

# Julia prints a type's full path unless its name is visible from the `:module` of the
# context, `Main` by default, so a message would depend on the caller's imports. The type's
# own module always sees the name.
"""
    _model_as_written(model) -> String

Return `model` as a caller writes it, such as `Scaled(-1.0)`: its type by its short name,
whatever the caller has imported, and its fields.
"""
_model_as_written(model) = repr(model; context=:module => parentmodule(typeof(model)))

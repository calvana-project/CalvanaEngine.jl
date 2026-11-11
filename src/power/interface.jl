# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractDynamicModel

The supertype of a dynamic power model, which turns each *Channel*'s voltage, frequency and
trace values into its power. A model is a subtype with one method of
[`dynamic_power!`](@ref) and one of [`trace_fields`](@ref); an instance holds the model's
constants, if it has any. [`PowerModel`](@ref) pairs one with a static model.

Add the methods to the functions of this module, by `import` or by qualifying them: a
function of the same name defined elsewhere is a different function, and the engine never
calls it.

# Examples
```jldoctest
julia> import CalvanaEngine.Power: dynamic_power!, trace_fields

julia> using CalvanaEngine.Power: AbstractDynamicModel

julia> struct Switching <: AbstractDynamicModel end    # p = V² F C

julia> trace_fields(::Switching) = (:capacitance,);

julia> function dynamic_power!(p, ::Switching, V, F, X)
           @views @. p = V^2 * F * X[:, 1]
           return p
       end;

julia> dynamic_power!(zeros(2), Switching(), [0.8, 1.0], [2e9, 1e9], [1e-9; 2e-9;;])
2-element Vector{Float64}:
 1.2800000000000002
 2.0
```
"""
abstract type AbstractDynamicModel end

"""
    AbstractStaticModel

The supertype of a static power model, which turns each *Channel*'s voltage and temperature
into power. A model is a subtype with a method of [`static_voltage!`](@ref), which takes the
voltages when they change and computes once what depends on them alone, and one of
[`static_power!`](@ref), which takes the temperatures at every step. A model that needs
something of each *Channel* from the chip, such as its *Leaf*'s *Area*, is written without it,
and adds a method of [`instantiate`](@ref) returning its form built for one chip, which holds
what `static_voltage!` computes and is the form both are called with. [`PowerModel`](@ref)
pairs one with a dynamic model.

Add the methods to the functions of this module, by `import` or by qualifying them, as for
[`AbstractDynamicModel`](@ref).
"""
abstract type AbstractStaticModel end

"""
    dynamic_power!(p, model::AbstractDynamicModel, V, F, X) -> p

Write into `p`, for each *Channel*, the dynamic power of one whole *Leaf* it covers, in W,
and return `p`. A dynamic model adds a method.

Every *Leaf* a *Channel* covers draws that power. The model computes it for the *Leaf*
whole, never for a part of it: how much of it each *Tile* of the *Leaf* takes is applied
afterwards, by the simulation, and the model is not told.

- **`V`** holds each *Channel*'s voltage, in V, and **`F`** its frequency, in Hz.
- **`X`** holds each *Channel*'s trace values, one row per *Channel* and one column per
  field, in the order [`trace_fields`](@ref)`(model)` names them.

`p`, `V`, `F` and the rows of `X` are as long as each other, and may be views. A method
allocates nothing: the simulation calls it whenever a voltage, a frequency or the trace
changes.
"""
function dynamic_power! end

"""
    trace_fields(model::AbstractDynamicModel) -> Tuple{Vararg{Symbol}}

Return the names of the trace values `model` reads for each *Channel*, in the order of the
columns of the `X` [`dynamic_power!`](@ref) is passed. A dynamic model adds a method; one
that reads no trace returns `()`.
"""
function trace_fields end

"""
    static_voltage!(model::AbstractStaticModel, V) -> model

Take each *Channel*'s voltage, in V, and compute what the static power depends on through the
voltage alone, keeping it in `model` for [`static_power!`](@ref); return `model`. A static
model adds a method.

The simulation calls it whenever a voltage changes, and before the first `static_power!`.
`V` is as long as the *Channels* `model` was built for by [`instantiate`](@ref), and may be a
view. A method allocates nothing.
"""
function static_voltage! end

"""
    static_power!(s, model::AbstractStaticModel, T) -> s

Write into `s`, for each *Channel*, the static power its whole *Leaf* would draw at the
*Channel*'s temperature and at the voltage [`static_voltage!`](@ref) last gave it, in W, and
return `s`. A static model adds a method.

- **`T`** holds each *Channel*'s temperature, that of the one *Tile* the *Channel* stands
  for, in the unit the model's constants are written in.

As for [`dynamic_power!`](@ref), the model computes the power of the *Leaf* whole: how much
of it the *Tile* takes is applied afterwards, by the simulation, and the model is not told.

`s` and `T` are as long as each other, and as the *Channels* `model` was built for by
[`instantiate`](@ref), and may be views. A method allocates nothing: the simulation calls it
at every step.
"""
function static_power! end

"""
    instantiate(model, channels) -> model, or its form for one chip

Return `model` built for the *Channels* `channels` describes, the form the simulation calls:
everything the model needs of each *Channel* from the chip, and everything it can compute
before the first step, computed once. Called once for each model, when the *Channels* are
numbered; `model` is not changed, and may be instantiated again for another chip.

`channels` holds one entry per *Channel*, in the order of the *Channels*:

- **`area`**, for a static model, the *Area* of each *Channel*'s *Leaf*, in m².

A model that needs nothing of the chip adds no method: it is returned as it is.
"""
function instantiate end

instantiate(model::AbstractDynamicModel, channels) = model
instantiate(model::AbstractStaticModel, channels) = model

"""
    PowerModel(dynamic::AbstractDynamicModel, static::AbstractStaticModel)

A power model: a dynamic model and a static model, evaluated together for the *Tiles* a
*Node* naming the model covers. Read the two from the fields `dynamic` and `static`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, ExponentialLeakage, PowerModel

julia> leakage = ExponentialLeakage(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                      tbase=2.0, tnom=318.0, tstep=20.0);

julia> cmos = PowerModel(CMOSDynamic(), leakage);

julia> cmos isa PowerModel{CMOSDynamic,ExponentialLeakage}
true
```
"""
struct PowerModel{D<:AbstractDynamicModel,S<:AbstractStaticModel}
    "The dynamic model."
    dynamic::D
    "The static model."
    static::S
end

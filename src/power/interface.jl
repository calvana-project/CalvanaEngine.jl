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
into its power. A model is a subtype with one method of [`static_power!`](@ref); an instance
is built for one chip, and holds the model's constants and what it needs of each *Channel*,
such as its *Area*. [`PowerModel`](@ref) pairs one with a dynamic model.

Add the method to the function of this module, by `import` or by qualifying it, as for
[`AbstractDynamicModel`](@ref).
"""
abstract type AbstractStaticModel end

"""
    dynamic_power!(p, model::AbstractDynamicModel, V, F, X) -> p

Write into `p` the dynamic power of each *Channel*, in W, and return `p`. A dynamic model
adds a method.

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
    static_power!(s, model::AbstractStaticModel, V, T) -> s

Write into `s` the static power of each *Channel*, in W, and return `s`. A static model adds
a method.

- **`V`** holds each *Channel*'s voltage, in V.
- **`T`** holds each *Channel*'s temperature, in the unit the model's constants are written
  in.

`s`, `V` and `T` are as long as each other, and as the *Channels* `model` was built for, and
may be views. A method allocates nothing:
the simulation calls it at every step.
"""
function static_power! end

"""
    PowerModel(dynamic::AbstractDynamicModel, static::AbstractStaticModel)

A power model: a dynamic model and a static model, evaluated together for the *Tiles* a
*Node* naming the model covers. Read the two from the fields `dynamic` and `static`.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, ExponentialLeakage, PowerModel

julia> leakage = ExponentialLeakage([1e-6, 2e-6]; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8,
                                    vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0);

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

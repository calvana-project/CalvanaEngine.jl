# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractDynamicModel

The supertype of a dynamic power model, which turns each *Channel*'s voltage, frequency and
*Activity* values into its power. A model is a subtype with one method of
[`dynamic_power!`](@ref) and one of [`activity_type`](@ref), naming the
[`AbstractActivity`](@ref) it reads; an instance holds the model's constants, if it has any.
[`PowerModel`](@ref) pairs one with a static model. Every dynamic model also has one method of
[`model_parameter_names`](@ref) and one of [`model_parameters`](@ref), which say what a
*Power model document* writes for it.

Add the methods to the functions of this module, by `import` or by qualifying them: a
function of the same name defined elsewhere is a different function, and the engine never
calls it.

# Examples
```jldoctest
julia> import CalvanaEngine.Power: activity_type, dynamic_power!

julia> using CalvanaEngine.Power: AbstractActivity, AbstractDynamicModel

julia> struct Switching <: AbstractDynamicModel end    # p = V² F C

julia> struct SwitchingActivity <: AbstractActivity
           capacitance::Float64
       end

julia> activity_type(::Switching) = SwitchingActivity;

julia> function dynamic_power!(p, ::Switching, V, F, a::AbstractVector{SwitchingActivity})
           for k in eachindex(p, V, F, a)
               p[k] = V[k]^2 * F[k] * a[k].capacitance
           end
           return p
       end;

julia> a = [SwitchingActivity(1e-9), SwitchingActivity(2e-9)];

julia> dynamic_power!(zeros(2), Switching(), [0.8, 1.0], [2e9, 1e9], a)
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
something of each *Channel* from the chip, such as its *Leaf*'s *Area*, is built for one chip
by [`instantiate`](@ref) from a value that holds its formula and constants for any chip, such
as an [`ExponentialStaticLaw`](@ref), which is not itself a model. [`PowerModel`](@ref) pairs
one, or the value it is built from, with a dynamic model. Every static model a user writes, or
the value it is built from where the two differ, such as an `ExponentialStaticLaw`, also has
one method of [`model_parameter_names`](@ref) and one of [`model_parameters`](@ref), as a
dynamic model does; a model built for a chip by `instantiate` needs neither.

Add the methods to the functions of this module, by `import` or by qualifying them, as for
[`AbstractDynamicModel`](@ref).
"""
abstract type AbstractStaticModel end

"""
    dynamic_power!(p, model::AbstractDynamicModel, V, F, a) -> p

Write into `p`, for each *Channel*, the dynamic power of one whole *Leaf* it covers, in W,
and return `p`. A dynamic model adds a method.

Every *Leaf* a *Channel* covers draws that power. The model computes it for the *Leaf*
whole, never for a part of it: how much of it each *Tile* of the *Leaf* takes is applied
afterwards, by the simulation, and the model is not told.

- **`V`** holds each *Channel*'s voltage, in V, and **`F`** its frequency, in Hz.
- **`a`** holds each *Channel*'s *Activity* values, of the type
  [`activity_type`](@ref)`(model)` returns.

`p`, `V`, `F` and `a` are as long as each other, and may be views. A method allocates
nothing: the simulation calls it whenever a voltage, a frequency or an *Activity*'s values
change.
"""
function dynamic_power! end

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
    instantiate(x, channels) -> a model built for one chip

Return the model `x` stands for, built for the *Channels* `channels` describes: everything it
needs of each *Channel* from the chip, and everything it can compute before the first step,
computed once. `x` is a model, or what one is built from, such as an
[`ExponentialStaticLaw`](@ref). Called once for each, when the *Channels* are numbered; `x` is
not changed, and may be instantiated again for another chip.

`channels` holds one entry per *Channel*, in the order of the *Channels*:

- **`area`**, for a static model, the *Area* of each *Channel*'s *Leaf*, in m².

A model that needs nothing of the chip adds no method: it is returned as it is.
"""
function instantiate end

instantiate(model::AbstractDynamicModel, channels) = model
instantiate(model::AbstractStaticModel, channels) = model

"""
    model_parameter_names(T::Type) -> Tuple{Vararg{Symbol}}

Return the parameters of the power model type `T`: the keys a *Power model document* writes
for it, and the keywords its constructor takes. Part of the interface of every dynamic model,
and of every static model a user writes or the value it is built from, such as an
[`ExponentialStaticLaw`](@ref): such a type has one method of this function and one of
[`model_parameters`](@ref), and no default stands in for either, since a type's parameters
need not be its fields.

The two answer the questions a document asks of a type:

- **`model_parameter_names(T)`**, which keys build a `T`, asked before one is built: a reader
  refuses a document whose keys are not these, listing them;
- **[`model_parameters`](@ref)`(m)`**, what keys and values a model `m` is written as: a
  writer writes them.

They agree, and the constructor takes them: `T(; model_parameters(m)...) == m`, and
`keys(model_parameters(m)) == model_parameter_names(T)`, in that order, which is the order a
writer writes them in. Every parameter is a real number, since a document writes numbers. A
type of no parameters returns `()` and `(;)`.

Add the methods to the functions of this module, as for [`AbstractDynamicModel`](@ref).

# Examples
A dynamic model of one parameter, `k`, which stores the capacitance it gives rather than `k`
itself:
```jldoctest
julia> import CalvanaEngine.Power: model_parameter_names, model_parameters

julia> using CalvanaEngine.Power: AbstractDynamicModel

julia> struct Scaled <: AbstractDynamicModel
           capacitance::Float64    # k × 1 nF
       end

julia> Scaled(; k) = Scaled(k * 1e-9);

julia> model_parameter_names(::Type{Scaled}) = (:k,);

julia> model_parameters(m::Scaled) = (k=m.capacitance / 1e-9,);

julia> m = Scaled(; k=2.0);

julia> model_parameter_names(Scaled), fieldnames(Scaled)    # what a document writes, and what is stored
((:k,), (:capacitance,))

julia> Scaled(; model_parameters(m)...) == m
true
```
"""
function model_parameter_names end

"""
    model_parameters(m) -> NamedTuple

Return the parameters of the power model `m`, by name, as a *Power model document* writes
them: one entry for each of [`model_parameter_names`](@ref)`(typeof(m))`, in that order. See
[`model_parameter_names`](@ref) for the interface the two make.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, ExponentialStaticLaw, model_parameters

julia> model_parameters(CMOSDynamic())
NamedTuple()

julia> law = ExponentialStaticLaw(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                    tbase=2.0, tnom=318.0, tstep=20.0);

julia> model_parameters(law)
(icc = 20000.0, vexp = 1.0, vbase = 2.0, vnom = 0.8, vstep = 0.1, tbase = 2.0, tnom = 318.0, tstep = 20.0)
```
"""
function model_parameters end

"""
    PowerModel(dynamic, static)

A power model: a dynamic model and a static model, evaluated together for the *Tiles* a
*Node* naming the model covers. Read the two from the fields `dynamic` and `static`. In a
library, each half is a model or what [`instantiate`](@ref) builds one from, such as an
[`ExponentialStaticLaw`](@ref); [`build_power`](@ref) builds both for the chip.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, ExponentialStaticLaw, PowerModel

julia> law = ExponentialStaticLaw(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                    tbase=2.0, tnom=318.0, tstep=20.0);

julia> cmos = PowerModel(CMOSDynamic(), law);

julia> cmos isa PowerModel{CMOSDynamic,ExponentialStaticLaw}
true
```
"""
struct PowerModel{D,S}
    "The dynamic model, or what it is built from."
    dynamic::D
    "The static model, or what it is built from."
    static::S
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractActivity

The supertype of the values an *Activity* gives a dynamic model for one *Channel* at a time:
a struct of the fields the model reads, such as [`CMOSActivity`](@ref). Each dynamic model
names the one it reads with [`activity_type`](@ref), and is given values of that type only.

Give a subtype concretely typed fields, so that a vector of its values is stored inline and
reading one allocates nothing.
"""
abstract type AbstractActivity end

"""
    AbstractDynamicModel

The supertype of a dynamic power model, which turns each *Channel*'s voltage, frequency and
*Activity* values into its power. A model is a subtype with one method of
[`dynamic_power!`](@ref) and one of [`activity_type`](@ref), naming the
[`AbstractActivity`](@ref) it reads; an instance holds the model's constants, if it has any.
[`PowerModel`](@ref) pairs one with a static model.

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
as an [`ExponentialLeakageLaw`](@ref), which is not itself a model. [`PowerModel`](@ref) pairs
one, or the value it is built from, with a dynamic model.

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
    activity_type(model::AbstractDynamicModel) -> Type{<:AbstractActivity}

Return the type of the *Activity* values `model` reads for each *Channel*: what
[`dynamic_power!`](@ref) is given, and what a workload must write for the *Channels* of
`model`. A dynamic model adds a method.
"""
function activity_type end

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
[`ExponentialLeakageLaw`](@ref). Called once for each, when the *Channels* are numbered; `x` is
not changed, and may be instantiated again for another chip.

`channels` holds one entry per *Channel*, in the order of the *Channels*:

- **`area`**, for a static model, the *Area* of each *Channel*'s *Leaf*, in m².

A model that needs nothing of the chip adds no method: it is returned as it is.
"""
function instantiate end

instantiate(model::AbstractDynamicModel, channels) = model
instantiate(model::AbstractStaticModel, channels) = model

"""
    PowerModel(dynamic, static)

A power model: a dynamic model and a static model, evaluated together for the *Tiles* a
*Node* naming the model covers. Read the two from the fields `dynamic` and `static`. In a
library, each half is a model or what [`instantiate`](@ref) builds one from, such as an
[`ExponentialLeakageLaw`](@ref); [`power`](@ref) builds both for the chip.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, ExponentialLeakageLaw, PowerModel

julia> law = ExponentialLeakageLaw(; icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1,
                                     tbase=2.0, tnom=318.0, tstep=20.0);

julia> cmos = PowerModel(CMOSDynamic(), law);

julia> cmos isa PowerModel{CMOSDynamic,ExponentialLeakageLaw}
true
```
"""
struct PowerModel{D,S}
    "The dynamic model, or what it is built from."
    dynamic::D
    "The static model, or what it is built from."
    static::S
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _Gather

Which *Channels* take a value from a vector indexed by code, and the code each takes: entry
`j` sends element `codes[j]` to *Channel* `channels[j]`. A *Channel* listed nowhere keeps the
`0` its buffer starts with.
"""
struct _Gather
    "The *Channels* that take a value."
    channels::Vector{Int}
    "The code, or index, each takes its value from."
    codes::Vector{Int}
end

"""
    _gather!(buffer::Vector{Float64}, gather::_Gather, values::AbstractVector) -> buffer

Write into `buffer` each listed *Channel*'s value from `values`, leaving the others as they
are.
"""
function _gather!(buffer::Vector{Float64}, gather::_Gather, values::AbstractVector)
    (; channels, codes) = gather
    for j in eachindex(channels, codes)
        buffer[channels[j]] = values[codes[j]]
    end
    return buffer
end

"""
    ChipPower

A chip's power, set up by [`power`](@ref) for one compiled chip: its dynamic and static
*Channels*, the maps from *Channels* to *Tiles*, its power models built for its *Channels*,
and every buffer the step functions write into. Evaluate it with
[`dynamic_power!`](@ref), [`static_voltage!`](@ref) and [`static_power!`](@ref), which allocate
nothing; read its maps with [`dynamic_map`](@ref) and [`static_map`](@ref), and what its
dynamic *Channels* are with [`dynamic_channels`](@ref) and [`activity_names`](@ref), and its
power models, built for its *Channels*, with [`models`](@ref).

Note that the step functions write into buffers it holds, and return them: a result is
overwritten by the next call, and one `ChipPower` is not used from two threads at once.
"""
struct ChipPower{M<:Tuple}
    "The power models, one per power-model code with *Channels*, built for their *Channels*."
    models::M
    "Each model's dynamic *Channels*, in the order of `models`."
    dynamic_ranges::Vector{UnitRange{Int}}
    "Each model's static *Channels*, in the order of `models`."
    static_ranges::Vector{UnitRange{Int}}
    "*Tiles* × dynamic *Channels*: each *Tile*'s power weight where its *Leaf* is the *Channel*'s."
    dynamic_map::SparseMatrixCSC{Float64,Int}
    "*Tiles* × static *Channels*: each *Tile*'s power weight, on the *Channel* of that *Tile*."
    static_map::SparseMatrixCSC{Float64,Int}
    "The *Activities*' names, in the order `power` was given them."
    activity_names::Vector{Symbol}
    "Each dynamic *Channel*'s *Activity*, voltage and clock codes, and position in `models`."
    dynamic_channels::@NamedTuple{
        activity::Vector{Int}, voltage::Vector{Int}, clock::Vector{Int}, model::Vector{Int}
    }
    "Where each dynamic *Channel* takes its voltage from."
    dynamic_voltage::_Gather
    "Where each dynamic *Channel* takes its frequency from."
    dynamic_clock::_Gather
    "Where each static *Channel* takes its voltage from."
    static_voltage::_Gather
    "Each static *Channel*'s *Tile*, the one whose temperature it reads."
    tile::Vector{Int}
    "Each dynamic *Channel*'s power, in W: what [`dynamic_power!`](@ref) returns."
    p::Vector{Float64}
    "Each dynamic *Channel*'s voltage."
    V_dynamic::Vector{Float64}
    "Each dynamic *Channel*'s frequency."
    F_dynamic::Vector{Float64}
    "Each static *Channel*'s power, in W: what [`static_power!`](@ref) returns."
    s::Vector{Float64}
    "Each static *Channel*'s voltage."
    V_static::Vector{Float64}
    "Each static *Channel*'s temperature."
    T_static::Vector{Float64}
end

function Base.show(io::IO, chip_power::ChipPower)
    print(
        io,
        "ChipPower: ",
        length(chip_power.p),
        " dynamic and ",
        length(chip_power.s),
        " static Channels, ",
        length(chip_power.models),
        " power model",
        length(chip_power.models) == 1 ? "" : "s",
    )
    return nothing
end

"""
    dynamic_map(chip_power::ChipPower) -> SparseMatrixCSC{Float64,Int}

Return the map from dynamic *Channels* to *Tiles*: entry `(t, k)` is the share of *Channel*
`k`'s power *Tile* `t` takes, its power weight where its *Leaf* is one the *Channel* covers,
so that `dynamic_map(chip_power) * p` is each *Tile*'s dynamic power. Read it; do not modify
it.
"""
dynamic_map(chip_power::ChipPower) = chip_power.dynamic_map

"""
    static_map(chip_power::ChipPower) -> SparseMatrixCSC{Float64,Int}

Return the map from static *Channels* to *Tiles*: entry `(t, k)` is *Tile* `t`'s power
weight where *Channel* `k` is that *Tile*'s, so that `static_map(chip_power) * s` is each
*Tile*'s static power. Read it; do not modify it.
"""
static_map(chip_power::ChipPower) = chip_power.static_map

"""
    activity_names(chip_power::ChipPower) -> Vector{Symbol}

Return the names of the *Activities* [`power`](@ref) was given, in the order it was given
them: the order of the *Activity* numbers [`dynamic_channels`](@ref) gives. Read it; do not
modify it.
"""
activity_names(chip_power::ChipPower) = chip_power.activity_names

"""
    models(chip_power::ChipPower) -> Tuple

Return `chip_power`'s power models, each a [`PowerModel`](@ref) built for its *Channels*: one
per power-model code with *Channels*, in code order, the order [`dynamic_power!`](@ref) takes
their *Activity* values in. Read them; do not modify them.
"""
models(chip_power::ChipPower) = chip_power.models

"""
    dynamic_channels(chip_power::ChipPower)
        -> @NamedTuple{activity::Vector{Int},voltage::Vector{Int},clock::Vector{Int},model::Vector{Int}}

Return what each dynamic *Channel* stands for, one entry per *Channel*, in their order:

- **`activity`**, the number of its *Activity*, in the order of [`activity_names`](@ref);
- **`voltage`** and **`clock`**, its voltage and clock domain codes, `0` for none;
- **`model`**, the position of its power model in [`models`](@ref)`(chip_power)`, which is the position
  of its values in what [`dynamic_power!`](@ref) is given.

Each model's *Channels* are consecutive. Read the vectors; do not modify them.
"""
dynamic_channels(chip_power::ChipPower) = chip_power.dynamic_channels

"""
    _each_model(f, models::Tuple) -> Nothing

Call `f(model, j)` for each of `models`, `j` its position, unrolled so that each call is to a
model of a known type.
"""
_each_model(f, models::Tuple) = _each_model(f, models, 1)
_each_model(f, ::Tuple{}, ::Int) = nothing
function _each_model(f, models::Tuple, j::Int)
    f(first(models), j)
    return _each_model(f, Base.tail(models), j + 1)
end

"""
    _each_model(f, models::Tuple, values::Tuple) -> Nothing

Call `f(model, value, j)` for each of `models` and the element of `values` at the same
position `j`, unrolled so that each call is to a model and a value of known types.
"""
_each_model(f, models::Tuple, values::Tuple) = _each_model(f, models, values, 1)
_each_model(f, ::Tuple{}, ::Tuple{}, ::Int) = nothing
function _each_model(f, models::Tuple, values::Tuple, j::Int)
    f(first(models), first(values), j)
    return _each_model(f, Base.tail(models), Base.tail(values), j + 1)
end

"""
    dynamic_power!(chip_power::ChipPower, V, F, values::Tuple) -> Vector{Float64}

Compute every dynamic *Channel*'s power, in W, and return it, in a buffer of `chip_power`
that the next call overwrites. Allocates nothing.

- **`V`** holds each voltage domain's voltage, in V, by code, as
  [`align`](@ref CalvanaEngine.Compile.Catalog.align)`(catalog, VoltageDomain, …)` orders
  them, and **`F`** each clock domain's frequency, in Hz, likewise.
- **`values`** holds the *Activity* values of each model's dynamic *Channels*: one vector per
  model, in the order of [`models`](@ref)`(chip_power)`, each of the type
  [`activity_type`](@ref)`(model.dynamic)` returns and as long as the model's dynamic
  *Channels*, in their order (see [`dynamic_channels`](@ref)).

A *Channel* whose *Tiles* have no voltage domain reads `0` V, and one with no clock domain
`0` Hz.

# Errors

Throws `DimensionMismatch` where `values` holds a number of vectors other than the number of
models, and `MethodError` where a model is given values of a type it does not read.
"""
function dynamic_power!(chip_power::ChipPower, V, F, values::Tuple)
    (; models, p, V_dynamic, F_dynamic, dynamic_ranges) = chip_power
    # Both lengths are known from the types, so the check is decided when compiling.
    length(values) == length(models) || throw(
        DimensionMismatch(
            "`values` holds $(length(values)) vectors of Activity values; the chip's power " *
            "has $(length(models)) models, and takes one vector for each",
        ),
    )
    _gather!(V_dynamic, chip_power.dynamic_voltage, V)
    _gather!(F_dynamic, chip_power.dynamic_clock, F)
    _each_model(models, values) do model, a, j
        range = dynamic_ranges[j]
        dynamic_power!(
            view(p, range), model.dynamic, view(V_dynamic, range), view(F_dynamic, range), a
        )
        return nothing
    end
    return p
end

"""
    static_voltage!(chip_power::ChipPower, V) -> chip_power

Give every static *Channel* its voltage, in V, from `V`, each voltage domain's by code, as
for [`dynamic_power!`](@ref), and let each static model compute once what depends on it.
Call it before the first [`static_power!`](@ref), and again whenever a voltage changes; until
it is first called, `static_power!` returns `NaN`. Allocates nothing.

A *Channel* whose *Tile* has no voltage domain reads `0` V.
"""
function static_voltage!(chip_power::ChipPower, V)
    (; V_static, static_ranges) = chip_power
    _gather!(V_static, chip_power.static_voltage, V)
    _each_model(chip_power.models) do model, j
        static_voltage!(model.static, view(V_static, static_ranges[j]))
        return nothing
    end
    return chip_power
end

"""
    static_power!(chip_power::ChipPower, T) -> Vector{Float64}

Compute every static *Channel*'s power, in W, at the voltages [`static_voltage!`](@ref) last
gave, and return it, in a buffer of `chip_power` that the next call overwrites. Allocates
nothing.

`T` holds every *Tile*'s temperature, by *Tile* number, those held at a fixed temperature
included: each static *Channel* reads its *Tile*'s.
"""
function static_power!(chip_power::ChipPower, T)
    (; s, T_static, tile, static_ranges) = chip_power
    for k in eachindex(tile)
        T_static[k] = T[tile[k]]
    end
    _each_model(chip_power.models) do model, j
        range = static_ranges[j]
        static_power!(view(s, range), model.static, view(T_static, range))
        return nothing
    end
    return s
end

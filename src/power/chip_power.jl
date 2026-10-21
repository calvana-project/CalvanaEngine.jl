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
nothing, and read its
maps with [`dynamic_map`](@ref) and [`static_map`](@ref), and the trace it reads with
[`trace_fields`](@ref).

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
    "The trace's columns, by name: every field the dynamic models read, each once."
    trace_fields::Vector{Symbol}
    "Each dynamic *Channel*'s *Activity*, as its row of the trace."
    activity::Vector{Int}
    "For each model, the trace's column of each field it reads, in its own order."
    columns::Vector{Vector{Int}}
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
    "Each dynamic *Channel*'s trace values, one row per *Channel*."
    X_dynamic::Matrix{Float64}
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
    trace_fields(chip_power::ChipPower) -> Vector{Symbol}

Return the names of the columns of the trace [`dynamic_power!`](@ref) is passed: every field
the chip's dynamic models read, each once, in the order of the models' codes and then of
each model's own fields.
"""
trace_fields(chip_power::ChipPower) = chip_power.trace_fields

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
    dynamic_power!(chip_power::ChipPower, V, F, X) -> Vector{Float64}

Compute every dynamic *Channel*'s power, in W, and return it, in a buffer of `chip_power`
that the next call overwrites. Allocates nothing.

- **`V`** holds each voltage domain's voltage, in V, by code, as
  [`align`](@ref CalvanaEngine.Compile.Catalog.align)`(catalog, VoltageDomain, …)` orders
  them, and **`F`** each clock domain's frequency, in Hz, likewise.
- **`X`** holds the trace: one row per *Activity*, in the order [`power`](@ref) was given
  them, and one column per field, in the order [`trace_fields`](@ref)`(chip_power)` names
  them.

A *Channel* whose *Tiles* have no voltage domain reads `0` V, and one with no clock domain
`0` Hz.
"""
function dynamic_power!(chip_power::ChipPower, V, F, X)
    (; p, V_dynamic, F_dynamic, X_dynamic, activity, columns, dynamic_ranges) = chip_power
    _gather!(V_dynamic, chip_power.dynamic_voltage, V)
    _gather!(F_dynamic, chip_power.dynamic_clock, F)
    _each_model(chip_power.models) do model, j
        range = dynamic_ranges[j]
        fields = columns[j]
        for c in eachindex(fields), k in range
            X_dynamic[k, c] = X[activity[k], fields[c]]
        end
        dynamic_power!(
            view(p, range),
            model.dynamic,
            view(V_dynamic, range),
            view(F_dynamic, range),
            view(X_dynamic, range, 1:length(fields)),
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

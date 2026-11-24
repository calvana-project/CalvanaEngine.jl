# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    temperature_rows(record::SimulationRecord)

Return the states' temperatures as rows, one a state a *Step*, read as they are iterated and
never copied: `(; step, time, tile, temperature)`, the workload's *Step* the row ends, its
instant in s (see [`times`](@ref)), the *Tile*'s number and its temperature in K; a *Step*'s
states in order, then the next *Step*'s. A table, with Tables.jl loaded (CSV.jl and
DataFrames.jl load it): `CSV.write(file, temperature_rows(record))` writes one row a line.
Note that a row repeats its keys: as rows the temperatures take three times their room in
the record.
"""
function temperature_rows(record::SimulationRecord)
    return _Rows{:temperature}(record, size(record.temperatures, 1))
end

"""
    static_power_rows(record::SimulationRecord)

Return the static *Channels*' power as rows, as [`temperature_rows`](@ref) gives the
temperatures: `(; step, time, channel, power)`, the *Channel*'s number among the static
*Channels* and its power in W during the *Step*.
"""
function static_power_rows(record::SimulationRecord)
    return _Rows{:static}(record, size(record.static_power, 1))
end

"""
    dynamic_power_rows(record::SimulationRecord)

Return the dynamic *Channels*' power as rows, one a *Channel* an *Event*, as
[`temperature_rows`](@ref) gives the temperatures: `(; event, start, steps_held, channel,
power)`, the *Event*'s number in the workload's history, the workload's *Step* it starts at
and the *Steps* it holds (the history's own columns, to join on), the *Channel*'s number
among the dynamic *Channels* and its power in W.
"""
function dynamic_power_rows(record::SimulationRecord)
    return _Rows{:dynamic}(record, size(record.dynamic_power, 1))
end

"""
    _Rows{K}

A record's matrix of kind `K` (`:temperature`, `:static` or `:dynamic`) read as rows, a
column's `height` entries in turn; iterated, and a table where Tables.jl is loaded.
"""
struct _Rows{K,R<:SimulationRecord}
    "The record read."
    record::R
    "The entries of a column: the states, or the *Channels*."
    height::Int
    "The workload's *Step* each *Event* starts at, for `:dynamic`; empty otherwise."
    start::Vector{Int}
end

function _Rows{K}(record::SimulationRecord, height::Int) where {K}
    return _Rows{K,typeof(record)}(
        record, height, K === :dynamic ? _event_starts(record) : Int[]
    )
end

"""
    _event_starts(record::SimulationRecord) -> Vector{Int}

Return the workload's *Step* each of `record`'s *Events* starts at.
"""
function _event_starts(record::SimulationRecord)
    return record.first_step .+ cumsum([0; event_steps(record)])[1:(record.events)]
end

Base.length(rows::_Rows{:dynamic}) = rows.height * rows.record.events
Base.length(rows::_Rows) = rows.height * rows.record.steps

function Base.eltype(::Type{<:_Rows{:temperature}})
    @NamedTuple{step::Int, time::Float64, tile::Int, temperature::Float64}
end
function Base.eltype(::Type{<:_Rows{:static}})
    @NamedTuple{step::Int, time::Float64, channel::Int, power::Float64}
end
function Base.eltype(::Type{<:_Rows{:dynamic}})
    @NamedTuple{event::Int, start::Int, steps_held::Int, channel::Int, power::Float64}
end

function Base.iterate(rows::_Rows, k::Int=1)
    k > length(rows) && return nothing
    i, j = mod1(k, rows.height), cld(k, rows.height)
    return _row(rows, i, j), k + 1
end

"""
    _row(rows::_Rows, i::Int, j::Int) -> NamedTuple

Return the row of entry `i` of column `j`.
"""
function _row(rows::_Rows{:temperature}, i::Int, j::Int)
    (; record) = rows
    step = record.first_step + j
    return (; step, time=step * record.dt, tile=i, temperature=record.temperatures[i, j])
end

function _row(rows::_Rows{:static}, i::Int, j::Int)
    (; record) = rows
    step = record.first_step + j
    return (; step, time=step * record.dt, channel=i, power=record.static_power[i, j])
end

function _row(rows::_Rows{:dynamic}, i::Int, j::Int)
    (; record) = rows
    return (;
        event=record.first_event + j,
        start=rows.start[j],
        steps_held=record.event_steps[j],
        channel=i,
        power=record.dynamic_power[i, j],
    )
end

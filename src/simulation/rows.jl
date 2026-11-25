# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    temperature_rows(record::SimulationRecord)
    temperature_rows(run::ChipRun)

Return the states' temperatures as rows, one a state a *Step*, read as they are iterated and
never copied: `(; step, time, tile, temperature)`, the workload's *Step* the row ends, its
instant in s (see [`times`](@ref)), the *Tile*'s number and its temperature in K; a *Step*'s
states in order, then the next *Step*'s. A table, with Tables.jl loaded (CSV.jl and
DataFrames.jl load it): `CSV.write(file, temperature_rows(record))` writes one row a line.
Note that a row repeats its keys: as rows the temperatures take four times their room in the
record.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: temperature_rows

julia> length(temperature_rows(record))   # 4 states × 7 Steps
28

julia> [(row.step, row.tile) for row in Iterators.take(temperature_rows(record), 5)]
5-element Vector{Tuple{Int64, Int64}}:
 (1, 1)
 (1, 2)
 (1, 3)
 (1, 4)
 (2, 1)
```
"""
function temperature_rows(record::SimulationRecord)
    return _Rows{:temperature}(record, size(record.temperatures, 1))
end

"""
    static_power_rows(record::SimulationRecord)
    static_power_rows(run::ChipRun)

Return the static *Channels*' power as rows, as [`temperature_rows`](@ref) gives the
temperatures: `(; step, time, channel, power)`, the *Channel*'s number among the static
*Channels* and its power in W during the *Step*.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: static_power_rows

julia> row = first(static_power_rows(record));

julia> (row.step, row.time, row.channel, round(row.power; digits=4))
(1, 0.0005, 1, 0.8033)
```
"""
function static_power_rows(record::SimulationRecord)
    return _Rows{:static}(record, size(record.static_power, 1))
end

"""
    dynamic_power_rows(record::SimulationRecord)
    dynamic_power_rows(run::ChipRun)

Return the dynamic *Channels*' power as rows, one a *Channel* an *Event*, as
[`temperature_rows`](@ref) gives the temperatures: `(; event, start, steps, channel,
power)`, the *Event*'s number, the workload's *Step* it starts at and the *Steps* it holds,
the *Channel*'s number among the dynamic *Channels* and its power in W. An *Event*'s number
and its start are the workload's history's `event` and `start` for the rows that *Event*
wrote; a history row may hold for more *Steps* than one *Event*.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: dynamic_power_rows

julia> [(row.event, row.start, row.steps) for row in dynamic_power_rows(record)]
2-element Vector{Tuple{Int64, Int64, Int64}}:
 (1, 0, 4)
 (2, 4, 3)
```
"""
function dynamic_power_rows(record::SimulationRecord)
    return _Rows{:dynamic}(record, size(record.dynamic_power, 1))
end

"""
    _Rows{K}

A record's matrix of kind `K` (`:temperature`, `:static` or `:dynamic`) read as rows, a
column's `height` entries in turn, then the next column's; iterated, and a table where
Tables.jl is loaded. Nothing is copied: the rows read the record as it is when they are
iterated.
"""
struct _Rows{K,R<:SimulationRecord}
    "The record read."
    record::R
    "The entries of a column: the states, or the *Channels*."
    height::Int
end

function _Rows{K}(record::SimulationRecord, height::Int) where {K}
    return _Rows{K,typeof(record)}(record, height)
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
    @NamedTuple{event::Int, start::Int, steps::Int, channel::Int, power::Float64}
end

function Base.iterate(rows::_Rows, k::Int=1)
    k > length(rows) && return nothing
    i, j = mod1(k, rows.height), cld(k, rows.height)
    return _row(rows, i, j), k + 1
end

# The dynamic rows carry each Event's start, the sum of the Steps before it, as they go, so
# that nothing of the record is copied when the rows are made.
function Base.iterate(
    rows::_Rows{:dynamic}, (k, start)::Tuple{Int,Int}=(1, rows.record.first_step)
)
    k > length(rows) && return nothing
    (; record, height) = rows
    i, j = mod1(k, height), cld(k, height)
    row = (;
        event=record.first_event + j,
        start,
        steps=record.event_steps[j],
        channel=i,
        power=record.dynamic_power[i, j],
    )
    return row, (k + 1, i == height ? start + record.event_steps[j] : start)
end

"""
    _row(rows::_Rows, i::Int, j::Int) -> NamedTuple

Return the row of entry `i` of column `j`.
"""
function _row(rows::_Rows{:temperature}, i::Int, j::Int)
    (; record) = rows
    return (;
        step=record.first_step + j,
        time=times(record)[j],
        tile=i,
        temperature=record.temperatures[i, j],
    )
end

function _row(rows::_Rows{:static}, i::Int, j::Int)
    (; record) = rows
    return (;
        step=record.first_step + j,
        time=times(record)[j],
        channel=i,
        power=record.static_power[i, j],
    )
end

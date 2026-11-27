# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    tile_power(record::SimulationRecord, sim::ChipSimulator) -> TilePower

Return the power on every *Tile* at every *Step* `record` holds, in W, *Tiles* × *Steps*,
from the power its *Channels* were simulated at, carried to the *Tiles* through `sim`'s
maps. `record` must be one of `sim`'s calls, or of a simulator built on the same discretized
model.

The dynamic part is read per *Step* through each *Event*'s column, not copied, as
[`dynamic_power_per_step`](@ref) reads the *Channels*'; the static part and the total are
matrices, of 8 bytes a *Tile* a *Step* each: 512 MB each at 64 *Tiles* and 10⁶ *Steps*.

# Errors

Throws `ArgumentError` where `record` was not filled by a simulator of the same discretized
model as `sim`, which their fingerprints tell.

# Examples

With the `sim` and `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Power: tile_power

julia> tp = tile_power(record, sim)
TilePower: 5 Tiles, 7 Steps

julia> tp.total[:, 1] ≈ tp.dynamic[:, 1] + tp.static[:, 1]
true
```
"""
function tile_power(record::SimulationRecord, sim::ChipSimulator)
    _check_record(record, sim)
    D, S = dynamic_map(sim.chip_power), static_map(sim.chip_power)
    per_event = D * dynamic_power_per_event(record)
    event = event_per_step(record)
    static = S * static_power_per_step(record)
    total = _add_per_event(static, per_event, event)
    return TilePower(_PerStep(per_event, event), static, total, sim.chip_power.chip)
end

"""
    _add_per_event(per_step::Matrix, per_event::AbstractMatrix,
                   event::Vector{Int}) -> Matrix

Return `per_step` with each column `j` added the column of `per_event` of *Event*
`event[j]`, in a new matrix.
"""
function _add_per_event(per_step::Matrix, per_event::AbstractMatrix, event::Vector{Int})
    sum = copy(per_step)
    for j in axes(sum, 2), i in axes(sum, 1)
        sum[i, j] += per_event[i, event[j]]
    end
    return sum
end

"""
    _check_record(record::SimulationRecord, sim::ChipSimulator) -> Nothing

Throw `ArgumentError` unless `record` was filled by a simulator of the discretized model
`sim` steps, which their fingerprints tell.
"""
function _check_record(record::SimulationRecord, sim::ChipSimulator)
    record.fingerprint == sim.discrete.fingerprint || throw(
        ArgumentError(
            "the record was filled by a simulator of another model; read it with the " *
            "simulator that filled it",
        ),
    )
    return nothing
end

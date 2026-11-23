# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _drives(indices::TileIndices) -> _ChipDrives

Group the *Tiles* of `indices` into *Drives*: for each *Activity* a *Tile* runs, the *Drive*
of that *Activity* with the *Tile*'s voltage domain, clock domain and power model. The
*Drives* are sorted by power model, then by *Activity*, voltage domain and clock domain.
"""
function _drives(indices::TileIndices)
    incidence = indices.activities.map
    voltage = indices.voltage_domains.codes
    clock = indices.clock_domains.codes
    model = indices.power_models.codes
    tiles, runs, _ = findnz(incidence)
    # Each Tile running an Activity, keyed as the Drives sort: power model first.
    keys = [(model[t], Int32(a), voltage[t], clock[t]) for (t, a) in zip(tiles, runs)]
    found = sort!(unique(keys))
    code = Dict(k => d for (d, k) in enumerate(found))
    return _ChipDrives(
        getindex.(found, 2),
        getindex.(found, 3),
        getindex.(found, 4),
        getindex.(found, 1),
        sparse(
            tiles,
            [code[k] for k in keys],
            trues(length(tiles)),
            size(incidence, 1),
            length(found),
        ),
    )
end

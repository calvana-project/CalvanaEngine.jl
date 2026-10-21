# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _METRES_PER_UNIT

Metres in one unit of the documents' lengths, which are millimetres.
"""
const _METRES_PER_UNIT = 1e-3

"""
    _centroid(region::AARegion) -> NTuple{2,Float64}

Return the centre of mass of `region`, a *Region* with area: its rectangles' centres, each
weighted by its *Area*.
"""
function _centroid(region::AARegion)
    total = area(region)
    x = sum(rect -> area(rect) * (rect.west + rect.east) / 2, shapes(region)) / total
    y = sum(rect -> area(rect) * (rect.south + rect.north) / 2, shapes(region)) / total
    return (x, y)
end

"""
    _tiles(chip::CompiledChip) -> Vector{<:NamedTuple}

Return what a conductance model is passed for each *Tile* of `chip`, by *Tile* number, in
SI, as [`lateral_conductance`](@ref CalvanaEngine.Thermal.Conductance.lateral_conductance) lists it.
"""
function _tiles(chip::CompiledChip)
    # Reads `CompiledChip`'s fields, which it documents as readable. `Thermal` ships with
    # `Compile`, so a change to those fields reaches both in one release; this function is
    # the one place here that reads them, beside `_interface`.
    (; tiles, layers) = chip
    m = _METRES_PER_UNIT
    return map(1:ntiles(chip)) do tile
        shape = region(chip, tile)
        layer = tiles.layers[tile]
        return (;
            centroid=_centroid(shape) .* m,
            area=area(shape) * m^2,
            thickness=layers.thickness[layer] * m,
            conductivity=layers.conductivity[layer],
            density=layers.density[layer],
            specific_heat=layers.specific_heat[layer],
            coupling=tiles.vertical_coupling[tile],
            boundary=tile > nstates(chip),
        )
    end
end

"""
    _interface(chip::CompiledChip, edge) -> Union{Nothing,NamedTuple}

Return the *Interface* on the *Contact* a vertical `edge` of `chip` crosses, as its
`thickness`, in metres, and its `conductivity`; `nothing` where the *Contact* has none.
"""
function _interface(chip::CompiledChip, edge)
    (; tiles, interfaces) = chip
    code = interfaces.between[tiles.layers[edge.a], tiles.layers[edge.b]]
    iszero(code) && return nothing
    return (;
        thickness=interfaces.thickness[code] * _METRES_PER_UNIT,
        conductivity=interfaces.conductivity[code],
    )
end

"""
    _lateral_edge(edge) -> NamedTuple

Return an edge of `lateral(chip)` with its lengths in metres.
"""
function _lateral_edge(edge)
    m = _METRES_PER_UNIT
    return (;
        edge.a,
        edge.b,
        edge.axis,
        at=edge.at * m,
        span=edge.span * m,
        gap=edge.gap * m,
        edge.label,
    )
end

"""
    _vertical_edge(edge) -> NamedTuple

Return an edge of `vertical(chip)` with its *Area* in square metres.
"""
_vertical_edge(edge) = (; edge.a, edge.b, shared=edge.shared * _METRES_PER_UNIT^2)

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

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
    m = metres_per_unit(chip)
    return map(1:ntiles(chip)) do tile
        shape = region(chip, tile)
        properties = layer_properties(chip, layer(chip, tile))
        return (;
            centroid=_centroid(shape) .* m,
            area=area(shape) * m^2,
            thickness=properties.thickness * m,
            properties.conductivity,
            properties.density,
            properties.specific_heat,
            coupling=vertical_coupling(chip, tile),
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
    film = interface(chip, layer(chip, edge.a), layer(chip, edge.b))
    film === nothing && return nothing
    return (; thickness=film.thickness * metres_per_unit(chip), film.conductivity)
end

"""
    _lateral_edge(edge, m::Float64) -> NamedTuple

Return an edge of `lateral(chip)` with its lengths in metres, `m` the metres in one unit of
the chip's lengths.
"""
function _lateral_edge(edge, m::Float64)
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
    _vertical_edge(edge, m::Float64) -> NamedTuple

Return an edge of `vertical(chip)` with its *Area* in square metres, `m` the metres in one
unit of the chip's lengths.
"""
_vertical_edge(edge, m::Float64) = (; edge.a, edge.b, shared=edge.shared * m^2)

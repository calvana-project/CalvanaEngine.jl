# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _ChipTiles

Each *Tile*'s numbers, by *Tile* number: its *Region*, the code of its *Layer*, and the
codes of its voltage domain, clock domain and power model, `0` where it has none. The first
`nstates` *Tiles* have a temperature that evolves.
"""
struct _ChipTiles
    "The number of *Tiles* whose temperature evolves, numbered first."
    nstates::Int
    "Each *Tile*'s *Region*, in the global *Frame*."
    regions::Vector{AARegion}
    "Each *Tile*'s *Layer*, as its position in the chip's *Layers*."
    layers::Vector{Int32}
    "Each *Tile*'s voltage domain, as a code."
    voltage_domains::Vector{Int32}
    "Each *Tile*'s clock domain, as a code."
    clock_domains::Vector{Int32}
    "Each *Tile*'s power model, as a code."
    power_models::Vector{Int32}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function _ChipTiles(
        nstates::Int,
        regions::Vector{AARegion},
        layers::Vector{Int32},
        voltage_domains::Vector{Int32},
        clock_domains::Vector{Int32},
        power_models::Vector{Int32},
    )
        return new(nstates, regions, layers, voltage_domains, clock_domains, power_models)
    end
end

"""
    _ChipLayers

Each *Layer*'s thickness and its *Material*'s conductivity, density and specific heat, in
the order of the *Layers*' codes: lowest *Elevation* first, two at one *Elevation* by name.
"""
struct _ChipLayers
    "Each *Layer*'s thickness."
    thickness::Vector{Float64}
    "Each *Layer*'s *Material*'s conductivity."
    conductivity::Vector{Float64}
    "Each *Layer*'s *Material*'s density."
    density::Vector{Float64}
    "Each *Layer*'s *Material*'s specific heat."
    specific_heat::Vector{Float64}

    # Narrows the arguments to the field types, as `_ChipTiles` does.
    function _ChipLayers(
        thickness::Vector{Float64},
        conductivity::Vector{Float64},
        density::Vector{Float64},
        specific_heat::Vector{Float64},
    )
        return new(thickness, conductivity, density, specific_heat)
    end
end

"""
    CompiledChip

A compiled chip, in numbers only: what the stages after [`compile`](@ref) are built from.
Its names, and the *Tile* numbers each has, are in the
[`CompiledCatalog`](@ref CalvanaEngine.Catalog.CompiledCatalog) `compile` returns beside it.

Read it through [`ntiles`](@ref), [`nstates`](@ref), [`region`](@ref) and
[`regions`](@ref). Its fields can be read too, but may change between releases where those
functions do not.

*Tiles* `1:nstates(chip)` have a temperature that evolves; the rest, up to
`ntiles(chip)`, are held at a fixed temperature, since their *Material*'s capacity is
infinite.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip) = compile(description, floorplan);

julia> chip
CompiledChip: 5 Tiles (4 states), 2 Layers

julia> region(chip, 2)
AARegion(AARect(5.0, 0.0, 10.0, 5.0))
```
"""
struct CompiledChip
    "Each *Tile*'s numbers, by *Tile* number."
    tiles::_ChipTiles
    "Each *Layer*'s numbers, by the code its *Tiles* carry."
    layers::_ChipLayers

    # Narrows the arguments to the field types, as `_ChipTiles` does.
    CompiledChip(tiles::_ChipTiles, layers::_ChipLayers) = new(tiles, layers)
end

function Base.show(io::IO, chip::CompiledChip)
    print(
        io,
        "CompiledChip: ",
        ntiles(chip),
        " Tiles (",
        nstates(chip),
        " states), ",
        length(chip.layers.thickness),
        " Layers",
    )
    return nothing
end

"""
    ntiles(chip::CompiledChip) -> Int

Return the number of *Tiles* in `chip`, those held at a fixed temperature included.
"""
ntiles(chip::CompiledChip) = length(chip.tiles.regions)

"""
    nstates(chip::CompiledChip) -> Int

Return the number of *Tiles* in `chip` whose temperature evolves: *Tiles* `1:nstates(chip)`.
The *Tiles* after them are held at a fixed temperature.
"""
nstates(chip::CompiledChip) = chip.tiles.nstates

"""
    region(chip::CompiledChip, tile::Integer) -> AARegion

Return the *Region* `tile` covers, in the global *Frame*. Throws `BoundsError` for a number
that is no *Tile*. See [`CompiledChip`](@ref) for an example.
"""
region(chip::CompiledChip, tile::Integer) = chip.tiles.regions[tile]

"""
    regions(chip::CompiledChip) -> AbstractVector{AARegion}

Return the *Region* of every *Tile*, by *Tile* number. Read the result; do not modify it.
"""
regions(chip::CompiledChip) = chip.tiles.regions

"""
    _compiled_chip(indices::TileIndices, stack::ChipStack) -> CompiledChip

Return the numbers of `indices`, with each *Layer*'s from `stack`, as a
[`CompiledChip`](@ref): every name dropped, a *Layer* replaced by its code.
"""
function _compiled_chip(indices::TileIndices, stack::ChipStack)
    order = _elevation_order(stack, keys(stack.layers))
    code = Dict(layer => Int32(i) for (i, layer) in enumerate(order))
    material(layer) = stack.materials[stack.layers[layer].material]
    tiles = _ChipTiles(
        indices.nstates,
        indices.regions,
        [code[layer] for layer in indices.layers],
        indices.voltage_domains.codes,
        indices.clock_domains.codes,
        indices.power_models.codes,
    )
    layers = _ChipLayers(
        [stack.layers[layer].thickness for layer in order],
        [material(layer).conductivity for layer in order],
        [material(layer).density for layer in order],
        [material(layer).specific_heat for layer in order],
    )
    return CompiledChip(tiles, layers)
end

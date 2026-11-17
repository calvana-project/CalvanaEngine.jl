# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _ChipTiles

Each *Tile*'s numbers, by *Tile* number: its *Region*, the code of its *Layer*, the codes
of its voltage domain, clock domain and power model, `0` where it has none, its share of its
*Leaf*'s power, and its multiplier on vertical conduction. The first `nstates` *Tiles* have a temperature that
evolves.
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
    "Each *Tile*'s share of its *Leaf*'s power, `0` for a *Tile* with no *Leaf*."
    power_weights::Vector{Float64}
    "Each *Tile*'s multiplier on vertical conduction: the area-weighted mean over the *Tile*."
    vertical_coupling::Vector{Float64}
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
end

"""
    _ChipInterfaces

Each *Interface*'s thickness and its *Material*'s conductivity, density and specific heat, by
the *Interface*'s code, and which *Interface* covers each *Contact*: `between[lower, upper]`
is the code of the one between the *Layers* coded `lower` and `upper`, `0` where none does
or the two are not in *Contact*.
"""
struct _ChipInterfaces
    "Each *Interface*'s thickness."
    thickness::Vector{Float64}
    "Each *Interface*'s *Material*'s conductivity."
    conductivity::Vector{Float64}
    "Each *Interface*'s *Material*'s density."
    density::Vector{Float64}
    "Each *Interface*'s *Material*'s specific heat."
    specific_heat::Vector{Float64}
    "The code of the *Interface* covering each *Contact*, by the lower and upper *Layer*'s codes."
    between::Matrix{Int32}
end

"""
    CompiledChip

A compiled chip, in numbers only: each *Tile*'s *Region*, the codes of its *Layer* and
names, its share of its *Leaf*'s power, and its multiplier on vertical conduction; each *Layer*'s thickness and *Material*;
each *Interface*'s, and the *Contact* it covers; and where the *Tiles* meet, as two graphs.
[`compile`](@ref) returns one.

Read it through [`ntiles`](@ref), [`nstates`](@ref), [`region`](@ref), [`regions`](@ref),
[`power_weight`](@ref), [`power_weights`](@ref), [`codes`](@ref), [`layer`](@ref),
[`layer_properties`](@ref), [`vertical_coupling`](@ref), [`interface`](@ref),
[`metres_per_unit`](@ref), [`lateral`](@ref) and [`vertical`](@ref). Its fields can be read too, but may change between
releases where those functions do not.

*Tiles* `1:nstates(chip)` have a temperature that evolves; the rest, up to
`ntiles(chip)`, are held at a fixed temperature, since their *Material*'s capacity is
infinite.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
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
    "Each *Interface*'s numbers, and the *Contact* each covers."
    interfaces::_ChipInterfaces
    "Every two *Tiles* of one *Layer* that face each other."
    lateral::TileGraph{_Lateral}
    "Every two *Tiles* of *Layers* in *Contact* that share area."
    vertical::TileGraph{_Vertical}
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
    power_weight(chip::CompiledChip, tile::Integer) -> Float64

Return the share of its *Leaf*'s power `tile` takes: its *Area* over the *Area* of all its
*Leaf*'s *Tiles*, on every *Layer*, so that the weights of each *Leaf*'s *Tiles* sum to `1`;
`0.0` for a *Tile* with no *Leaf*, which draws no power. Throws `BoundsError` for a number
that is no *Tile*.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE_0}, {block: CORE_1}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /CORE_0, footprint: [0, 0, 10, 10], subdivision: grid_2x2}
             - {path: /CORE_1, footprint: [10, 0, 20, 10]}
       \"\"\");

julia> (; chip) = compile(description, floorplan);

julia> power_weights(chip)    # CORE_0 cut in four, CORE_1 whole, the ambient no Leaf's
6-element Vector{Float64}:
 0.25
 0.25
 0.25
 0.25
 1.0
 0.0
```
"""
power_weight(chip::CompiledChip, tile::Integer) = chip.tiles.power_weights[tile]

"""
    power_weights(chip::CompiledChip) -> AbstractVector{Float64}

Return every *Tile*'s [`power_weight`](@ref), by *Tile* number. Read the result; do not
modify it.
"""
power_weights(chip::CompiledChip) = chip.tiles.power_weights

"""
    codes(chip::CompiledChip, T) -> AbstractVector{Int32}

Return each *Tile*'s code for its name of kind `T`, `VoltageDomain`, `ClockDomain` or
`PowerModelType`, by *Tile* number; `0` for a *Tile* that has none. Code `k` is the `k`th
name of kind `T` the *Vocabulary* declares, the order
[`align`](@ref CalvanaEngine.Compile.Catalog.align) puts values in. Read the result; do not
modify it.
"""
codes(chip::CompiledChip, ::Type{VoltageDomain}) = chip.tiles.voltage_domains
codes(chip::CompiledChip, ::Type{ClockDomain}) = chip.tiles.clock_domains
codes(chip::CompiledChip, ::Type{PowerModelType}) = chip.tiles.power_models

"""
    layer(chip::CompiledChip, tile::Integer) -> Int32

Return the code of the *Layer* `tile` is on, which [`layer_properties`](@ref) and
[`interface`](@ref) take: *Layers* are coded lowest *Elevation* first, two at one *Elevation*
by name.
"""
layer(chip::CompiledChip, tile::Integer) = chip.tiles.layers[tile]

"""
    layer_properties(chip::CompiledChip, code::Integer)
        -> @NamedTuple{thickness::Float64, conductivity::Float64, density::Float64,
                       specific_heat::Float64}

Return the thickness of the *Layer* coded `code`, in the documents' unit of length, and its
*Material*'s conductivity, density and specific heat, in SI. A density or specific heat of
`Inf` marks a *Layer* held at a fixed temperature.
"""
function layer_properties(chip::CompiledChip, code::Integer)
    (; thickness, conductivity, density, specific_heat) = chip.layers
    return (;
        thickness=thickness[code],
        conductivity=conductivity[code],
        density=density[code],
        specific_heat=specific_heat[code],
    )
end

"""
    vertical_coupling(chip::CompiledChip, tile::Integer) -> Float64

Return `tile`'s multiplier on vertical conduction: the mean of its *Layer*'s vertical coupling
over the *Tile*, weighted by *Area*, `1` where nothing covers it.
"""
vertical_coupling(chip::CompiledChip, tile::Integer) = chip.tiles.vertical_coupling[tile]

"""
    interface(chip::CompiledChip, lower::Integer, upper::Integer)
        -> Union{Nothing,@NamedTuple{thickness::Float64, conductivity::Float64}}

Return the *Interface* on the *Contact* between the *Layers* coded `lower` and `upper`, the
lower first, as its thickness, in the documents' unit of length, and its *Material*'s
conductivity; `nothing` where the *Contact* has none, or the two *Layers* are not in
*Contact*.
"""
function interface(chip::CompiledChip, lower::Integer, upper::Integer)
    (; between, thickness, conductivity) = chip.interfaces
    code = between[lower, upper]
    iszero(code) && return nothing
    return (; thickness=thickness[code], conductivity=conductivity[code])
end

"""
    metres_per_unit(chip::CompiledChip) -> Float64

Return the metres in one unit of `chip`'s lengths, those its documents are written in:
`1e-3`, since they are written in millimetres. Multiply a length by it for metres, and an
*Area* by its square for square metres.
"""
function metres_per_unit(::CompiledChip)
    # Every document is in millimetres for now; once a document declares its unit, the chip
    # will hold it, and this reads it.
    return 1e-3
end

"""
    lateral(chip::CompiledChip) -> TileGraph

Return the graph of every two *Tiles* of one *Layer* that face each other in clear sight,
across a gap no wider than the *Floorplan*'s `adjacency_distance`: a
[`TileGraph`](@ref) with a row for each place they face, as
[`find_adjacency`](@ref CalvanaEngine.Geometry.find_adjacency) describes it, `a` the west
or south *Tile*. Rows come *Layer* by *Layer*, lowest *Elevation* first. Read the graph; do
not modify it.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         copper: {conductivity: 400, density: 8960, specific_heat: 385}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: SINK, material: copper, thickness: 5, on: DIE}
         - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE_0}, {block: CORE_1}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - {layer: SINK, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /CORE_0, footprint: [1, 1, 5, 7]}
             - {path: /CORE_1, footprint: [6, 1, 10, 7]}
       \"\"\");

julia> (; chip) = compile(description, floorplan);

julia> [(row.a, row.b, row.span, row.gap) for row in edges(lateral(chip))]
1-element Vector{Tuple{Int64, Int64, Float64, Float64}}:
 (1, 2, 6.0, 1.0)

julia> [(row.a, row.b, row.shared) for row in edges(vertical(chip))]
3-element Vector{Tuple{Int64, Int64, Float64}}:
 (1, 3, 24.0)
 (2, 3, 24.0)
 (3, 4, 200.0)
```
"""
lateral(chip::CompiledChip) = chip.lateral

"""
    vertical(chip::CompiledChip) -> TileGraph

Return the graph of every *Tile* that shares area with a *Tile* of a *Layer* in *Contact*
with its own: a [`TileGraph`](@ref) with a row for each such pair, `a` the *Tile* of the
lower *Layer*, `b` that of the upper, and `shared`, the *Area* they share. Rows come
*Contact* by *Contact*, lowest *Elevation* first. Read the graph; do not modify it. See
[`lateral`](@ref) for an example.
"""
vertical(chip::CompiledChip) = chip.vertical

"""
    _compiled_chip(indices::TileIndices, stack::ChipStack, flat::FlatFloorplan)
        -> CompiledChip

Return the numbers of `indices`, with each *Layer*'s and *Interface*'s from `stack` and each
*Tile*'s coupling from `flat`, and the two graphs of where the *Tiles* meet, as a
[`CompiledChip`](@ref): every name dropped, a *Layer* replaced by its code.
"""
function _compiled_chip(indices::TileIndices, stack::ChipStack, flat::FlatFloorplan)
    order = _elevation_order(stack, keys(stack.layers))
    code = Dict(layer => Int32(i) for (i, layer) in enumerate(order))
    material(name) = stack.materials[name]
    tiles_of = _tiles_by_layer(indices)
    tol = tolerance(flat)
    tiles = _ChipTiles(
        indices.nstates,
        indices.regions,
        [code[layer] for layer in indices.layers],
        indices.voltage_domains.codes,
        indices.clock_domains.codes,
        indices.power_models.codes,
        indices.power_weights,
        _couplings(indices.regions, tiles_of, flat.vertical_coupling, tol),
    )
    layers = _ChipLayers(
        [stack.layers[layer].thickness for layer in order],
        [material(stack.layers[layer].material).conductivity for layer in order],
        [material(stack.layers[layer].material).density for layer in order],
        [material(stack.layers[layer].material).specific_heat for layer in order],
    )
    found = sort!(contacts(stack); by=contact -> (code[contact.lower], code[contact.upper]))
    films = Interface[]
    between = zeros(Int32, length(order), length(order))
    for (; lower, upper, interface) in found
        interface === nothing && continue
        known = findfirst(==(interface), films)
        known === nothing && push!(films, interface)
        between[code[lower], code[upper]] = something(known, length(films))
    end
    interfaces = _ChipInterfaces(
        [film.thickness for film in films],
        [material(film.material).conductivity for film in films],
        [material(film.material).density for film in films],
        [material(film.material).specific_heat for film in films],
        between,
    )
    touching = [(contact.lower, contact.upper) for contact in found]
    return CompiledChip(
        tiles,
        layers,
        interfaces,
        _lateral_graph(indices.regions, tiles_of, order, tol, flat.adjacency_distance),
        _vertical_graph(indices.regions, tiles_of, touching, tol),
    )
end

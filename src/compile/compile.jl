# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    compile(description::ChipDescription, floorplan::ChipFloorplan)
        -> @NamedTuple{chip::CompiledChip, catalog::CompiledCatalog}

Compile a chip's two documents into its *Tiles*, and return them twice: as
[`CompiledChip`](@ref), numbers only, which the stages after compile take, and as
[`CompiledCatalog`](@ref CalvanaEngine.Catalog.CompiledCatalog), which answers by name.

- **Every *Leaf* becomes one *Tile* for each cell its *Subdivision* cuts its *Footprint*
  into,** or one *Tile* where it has none; a *Layer* without *Footprints* becomes *Tiles*
  from its *Outline* the same way.
- **The *Tiles* that evolve are numbered first**, those of a *Material* of infinite capacity
  after them. In each group, the *Leaves* come in the order of the tree, a *Leaf*'s *Tiles*
  together, lowest *Layer* first; then the *Layers* without *Footprints*, lowest first.
- **Each *Tile* carries its *Leaf*'s voltage domain, clock domain, power model and class**,
  as the tree resolves them.

The result holds no reference to `description` or `floorplan`: editing them afterwards
changes nothing compiled. The same documents give the same numbers. Two documents that
differ may number the same *Leaf* differently, so keep results by name, through the
catalog.

# Errors

Throws what [`validate_chip`](@ref) throws, after the same checks: those of each document,
then one `ArgumentError` listing every place the two documents disagree.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         copper: {conductivity: 400, density: 8960, specific_heat: 385}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: SINK, material: copper, thickness: 5, on: DIE}
       tree:
         - socket: S0
           contains: [{block: CORE_0}, {block: CORE_1}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: SINK, extent: [0, 0, 20, 10], subdivision: grid_2x2}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE_0, footprint: [1, 1, 5, 7]}
             - {path: /S0/CORE_1, footprint: [6, 1, 10, 7]}
       \"\"\");

julia> (; chip, catalog) = compile(description, floorplan);

julia> chip
CompiledChip: 6 Tiles (6 states), 2 Layers

julia> tiles(catalog, :SINK)
4-element Vector{Int64}:
 3
 4
 5
 6
```
"""
function compile(description::ChipDescription, floorplan::ChipFloorplan)
    validate_tree(description.tree)
    validate_stack(description.stack)
    flat = FlatFloorplan(floorplan)
    _link(description, flat)
    indices = _index_tiles(_split(flat), description.tree, description.stack)
    chip = _compiled_chip(indices, description.stack)
    catalog = CompiledCatalog(
        chip,
        indices.leaves,
        indices.layers,
        indices.node_tiles,
        indices.voltage_domains,
        indices.clock_domains,
        indices.power_models,
        indices.classes,
    )
    return (; chip, catalog)
end

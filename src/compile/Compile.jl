# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Compile

Turns a chip's two documents, a
[`ChipDescription`](@ref CalvanaEngine.Description.ChipDescription) and a
[`ChipFloorplan`](@ref CalvanaEngine.Description.Floorplan.ChipFloorplan), into its *Tiles*,
in three phases, one directory each. [`compile_chip`](@ref) runs them in order.

1. **link, the input.** Reads the *Floorplan* into the global *Frame*, checks the two
   documents against each other, and pairs every *Site* with the *Node* it names. Nothing is
   numbered yet.
2. **number, from names to numbers.** Cuts every *Footprint*, and the *Outline* of every
   *Layer* without *Footprints*, into *Tiles*; numbers the *Tiles*; codes each *Tile*'s
   voltage domain, clock domain, power model and class as integers; and finds the
   *Activities* each *Tile* runs.
3. **build, the output.** From the numbering, makes what `compile_chip` returns: a
   [`CompiledChip`](@ref), numbers only, and a
   [`CompiledCatalog`](@ref CalvanaEngine.Compile.Catalog.CompiledCatalog), which maps names
   to those numbers.

| Phase | File | Holds |
|---|---|---|
| link | `link/link.jl` | [`validate_chip`](@ref), the two documents checked against each other, and the pairing of each *Site* with its *Node* |
| link | `link/invariants.jl` | the rules of the *Floorplan* that need a whole *Layer* in view: *Footprints* apart, *Claims* nested or apart, everything inside its *Outline*, the *Regions* of its vertical coupling apart and inside its *Outline* |
| number | `number/split.jl` | each *Footprint* and *Outline* cut into the shapes of its *Tiles* |
| number | `number/tile_codes.jl` | [`TileCodes`](@ref), every *Tile*'s value of one kind of name as an integer code |
| number | `number/tile_sets.jl` | [`TileSets`](@ref), every *Tile*'s names of a kind it may hold several of, such as its *Activities*, and the warning for an *Activity* no *Tile* runs |
| number | `number/tile_indices.jl` | [`TileIndices`](@ref), every *Tile* by number with its names as codes, and the numbering that builds it |
| build | `build/graphs.jl` | [`TileGraph`](@ref), a graph over the *Tiles* whose edges are rows of one kind |
| build | `build/adjacency.jl` | where the *Tiles* meet: the rows of [`lateral`](@ref) and [`vertical`](@ref), and each *Tile*'s multiplier on vertical conduction |
| build | `build/drives.jl` | the *Tiles* grouped into *Drives* |
| build | `build/compiled_chip.jl` | [`CompiledChip`](@ref) and the functions that read it |
| build | `build/reach.jl` | the check that heat from every *Tile* reaches one held at a fixed temperature |
| build | `catalog/` | the submodule [`Catalog`](@ref CalvanaEngine.Compile.Catalog), holding the `CompiledCatalog` and the questions asked of it |

Nothing here is exported by the module; `using CalvanaEngine` gives [`compile_chip`](@ref).
Qualify another name as `CalvanaEngine.Compile.ntiles`, or import it by name. The submodule
`Catalog` is also reachable as `CalvanaEngine.Catalog`.
"""
module Compile

using ..Description: ChipDescription
using ..Geometry:
    AARegion, Axis, Coordinate, EdgeType, area, boundingbox, find_adjacency, find_overlap
using ..Description.Floorplan:
    ChipFloorplan, FlatFloorplan, FlatSite, Subdivision, cut, tolerance
using ..Description.Paths: NodePath
using ..Description.Stack: ChipStack, Interface, contacts, elevation, validate_stack
using ..Description.Tree:
    ChipTree,
    Node,
    DOMAIN_TYPES,
    DOMAIN_ATTRIBUTES,
    activities,
    descendants,
    domain_of,
    domain_property,
    isleaf,
    resolved_attribute,
    tryresolve_node,
    validate_tree
using ..Description.Vocabulary:
    AbstractTypedSymbol,
    ActivityName,
    Class,
    ClockDomain,
    PowerModelType,
    VoltageDomain,
    declared_symbols
using SparseArrays: SparseMatrixCSC, findnz, nzrange, sparse

include("link/link.jl")
include("link/invariants.jl")
include("number/split.jl")
include("number/tile_codes.jl")
include("number/tile_sets.jl")
include("number/tile_indices.jl")
include("build/graphs.jl")
include("build/adjacency.jl")
include("build/compiled_chip.jl")
include("build/drives.jl")
include("build/reach.jl")
include("catalog/Catalog.jl")

using .Catalog: CompiledCatalog

"""
    compile_chip(description::ChipDescription, floorplan::ChipFloorplan)
        -> @NamedTuple{chip::CompiledChip, catalog::CompiledCatalog}

Compile a chip's two documents into its *Tiles*, and return `chip`, a [`CompiledChip`](@ref),
and `catalog`, a [`CompiledCatalog`](@ref CalvanaEngine.Compile.Catalog.CompiledCatalog).

- **Every *Leaf* becomes one *Tile* for each cell its *Subdivision* cuts its *Footprint*
  into,** or one *Tile* where it has none. A *Layer* without *Footprints* becomes *Tiles*
  from its *Remainder* and those of the *Sites* drawn on it, each cut the same way by its
  own *Site*'s *Subdivision*; together they cover its *Outline*. On a *Layer* with
  *Footprints*, the area no *Footprint* covers makes no *Tile*.
- **The *Tiles* that evolve are numbered first**, those of a *Material* of infinite capacity
  after them. In each group, the *Leaves* come in the order of the tree, a *Leaf*'s *Tiles*
  together, lowest *Layer* first; then the *Layers* without *Footprints*, lowest first.
- **Each *Tile* carries its *Leaf*'s voltage domain, clock domain, power model and class**,
  as the tree resolves them, **and the *Activities* its *Leaf* runs**.
- **The *Tiles* are grouped into *Drives***: those one *Activity* drives within one voltage
  domain, one clock domain and one power model.
- **Each *Tile* takes a share of its *Leaf*'s power in proportion to its *Area***, the
  shares of a *Leaf*'s *Tiles* summing to `1`; a *Tile* with no *Leaf* takes none.
- **Each *Tile*'s multiplier on vertical conduction is the mean of its *Layer*'s vertical
  coupling over the *Tile*, weighted by area**, `1` where no *Region* covers it.

The result holds no reference to `description` or `floorplan`: editing them afterwards
changes nothing compiled. The same documents give the same numbers. Two documents that
differ may number the same *Leaf* differently, so keep results by name, through the
catalog.

# Errors

Throws what [`validate_chip`](@ref) throws, after the same checks: those of each document,
then one `ArgumentError` listing every problem found.

Once those pass and the *Tiles* are found, throws an `ArgumentError` of the same form if some
*Tiles* whose temperature evolves reach no *Tile* held at a fixed temperature, through the
rows of [`lateral`](@ref) and [`vertical`](@ref): heat has no way out of them, so they have
no steady state. A chip with no *Tile* at a fixed temperature at all is not refused, but
logs a warning, as does an *Activity* declared that no *Leaf* runs.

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
       tree:
         - socket: S0
           contains: [{block: CORE_0}, {block: CORE_1}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - {layer: SINK, extent: [0, 0, 20, 10], subdivision: grid_2x2}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE_0, footprint: [1, 1, 5, 7]}
             - {path: /S0/CORE_1, footprint: [6, 1, 10, 7]}
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> chip
CompiledChip: 7 Tiles (6 states), 3 Layers

julia> tiles(catalog, :SINK)
4-element Vector{Int64}:
 3
 4
 5
 6
```
"""
function compile_chip(description::ChipDescription, floorplan::ChipFloorplan)
    # link
    validate_tree(description.tree)
    validate_stack(description.stack)
    flat = FlatFloorplan(floorplan)
    _link(description, flat)
    # number
    indices = _index_tiles(_split(flat), description.tree, description.stack)
    _warn_unplaced(indices.activities)
    # build
    chip = _compiled_chip(indices, description, flat)
    _check_reach(chip, indices, flat.adjacency_distance)
    return (; chip, catalog=CompiledCatalog(chip, indices))
end

# --- compiling --------------------------------------------------------------------------
public compile_chip, validate_chip

# --- the compiled chip ------------------------------------------------------------------
public CompiledChip, nlayers, nstates, ntiles, region, regions, power_weight, power_weights
public codes,
    used_codes, activity_map, layer, layer_properties, vertical_coupling, interface
public metres_per_unit, nominal, drives, drive_map
public lateral, vertical

# --- the graphs over the tiles ----------------------------------------------------------
public TileGraph, edges, neighbors

# --- the names of a compiled chip -------------------------------------------------------
public Catalog

end # module Compile

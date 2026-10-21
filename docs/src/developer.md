```@meta
CurrentModule = CalvanaEngine
DocTestSetup = quote
    using CalvanaEngine
    using CalvanaEngine: parse_config, parse_floorplan
    using CalvanaEngine.Floorplan: FlatFloorplan, tolerance
    using CalvanaEngine.Geometry: AARect, AARegion, shapes
    using CalvanaEngine.Compile: compile, region
    using CalvanaEngine.Catalog: tiles
end
```

# How the parts fit

This page is for someone writing code against the engine. The pages on the description say
what each document means; this one says what you hold in Julia: which value each word of the
[glossary](@ref glossary-documents) is, where to find it, and which step makes it.

## From the documents to the *Tiles*

```text
 chip document ── parse_config ────► ChipDescription ──┐  vocabulary, tree, stack
                                                        ├─► compile ─┬─► CompiledChip     numbers only
 floorplan ────── parse_floorplan ─► ChipFloorplan ────┘            └─► CompiledCatalog  names ↔ Tile numbers
                                          │
                                          └─► FlatFloorplan            the floorplan in global coordinates
```

- **The two documents are read separately**, and neither needs the other: a *Floorplan* names
  *Nodes* by *Path* and is read without a tree.
- **`compile` is where they first meet.** It runs in three phases: *link* checks the two
  documents against each other and pairs every *Site* with the *Node* it names; *number* cuts
  every *Footprint* into *Tiles*, numbers them, and codes each *Tile*'s names as integers;
  *build* makes the two products. Its result holds no reference to either document.
- **`FlatFloorplan`** is what to use whenever you need positions: it is the *Floorplan* with
  every *Site* carried into one coordinate system. `compile` builds one too.

## From the *Tiles* to the thermal model

```text
 CompiledChip ── thermal ─► (; A, B_power, B_boundary, capacity)     ẋ = A x + B_power P + B_boundary T_b
                    ▲
                    └── a conductance model: PathToBoundary() unless one is passed
```

- **`thermal` reads only the `CompiledChip`**: each *Tile*'s *Region*, *Layer* and vertical
  coupling, each *Layer*'s and *Interface*'s thickness and *Material*, and the edges of
  `lateral(chip)` and `vertical(chip)`. It never sees a name.
- **A conductance model turns each edge into a conductance.** It is passed the edge and its two
  *Tiles* in SI, the documents' millimetres already converted, and a caller may pass their own:
  a subtype of `AbstractConductanceModel` with a method of `lateral_conductance` and one of
  `vertical_conductance`.
- **The model is continuous.** `x` holds the states, `1:nstates(chip)`; `P` the power on every
  *Tile*; `T_b` the temperature of every *Boundary Tile*. Discretizing it for a time step, and
  computing the power, belong to the simulation.

The walk through at the end of this page builds one.

## Words and the values that hold them

Many of the glossary's words are **roles**, not types: *Footprint*, *Extent*, *Claim* and
*Outline* are all an `AARegion`, the same kind of value put to different uses. Which one a
region is depends on the field it sits in, so look for the field, not for a type.

| Word | Julia value | Where you find it | Made by |
|---|---|---|---|
| *Shape* | an `AbstractShape`; `AARect` is one | `shapes(region)`, the pieces of a *Region* | [`Geometry`](@ref) |
| *Region* | `AARegion` | every field below | [`Geometry`](@ref) |
| *Footprint* | `AARegion`, or `nothing` | `site.footprint` on a `Site` (its own coordinates) or a `FlatSite` (global) | the author |
| *Extent* | `AARegion`, or `nothing` | `site.declared_extent` on a `FlatSite`, where the *Site* declares one | the author |
| *Claim* | `AARegion` | `site.claim` on a `FlatSite` | `FlatFloorplan` |
| *Outline* | `AARegion` | `flat.outlines[:DIE]` | the author, or computed from the *Sites* |
| *Layer*, in the plane | its name, a `Symbol` | a key: `floorplan.layers[:DIE]`, `flat.sites[:DIE]` | the author |
| *Layer*, in height | `Layer` | `description.stack.layers[:DIE]` | the author |
| *Material* | `Material` | `description.stack.materials[:silicon]` | the author |
| *Node*, *Leaf* | `Node`; a *Leaf* is one for which `isleaf(node)` holds | `description.tree`, then `resolve_node(tree, path)` | the author |
| *Path* | `NodePath` | `site.path`, or `NodePath("/S0/CORE_0")` | the author |
| *Domain* | a typed symbol, `VoltageDomain(:VC_CORE)` or `ClockDomain(…)` | `voltage_domain(tree, node)`, `clock_domain(tree, node)` | the tree and its memberships |
| *Tolerance* | a `Float64` | [`tolerance`](@ref CalvanaEngine.Floorplan.tolerance)`(flat)` | declared by the *Floorplan*, or a default |
| *Tile* | an `Int` in `1:ntiles(chip)` | `tiles(catalog, path)`, and `region(chip, tile)` for its *Region* | `compile` |

Each module's docstring opens with a table of its files and what each holds; start from
[`CalvanaEngine`](@ref), whose table lists the modules.

## *Shapes* and *Regions*

A *Region* is any set of points in a *Layer*'s plane; a *Shape* is one connected drawing
primitive, and every *Shape* is a *Region*, so anything that takes a *Region* takes a *Shape*.
In the code, `AbstractShape` is a subtype of `AbstractRegion`; `AARect`, an axis-aligned
rectangle, is a *Shape*; `AARegion` is a *Region* made of any number of `AARect`s, possibly
disconnected and with holes.

```text
AbstractRegion
├── AbstractShape
│   └── AARect
└── AARegion        a union of AARects, held in one normal form
```

**An `AARegion` is made of `AARect`s only.** Its normal form, its set operations and the
search for where *Regions* meet all rely on every edge being horizontal or vertical. A *Shape*
of another kind, a rectangle at an angle or a polygon, cannot be one of its pieces: it would
need a composite *Region* type, and algorithms, of its own.

Every field above holds an `AARegion`, even where the author wrote one rectangle: a `Site`
built with `footprint = AARect(…)` stores it as an `AARegion`.

## Two floorplans: as written, and flat

| | `ChipFloorplan` | `FlatFloorplan` |
|---|---|---|
| what it is | the *Floorplan* as written, and what `parse_floorplan` returns | the same *Floorplan* in global coordinates: `FlatFloorplan(floorplan)` |
| its *Sites* | `Site`s, nested, each drawn in its parent's *Frame* | one `FlatSite` for each *Site* that names a *Node*, in a flat list per *Layer* |
| *Templates* | written once, placed by reference | expanded at every *Placement* |
| change it | yes, through the editing verbs | no: it is read once, and an edit to the `ChipFloorplan` does not reach it |

## Comparing coordinates

Two *Coordinates* computed in different ways rarely come out exactly equal, so every
comparison of positions takes a *Tolerance*: two values no further apart are the same, and a
gap or an overlap no wider is none. [`tolerance`](@ref CalvanaEngine.Floorplan.tolerance)
returns the one a *Floorplan* uses: the one it declares, or else one scaled to the size of
the drawing. Pass it to every geometric comparison made on that *Floorplan*.

## A walk through, in code

```jldoctest developer
julia> description = parse_config("""
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree:
         - socket: S0
           contains: [{block: CORE_0}, {block: CORE_1}]
       """);

julia> floorplan = parse_floorplan("""
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 20, 10]}
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - {path: /S0/CORE_0, footprint: [1, 1, 5, 7]}
             - {path: /S0/CORE_1, footprint: [6, 1, 10, 7], subdivision: grid_2x2}
       """);

julia> description.stack.layers[:DIE].thickness
0.7

julia> flat = FlatFloorplan(floorplan);

julia> length(flat.sites[:DIE])
2

julia> flat.sites[:DIE][2].footprint
AARegion(AARect(6.0, 1.0, 10.0, 7.0))

julia> flat.outlines[:DIE]
AARegion(AARect(0.0, 0.0, 20.0, 10.0))

julia> tolerance(flat) == sqrt(eps(Float64)) * 20
true

julia> (; chip, catalog) = compile(description, floorplan);

julia> chip
CompiledChip: 6 Tiles (5 states), 2 Layers

julia> tiles(catalog, "/S0/CORE_1")
4-element Vector{Int64}:
 2
 3
 4
 5

julia> region(chip, 3)
AARegion(AARect(8.0, 1.0, 10.0, 4.0))

julia> using CalvanaEngine.Thermal: thermal

julia> (; A, B_power, B_boundary) = thermal(chip);

julia> size(A), size(B_power), size(B_boundary)
((5, 5), (5, 6), (5, 1))
```

```@meta
DocTestSetup = nothing
```

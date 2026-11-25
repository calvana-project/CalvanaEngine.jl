```@meta
CurrentModule = CalvanaEngine
DocTestSetup = quote
    using CalvanaEngine
    using CalvanaEngine: parse_config, parse_floorplan
    using CalvanaEngine.Floorplan: FlatFloorplan, tolerance
    using CalvanaEngine.Geometry: AARect, AARegion, shapes
    using CalvanaEngine.Compile: compile_chip, region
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
                                                        ├─► compile_chip ─┬─► CompiledChip     numbers only
 floorplan ────── parse_floorplan ─► ChipFloorplan ────┘                 └─► CompiledCatalog  names ↔ Tile numbers
                                          │
                                          └─► FlatFloorplan            the floorplan in global coordinates
```

- **The two documents are read separately**, and neither needs the other: a *Floorplan* names
  *Nodes* by *Path* and is read without a tree.
- **`compile_chip` is where they first meet.** It runs in three phases: *link* checks the two
  documents against each other and pairs every *Site* with the *Node* it names; *number* cuts
  every *Footprint* into *Tiles*, numbers them, and codes each *Tile*'s names as integers;
  *build* makes the two products. Its result holds no reference to either document.
- **`FlatFloorplan`** is what to use whenever you need positions: it is the *Floorplan* with
  every *Site* carried into one coordinate system. `compile_chip` builds one too.

## From the *Tiles* to the thermal model

```text
 CompiledChip ── build_thermal ─► ChipThermal     ẋ = A x + B_power P + B_boundary T_b
                    ▲
                    └── a conductance model: PathToBoundary() unless one is passed
```

- **`build_thermal` reads only the `CompiledChip`**: each *Tile*'s *Region*, *Layer* and vertical
  coupling, each *Layer*'s and *Interface*'s thickness and *Material*, and the edges of
  `lateral(chip)` and `vertical(chip)`. It never sees a name.
- **A conductance model turns each edge into a conductance.** It is passed the edge and its two
  *Tiles* in SI, the documents' millimetres already converted, and a caller may pass their own:
  a subtype of `AbstractConductanceModel` with a method of `lateral_conductance` and one of
  `vertical_conductance`.
- **The model is continuous.** `x` holds the states, `1:nstates(chip)`; `P` the power on every
  *Tile*; `T_b` the temperature of every *Boundary Tile*; temperatures in K. Discretizing it for
  a time step belongs to the simulation; the power comes from [`Power`](@ref CalvanaEngine.Power),
  below. [`steady_state`](@ref CalvanaEngine.Thermal.steady_state) gives its temperatures at a
  constant power.

The walk through at the end of this page builds one.

## From the *Tiles* to power

```text
 CompiledCatalog ─ align_power_models(catalog, library) ─► models, one per power-model code
                                   │
 CompiledChip ─────────────────────┴─► build_power ─► ChipPower     the Channels, the maps, the buffers
   its Drives: the Tiles each Activity drives, by voltage domain, clock domain and power model

 each step:  static_power!(chip_power, T)        ─► s, W per static Channel
 on a voltage change:  static_voltage!(chip_power, V)
 on a phase, V or F change:  dynamic_power!(chip_power, V, F, values)  ─► p, W per dynamic Channel
 once, for the thermal model:  dynamic_map(chip_power), static_map(chip_power)   Tiles × Channels
```

- **`build_power` takes numbers only**, as `build_thermal` does: the chip and the models already in code
  order. The names are turned into numbers before the call, through the catalog, and `build_power`
  refuses models aligned for another compile of the chip.
- **The *Activities* are the chip's.** The chip document gives *Leaves* their *Activities*,
  and compile records which *Tiles* run each,
  [`activity_map`](@ref CalvanaEngine.Compile.activity_map), and groups them into *Drives*:
  the *Tiles* one *Activity* drives within one voltage domain, one clock domain and one power
  model ([`drives`](@ref CalvanaEngine.Compile.drives),
  [`drive_map`](@ref CalvanaEngine.Compile.drive_map)).
- **A model computes the power of a whole *Leaf*; the maps share it out.** Each *Tile* takes
  its [`power_weight`](@ref CalvanaEngine.Compile.power_weight), its *Area* over its *Leaf*'s,
  so `dynamic_map(chip_power) * p` and `static_map(chip_power) * s` are each *Tile*'s power.
  The simulation folds the maps into the thermal model's input once: `B_power * dynamic_map`
  and `B_power * static_map`.
- **A dynamic *Channel*** is one of the chip's *Drives* whose power model draws dynamic power:
  few, whatever the size of the chip. **A static *Channel*** is one powered *Tile*, since
  static power reads its temperature.
- **The steps allocate nothing.** `T` holds every *Tile*'s temperature by *Tile* number, the
  states and the *Boundary Tiles* together; `V` and `F` hold each domain's value by code, the names
  sorted, as `align(catalog, VoltageDomain, …)` orders them; `values` holds, for each model, its dynamic
  *Channels*' *Activity* values, in the type the model reads.
- **A dynamic model names what it reads**, with
  [`activity_type`](@ref CalvanaEngine.Power.activity_type): `CMOSDynamic` reads
  [`CMOSActivity`](@ref CalvanaEngine.Power.CMOSActivity) values, `C_eq`, `C_off` and `P_act`.
  Each model is given values of its own type only, so two models whose fields share a name
  never read each other's. [`dynamic_channels`](@ref CalvanaEngine.Power.dynamic_channels)
  says which *Activity*, domains and model each dynamic *Channel* stands for.
- **A power model is a pair**, [`PowerModel`](@ref CalvanaEngine.Power.PowerModel): a dynamic
  model and a static one, each written once and built for one chip by `instantiate`. The engine
  ships one, [`power_model_library`](@ref CalvanaEngine.Power.power_model_library)`()`, with illustrative
  constants; a caller adds their own.

## From the *Activities* to their values

```text
 CompiledCatalog ─ resolve_workload_streams(catalog, [w => [:COMPUTE, …], …]) ─► the Streams, by code
 CompiledChip, models ─ dynamic_channels(chip, models) ─┐  the layout power holds
 the aligned workloads ─────────────────────────────────┴─► build_workload ─► ChipWorkload
                                                    the Entries, the routes, the buffers, the reports
 each event:  next_input!(wl_manager, F, V, steps_left, dt)   ─► the steps until the next values run out
              dynamic_power!(chip_power, V, F, activity_values(wl_manager))
```

- **A *Workload* runs *Streams*,** one per *Activity*. Each workload is paired with the
  *Activities* whose values it writes, by name, and
  [`resolve_workload_streams`](@ref CalvanaEngine.Compile.Catalog.resolve_workload_streams)`(catalog, pairs)` turns
  the names into codes, refusing one the chip does not declare or one listed twice; inside
  the stage a *Stream* is its *Activity*'s code.
  [`build_workload`](@ref CalvanaEngine.Workload.build_workload) takes the chip, the power models by code
  and the aligned pairs, and refuses an *Activity* that drives dynamic *Channels* and no
  workload runs. Given the `catalog` it was compiled with, which it reads for names alone,
  it writes an error as `IO (Activity 2)`; without it, as `Activity 2`.
- **An *Entry* is one *Stream* on one clock domain.** A workload's progress may follow the
  frequency, so a *Stream* whose *Tiles* are in two clock domains has two *Entries*, and
  `multiclock` says how they run: `:duplicate`, each at its own pace, or `:link`, waiting for
  each other at each *Quantum*'s end, holding an idle value meanwhile. A *Stream* whose
  *Activity* drives no dynamic *Channel*, such as one no *Leaf* runs, has no *Entry*: its
  workload model is built with no cursor on it, and is never asked for a *Quantum* of it.
- **A workload model gives *Quanta*; the manager makes the steps.** A *Quantum* is one value
  and how much it asks for, [`Seconds`](@ref CalvanaEngine.Workload.Seconds) or
  [`Cycles`](@ref CalvanaEngine.Workload.Cycles); [`next_quantum!`](@ref
  CalvanaEngine.Workload.next_quantum!) gives an *Entry*'s next one. Rounding to the step,
  mixing the *Quanta* that fall within one through [`combine_activities`](@ref
  CalvanaEngine.Power.combine_activities), serving them at the *Entry*'s frequency, cutting
  them at control instants, waiting at the barriers a [`Quantum`](@ref
  CalvanaEngine.Workload.Quantum) may carry, and counting the progress are the manager's,
  written once for every model.
- **A power model and a workload are locked by a type.** A dynamic model names the
  [`AbstractActivity`](@ref CalvanaEngine.Power.AbstractActivity) it reads, and the workload of
  each *Stream* it is driven by must write it: its values of that type, or its *Labels* with a
  *Value table* of that type. One *Stream* therefore feeds dynamic models of one type.
- **Events, not steps.** [`next_input!`](@ref CalvanaEngine.Workload.next_input!) writes the
  *Entries* whose values have run out, and returns the steps until the first next ones do, at
  most `steps_left`, the steps to the next instant `F` or `V` may change.
- **An *Entry*'s values reach every dynamic *Channel* of its *Stream* and clock**, whatever the
  *Channel*'s voltage domain and power model.
- **A *Stream*'s settings sit where it meets its workload:** `[trace => [:COMPUTE =>
  (multiclock = :link, at_end = :restart, idle = …), :MEMORY]]`, and the keywords `multiclock`
  and `at_end` give the default for every *Stream*. `at_end` is what a *Stream* does when its
  sequence ends: start again (`:restart`), hold the last values (`:hold`), hold the idle value
  (`:idle`), or idle until the workload's other such *Streams* end and start again with them
  (`:restart_together`). `until`, for the run: at the first end (`:first`), once every
  *Stream* has ended (`:last`) or ended a number of times, or never (`:limit`), the
  simulation's own limit ending it. A workload only says how to go back to its start,
  [`rewind!`](@ref CalvanaEngine.Workload.rewind!); the rest is written once, for every
  workload.
- **The run's result is its history,** [`history`](@ref CalvanaEngine.Workload.history): one
  row per event and *Entry*, saying who wrote it (`state`), with the event's progress, the time
  its work would take at its clock domain's nominal frequency, as the chip document gives it,
  and the time it was served, each *Entry*'s rows
  covering every
  step with no gap; what each *Entry* is, in [`entries`](@ref CalvanaEngine.Workload.entries); [`report`](@ref CalvanaEngine.Workload.report) gives the same of
  the current event while the run goes on. With `record=false` none is kept, and the call
  allocates nothing.
- **A workload is written without a chip** and its model built for one by
  `instantiate(w, setup)`, given its *Entries* in numbers;
  `build_workload_models(chip, power_models_by_code, workloads)` builds every one by hand, the models
  `build_workload` steps. What is written is not itself a model: a
  [`TraceData`](@ref CalvanaEngine.Workload.TraceData) becomes a
  [`TraceReplay`](@ref CalvanaEngine.Workload.TraceReplay), a
  [`SampleLibrary`](@ref CalvanaEngine.Workload.SampleLibrary) a
  [`StochasticWorkload`](@ref CalvanaEngine.Workload.StochasticWorkload).
  [`validate_workload_model`](@ref CalvanaEngine.Workload.validate_workload_model) checks a new one,
  [`dry_run`](@ref CalvanaEngine.Workload.dry_run) runs workloads with no power, on a chip or
  with the clocks given, and
  [`as_trace`](@ref CalvanaEngine.Workload.as_trace) and
  [`frozen_trace`](@ref CalvanaEngine.Workload.frozen_trace) turn a run into traces, of its
  *Quanta* and of its steps. The engine ships
  `TraceReplay`, which replays a sequence given in advance, as phases in seconds or as *Quanta*
  of cycles and seconds, and `StochasticWorkload`, which draws
  *Quanta* from a library of samples, each of so many cycles, which run faster at a higher
  frequency, or of so many seconds, which last the same at any. An add-on,
  [the roofline](workload/roofline.md), writes kernels bound by the clock or by memory.

Why the workload is built this way, with the formulas it computes, is on its own page:
[How the workload is built](workload/structure.md).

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
| *Domain* | a typed symbol, `VoltageDomain(:VC_CORE)`, `ClockDomain(…)` or `PowerModelType(…)` | `voltage_domain(tree, node)`, `clock_domain(tree, node)`, `power_model(tree, node)` | the tree and its memberships |
| *Tolerance* | a `Float64` | [`tolerance`](@ref CalvanaEngine.Floorplan.tolerance)`(flat)` | declared by the *Floorplan*, or a default |
| *Tile* | an `Int` in `1:ntiles(chip)` | `tiles(catalog, path)`, and `region(chip, tile)` for its *Region* | `compile_chip` |
| *Activity* | its code, an `Int`, a column of `activity_map(chip)`; its name, an `ActivityName` | `activities(catalog, tile)`, `tiles(catalog, ActivityName(:COMPUTE))`; its values, an `AbstractActivity` per dynamic *Channel* | the chip document |
| *Drive* | an `Int`, a column of `drive_map(chip)` | `drives(chip)`, the codes of its *Activity*, domains and power model | `compile_chip` |
| *Stream* | its *Activity*'s code, an `Int` | by its *Activity*'s name in `resolve_workload_streams(catalog, [w => [:COMPUTE]])`, coded after; an *Entry*'s `stream` in `entries(wl_manager)` | the workload, from the *Sequence* its settings name |
| *Entry* | an `Int`, a position in a workload's values | a row's `entry` in `history(wl_manager)`; its *Stream* and clock in `entries(wl_manager)` | `build_workload` |
| *Quantum* | an *Activity* value paired with its requirement, `value => Cycles(n)` or `value => Seconds(t)` | what `next_quantum!(w, e)` returns | the workload model |
| *Channel* | an `Int`, a position in `p` or in `s` | a column of `dynamic_map(chip_power)` or `static_map(chip_power)`, whose rows are its *Tiles* | `build_power` |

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
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree:
         - socket: S0
           voltage_domain: VDD
           clock_domain: CLK
           power_model: default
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

julia> (; chip, catalog) = compile_chip(description, floorplan);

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

julia> using CalvanaEngine.Thermal: build_thermal

julia> (; A, B_power, B_boundary) = build_thermal(chip);

julia> size(A), size(B_power), size(B_boundary)
((5, 5), (5, 6), (5, 1))
```

```@meta
DocTestSetup = nothing
```

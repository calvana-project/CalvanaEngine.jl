```@meta
CurrentModule = CalvanaEngine
```

# CalvanaEngine.jl

Documentation for [CalvanaEngine](https://github.com/calvana-project/CalvanaEngine.jl).

The API reference is split by module, mirroring `src/`. Each module's overview page ends with an
index of its names; the search box finds any name.

## [Running the examples](@id running-the-examples)

`CalvanaEngine` exports the two types a chip document is read into, the functions that read the
documents and a run's files (`load_*`), and the stages that set a run up (`compile_chip`,
`align_power_models`, `resolve_workload_streams`, `build_*`) with `power_model_library`, and
`load_run` and `simulate!`, which build a run from its files and run it, so most other names
are reached through their module. The examples in these pages run after these lines, pasted
once into a session; an example's own `using` lines add what is particular to it.

```julia
using CalvanaEngine
using CalvanaEngine.Vocabulary:
    ChipVocabulary, Class, ClockDomain, PowerModelType, VoltageDomain, declare!
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Tree:
    NodeKind,
    Selection,
    add_node!,
    resolved_attribute,
    clock_domain,
    define_domain!,
    resolve_node,
    select,
    set_attribute!,
    voltage_domain
using CalvanaEngine: Floorplan, Geometry
using CalvanaEngine.Geometry:
    AARect,
    AARegion,
    CENTRE,
    EAST,
    HANDLES,
    Handle,
    MX,
    MXR90,
    MY,
    MYR90,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Orientation,
    Point,
    R0,
    R90,
    R180,
    R270,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    Super,
    WEST,
    area,
    boundingbox,
    distance,
    find_adjacency,
    find_overlap,
    grid,
    handle_origin,
    handle_point,
    height,
    isreflection,
    opposite,
    scale,
    shapes,
    transform,
    translate,
    width
using CalvanaEngine.Floorplan:
    ChipFloorplan,
    FlatFloorplan,
    FlatSite,
    Site,
    Subdivision,
    bind!,
    claims,
    cut,
    extent,
    footprint,
    geometry,
    haspath,
    orient!,
    scale!,
    template,
    tolerance,
    transform!,
    translate!,
    validate_floorplan
using CalvanaEngine.Compile:
    CompiledChip,
    TileGraph,
    compile_chip,
    edges,
    lateral,
    neighbors,
    nstates,
    ntiles,
    power_weight,
    power_weights,
    region,
    regions,
    validate_chip,
    vertical
using CalvanaEngine.Catalog: CompiledCatalog, align, layername, leafpath, tiles
using CalvanaEngine.Stack:
    ChipStack, Interface, Layer, Material, contacts, elevation, validate_stack
using CalvanaEngine.Description: ChipDescription
using CalvanaEngine.Format:
    emit_config, emit_floorplan, load_floorplan, parse_config, parse_floorplan
```


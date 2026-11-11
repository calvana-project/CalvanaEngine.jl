```@meta
CurrentModule = CalvanaEngine
```

# CalvanaEngine.jl

Documentation for [CalvanaEngine](https://github.com/calvana-project/CalvanaEngine.jl).

The API reference is split by module, mirroring `src/`. Every documented name in the package
is listed below.

## [Running the examples](@id running-the-examples)

`CalvanaEngine` exports only the chip document's entry points, so most names are reached through
their module. The examples in these pages run after these lines, pasted once into a session; an
example's own `using` lines add what is particular to it.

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
    compile,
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
using CalvanaEngine.Power: CMOSActivity, weighted_field_mean
```

```@index
```

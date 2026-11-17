# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Format

The YAML documents a chip is described in: reading each into memory, and writing it back
out.

There are two documents, and each is read and written on its own:

| Document | Holds | Read with | Written with |
|---|---|---|---|
| *Chip document* | the names it declares, its *Materials* and *Stack*, and its logical tree with its *Domains* and overrides | [`load_config`](@ref), [`parse_config`](@ref) | [`emit_config`](@ref) |
| *Floorplan* | each *Layer* of the *Stack* and what sits on it, with the *Templates* they reuse | [`load_floorplan`](@ref), [`parse_floorplan`](@ref) | [`emit_floorplan`](@ref) |

| File | Holds |
|---|---|
| `read_description.jl` | [`parse_config`](@ref) and [`load_config`](@ref): a *Chip document* read into a `ChipDescription` |
| `write_description.jl` | [`emit_config`](@ref) |
| `read_floorplan.jl` | [`parse_floorplan`](@ref) and [`load_floorplan`](@ref): a *Floorplan* read into a `ChipFloorplan` |
| `write_floorplan.jl` | [`emit_floorplan`](@ref) |
| `values.jl` | every value either document spells, read and written side by side |
| `yaml.jl` | what both documents share about YAML itself: loading text, refusing a key written twice, quoting a scalar on the way out |

A `load_*` function reads a file and the matching `parse_*` function reads a string; both
return the same thing. A *Floorplan* names tree *Nodes* by *Path*, so it is read without a
tree.

In either document a key written twice in one mapping is an error, and so is a key that
overrides one merged in with YAML's `<<:`, which these documents do not support.

A *Chip document*:

```yaml
vocabulary:
  voltage_domains: [VC2]
  clock_domains: [CD1]
  classes: [core]
  power_models: [sram_5nm]
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  copper: {conductivity: 400, density: 8960, specific_heat: 385}
stack:
  - layer: LID
    material: copper
    thickness: 1
    on: DIE_0
  - layer: DIE_0
    material: silicon
    thickness: 0.7
    datum: true
tree:
  - socket: SOCKET_1
    contains:
      - chiplet: COMPUTE
        contains:
          - block: TOP_ROW
            clock_domain: CD1
            class: core
voltage_domains:
  VC2:
    matching:
      - path: "SOCKET_1/COMPUTE/**"
        kind: block
overrides:
  /SOCKET_1/COMPUTE/TOP_ROW: {power_model: sram_5nm}
```

A *Floorplan*:

```yaml
floorplan:
  - layer: DIE_0
    extent: [0, 0, 20, 20]
    contains:
      - path: /SOCKET_1/COMPUTE
        origin: [1, 1]
        from: ccd
templates:
  ccd:
    extent: [0, 0, 14, 13.5]
    contains:
      - path: TOP_ROW
        footprint: [0.2, 2.5, 3.2, 7.5]
```

The pages under `docs/src/description/` are the reference for both documents: the overview
for what they share, and a page each for the tree, the *Stack* and the *Floorplan*.
"""
module Format

using Logging: Logging
using YAML: YAML

using ..Grammar
using ..Vocabulary:
    AbstractTypedSymbol,
    ActivityList,
    ActivityName,
    Class,
    ClockDomain,
    ChipVocabulary,
    PowerModelType,
    VoltageDomain,
    attribute_type,
    declare!,
    declared_symbols,
    resolve!
using ...Geometry: AARect, AARegion, Coordinate, Handle, Orientation, Point, R0, shapes
using ..Paths: NodePath
using ..Tree:
    ChipTree,
    KindTable,
    Node,
    Selection,
    add_node!,
    define_activity!,
    define_domain!,
    domain_properties,
    domain_property,
    kind_names,
    own_attributes,
    parts,
    resolve_kind,
    resolve_node,
    set_attribute!,
    set_domain_property!,
    validate_tree
using ..Floorplan:
    ChipFloorplan, Site, Subdivision, footprint, haspath, template, validate_floorplan
using ..Stack: ChipStack, Interface, Layer, Material, elevation, validate_stack
import ..ChipDescription

# --- the chip description ---------------------------------------------------------------
public emit_config, load_config, parse_config

# --- the floorplan ----------------------------------------------------------------------
public emit_floorplan, load_floorplan, parse_floorplan

"""
    _DECLARED

The type each name list of a *Chip document*'s `vocabulary:` declares, by the role of its
key in `Grammar.VOCABULARY`.

The reader and the writer both walk `Grammar.VOCABULARY` and look each list's role up here,
so a new list in the grammar without a type here fails every read and write at once.
"""
const _DECLARED = (
    voltage_domains=VoltageDomain,
    clock_domains=ClockDomain,
    classes=Class,
    activities=ActivityName,
    power_models=PowerModelType,
)

"""
    _MEMBERSHIP_TYPES

The type of the names each membership section of a *Chip document* defines, by the role of
the section in `Grammar.DOCUMENT`: the three *Domain* types, and the *Activities*.
"""
const _MEMBERSHIP_TYPES = (
    voltage_domains=VoltageDomain,
    clock_domains=ClockDomain,
    power_models=PowerModelType,
    activities=ActivityName,
)

include("yaml.jl")
include("values.jl")
include("read_description.jl")
include("write_description.jl")
include("read_floorplan.jl")
include("write_floorplan.jl")

end # module Format

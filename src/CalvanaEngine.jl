# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    CalvanaEngine

Core computational engine of the Calvana family.

[`Description`](@ref) holds the chip description layer: a vocabulary of typed symbols, the
logical tree, and the YAML format over both. Its submodules are aliased here, so
`CalvanaEngine.Layout` and `CalvanaEngine.Description.Layout` name the same module.

A description is normally written as YAML and read with [`load_config`](@ref), which returns
a [`ChipTree`](@ref). Those two are the only exported names; every other name is `public`,
reached by qualifying it or importing it by name.

```julia
using CalvanaEngine                                  # ChipTree, load_config

tree = load_config("chip.yaml")
CalvanaEngine.voltage_domain(tree, "SOCKET_0/CCD_0/CORE_0")

using CalvanaEngine.Layout: select, resolved_attribute
```
"""
module CalvanaEngine

include("description/Description.jl")

using .Description: Description

# These aliases are the path users write, so a name can move between submodules without
# breaking a caller. Renaming or dropping one is a breaking change even if the submodule
# behind it is untouched.
const Grammar = Description.Grammar
const Vocabulary = Description.Vocabulary
const Layout = Description.Layout
const Floorplan = Description.Floorplan
const Format = Description.Format

using .Description.Vocabulary:
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModel,
    Subdivision,
    VoltageDomain,
    declare!,
    declared_symbols,
    isdeclared
using .Description.Layout:
    ChipTree,
    KindTable,
    Node,
    NodeKind,
    NodePath,
    Selection,
    add_node!,
    resolved_attribute,
    clock_domain,
    define_domain!,
    domain_members,
    domain_of,
    nodes,
    resolve_node,
    select,
    set_attribute!,
    validate_tree,
    voltage_domain
using .Description.Format: emit_config, load_config, parse_config

export ChipTree, load_config

public Description,
    Floorplan,
    Format,
    Grammar,
    Layout,
    Vocabulary,
    ChipVocabulary,
    Class,
    ClockDomain,
    KindTable,
    Node,
    NodeKind,
    NodePath,
    PowerModel,
    Selection,
    Subdivision,
    VoltageDomain,
    add_node!,
    clock_domain,
    declare!,
    declared_symbols,
    define_domain!,
    domain_members,
    domain_of,
    emit_config,
    isdeclared,
    nodes,
    parse_config,
    resolve_node,
    resolved_attribute,
    select,
    set_attribute!,
    validate_tree,
    voltage_domain

end

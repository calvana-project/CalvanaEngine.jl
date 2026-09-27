# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Format

The YAML reader and writer over `Tree.ChipTree` and over a floorplan's layers.

[`load_config`](@ref) and [`parse_config`](@ref) build a tree from a file or a string;
[`emit_config`](@ref) writes one back out. A document has six sections — `vocabulary`,
`package`, `tree`, `overrides`, `voltage_domains` and `clock_domains` — a node is written
`<kind>: <name>`, and every key on it other than `contains:` sets an attribute.

A **floorplan is a second document**, read and written on its own by
[`load_floorplan`](@ref), [`parse_floorplan`](@ref) and [`emit_floorplan`](@ref). It carries
`floorplan:` and `templates:`, names tree nodes by path, and needs no tree to parse.

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC2]
  clock_domains: [CD1]
  classes: [core]
  power_models: [sram_5nm]
package:
  - substrate: PKG_SUB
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

```yaml
floorplan:
  - layer: DIE_0
    extent: [0, 0, 20, 20]
    contains:
      - path: SOCKET_1/COMPUTE
        origin: [1, 1]
        from: ccd
templates:
  ccd:
    extent: [0, 0, 14, 13.5]
    contains:
      - path: TOP_ROW
        footprint: [0.2, 2.5, 3.2, 7.5]
```

`docs/src/description-layer.md` is the reference for the description format.
"""
module Format

using YAML

using ..Grammar
using ..Vocabulary
using ..Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModel,
    Subdivision,
    VoltageDomain,
    _symbol_tag,
    declare!,
    declared_symbols
using ...Geometry
using ..Floorplan
using ..Paths
using ..Tree
using ..Tree:
    AbstractSelection,
    ChipTree,
    DEFAULT_PACKAGE_KINDS,
    DEFAULT_TREE_KINDS,
    DomainDefinition,
    HasAttribute,
    HasKind,
    KindTable,
    Node,
    NodeKind,
    PathPattern,
    Selection,
    SelectionUnion,
    add_node!,
    define_domain!,
    haskind,
    haspackagekind,
    kind_names,
    own_attributes,
    resolve_kind,
    validate_tree

public emit_config,
    emit_floorplan, load_config, load_floorplan, parse_config, parse_floorplan

# `String` views of `Grammar`, because a YAML document hands the reader `String` keys and
# dictionary lookups have to match. Derive them; a retyped copy goes stale against `Grammar`
# without anything failing.

const DOCUMENT_SECTIONS = String[String(s) for s in Grammar.DOCUMENT_SECTIONS]
const VOCABULARY_KEYS = String[String(k) for k in Grammar.VOCABULARY_KEYS]
const CONTAINS_KEY = String(Grammar.CONTAINS)
const MATCHING_KEY = String(Grammar.MATCHING)
const ALLOW_EMPTY_KEY = String(Grammar.ALLOW_EMPTY)
const DOMAIN_KEYS = String[String(k) for k in Grammar.DOMAIN_KEYS]
const SELECTION_KEYS = Set{String}(String(k) for k in Grammar.SELECTION_KEYS)
const PACKAGE_SECTION = String(Grammar.PACKAGE)
const TREE_SECTION = String(Grammar.TREE)
const OVERRIDES_SECTION = String(Grammar.OVERRIDES)
const PATH_KEY = String(Grammar.PATH)
const KIND_KEY = String(Grammar.KIND)
const VOCABULARY_SECTION = String(Grammar.VOCABULARY)
const STRICT_KEY = String(Grammar.STRICT)
const WARN_CONFLICTS_KEY = String(Grammar.WARN_CONFLICTS)
const TREE_KINDS_KEY = String(Grammar.TREE_KINDS)
const PACKAGE_KINDS_KEY = String(Grammar.PACKAGE_KINDS)
const CLASSES_KEY = String(Grammar.CLASSES)
const POWER_MODELS_KEY = String(Grammar.POWER_MODELS)
const SUBDIVISIONS_KEY = String(Grammar.SUBDIVISIONS)

# The floorplan document's own words, in the same derived form and for the same reason.

const FLOORPLAN_SECTIONS = String[String(s) for s in Grammar.FLOORPLAN_SECTIONS]
const FLOORPLAN_SECTION = String(Grammar.FLOORPLAN)
const TEMPLATES_SECTION = String(Grammar.TEMPLATES)
const LAYER_KEYS = String[String(k) for k in Grammar.LAYER_KEYS]
const SITE_KEYS = String[String(k) for k in Grammar.SITE_KEYS]
const HANDLE_KEYS = String[String(k) for k in Grammar.HANDLE_KEYS]
const LAYER_KEY = String(Grammar.LAYER)
const ORIGIN_KEY = String(Grammar.ORIGIN)
const ORIENTATION_KEY = String(Grammar.ORIENTATION)
const EXTENT_KEY = String(Grammar.EXTENT)
const FOOTPRINT_KEY = String(Grammar.FOOTPRINT)
const SUBDIVISION_KEY = String(Grammar.SUBDIVISION)
const VERTICAL_COUPLING_KEY = String(Grammar.VERTICAL_COUPLING)
const FROM_KEY = String(Grammar.FROM)
const HANDLE_KEY = String(Grammar.HANDLE)
const OF_KEY = String(Grammar.OF)
const AT_KEY = String(Grammar.AT)
const OFFSET_KEY = String(Grammar.OFFSET)

"""
    _domain_section(::Type{VoltageDomain}) -> String
    _domain_section(::Type{ClockDomain}) -> String

Return the name of the document section a domain type's definitions live in.
"""
_domain_section(::Type{VoltageDomain}) = String(Grammar.VOLTAGE_DOMAINS)
_domain_section(::Type{ClockDomain}) = String(Grammar.CLOCK_DOMAINS)

include("parse.jl")
include("emit.jl")
include("parse_floorplan.jl")
include("emit_floorplan.jl")

end # module Format

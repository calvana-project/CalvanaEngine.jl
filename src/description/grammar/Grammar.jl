# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Grammar

The words the description format spends on structure, as `Symbol`s.

A reader holding YAML `String` keys converts at its own boundary. Nothing here is
exported — qualify a name as `CalvanaEngine.Grammar.isreserved`, or import it by name.
"""
module Grammar

public ALLOW_EMPTY,
    AT,
    CLASSES,
    CLOCK_DOMAINS,
    CONTAINS,
    DOCUMENT_SECTIONS,
    DOMAIN_KEYS,
    EXTENT,
    FLOORPLAN,
    FLOORPLAN_SECTIONS,
    FOOTPRINT,
    FROM,
    HANDLE,
    HANDLE_KEYS,
    KIND,
    LAYER,
    LAYER_KEYS,
    MATCHING,
    NODE_KEYS,
    OF,
    OFFSET,
    ORIENTATION,
    ORIGIN,
    OVERRIDES,
    PACKAGE,
    PACKAGE_KINDS,
    PATH,
    POWER_MODELS,
    RESERVED_WORDS,
    ROOT,
    SELECTION_KEYS,
    SITE_KEYS,
    STRICT,
    SUBDIVISION,
    SUBDIVISIONS,
    TEMPLATES,
    TREE,
    TREE_KINDS,
    VERTICAL_COUPLING,
    VOCABULARY,
    VOCABULARY_KEYS,
    VOLTAGE_DOMAINS,
    WARN_CONFLICTS,
    isreserved

"""
    VOCABULARY

The section declaring the names and kinds a description may use.
"""
const VOCABULARY = :vocabulary

"""
    PACKAGE

The section holding the package stack.
"""
const PACKAGE = :package

"""
    TREE

The section holding the logical tree.
"""
const TREE = :tree

"""
    OVERRIDES

The section setting attributes on nodes by path.
"""
const OVERRIDES = :overrides

"""
    VOLTAGE_DOMAINS

The section defining voltage domain membership.
"""
const VOLTAGE_DOMAINS = :voltage_domains

"""
    CLOCK_DOMAINS

The section defining clock domain membership.
"""
const CLOCK_DOMAINS = :clock_domains

"""
    DOCUMENT_SECTIONS

The top-level keys a description may have, in the order the emitter writes them.
"""
const DOCUMENT_SECTIONS = Symbol[
    VOCABULARY, PACKAGE, TREE, OVERRIDES, VOLTAGE_DOMAINS, CLOCK_DOMAINS
]

"""
    STRICT

The `vocabulary:` flag deciding whether an undeclared name is an error.
"""
const STRICT = :strict

"""
    WARN_CONFLICTS

The `vocabulary:` flag deciding whether a domain disagreement is warned about.
"""
const WARN_CONFLICTS = :warn_conflicts

"""
    TREE_KINDS

The `vocabulary:` key listing the kinds the logical tree may use, outermost first.
"""
const TREE_KINDS = :tree_kinds

"""
    PACKAGE_KINDS

The `vocabulary:` key listing the kinds the package stack may use, outermost first.
"""
const PACKAGE_KINDS = :package_kinds

"""
    CLASSES

The `vocabulary:` key declaring class names.
"""
const CLASSES = :classes

"""
    POWER_MODELS

The `vocabulary:` key declaring power model names.
"""
const POWER_MODELS = :power_models

"""
    SUBDIVISIONS

The `vocabulary:` key declaring subdivision names.
"""
const SUBDIVISIONS = :subdivisions

"""
    VOCABULARY_KEYS

The keys `vocabulary:` may carry. Attribute keys are not among them.
"""
const VOCABULARY_KEYS = Symbol[
    STRICT,
    WARN_CONFLICTS,
    TREE_KINDS,
    PACKAGE_KINDS,
    VOLTAGE_DOMAINS,
    CLOCK_DOMAINS,
    CLASSES,
    POWER_MODELS,
    SUBDIVISIONS,
]

"""
    CONTAINS

The node key holding its child nodes.
"""
const CONTAINS = :contains

"""
    MATCHING

The domain key holding its list of selection entries.
"""
const MATCHING = :matching

"""
    ALLOW_EMPTY

The domain key letting its selection match no node without that being an error.
"""
const ALLOW_EMPTY = :allow_empty

"""
    PATH

The selection-entry key holding a path pattern.
"""
const PATH = :path

"""
    KIND

The selection-entry key holding a kind filter.
"""
const KIND = :kind

"""
    ROOT

The kind of the implicit root node.
"""
const ROOT = :root

"""
    NODE_KEYS

The keys on a node that are structure rather than an attribute.
"""
const NODE_KEYS = Symbol[CONTAINS]

"""
    DOMAIN_KEYS

The keys of a domain definition.
"""
const DOMAIN_KEYS = Symbol[MATCHING, ALLOW_EMPTY]

"""
    SELECTION_KEYS

The keys of a selection entry that are not attribute filters. Any other key is one.
"""
const SELECTION_KEYS = Symbol[PATH, KIND]

# --- the floorplan document -------------------------------------------------------------
#
# The floorplan is its own file with its own entry point, so these words are a second
# grammar rather than more keys on the first. They are gathered here for the same reason the
# rest is: the reader and the writer derive their keys from one list, and a hand-maintained
# second copy agrees until the day the words change.

"""
    FLOORPLAN

The floorplan section holding the layers.
"""
const FLOORPLAN = :floorplan

"""
    TEMPLATES

The floorplan section holding the reusable units placements refer to, by name.
"""
const TEMPLATES = :templates

"""
    LAYER

The entry key naming the stack layer a group of sites is laid on.
"""
const LAYER = :layer

"""
    ORIGIN

The site key fixing where its frame sits in its parent's.
"""
const ORIGIN = :origin

"""
    ORIENTATION

The site key naming which of the eight positions its frame is in.
"""
const ORIENTATION = :orientation

"""
    EXTENT

The key holding the region a layer or a site claims.
"""
const EXTENT = :extent

"""
    FOOTPRINT

The site key holding the region it occupies.
"""
const FOOTPRINT = :footprint

"""
    SUBDIVISION

The site key overriding how its footprint splits into tiles.
"""
const SUBDIVISION = :subdivision

"""
    VERTICAL_COUPLING

The site key holding the local correction to vertical conduction.
"""
const VERTICAL_COUPLING = :vertical_coupling

"""
    FROM

The site key naming the template this site is a placement of.
"""
const FROM = :from

"""
    HANDLE

The `origin:` mapping key naming the handle on the site being placed.
"""
const HANDLE = :handle

"""
    OF

The `origin:` mapping key naming the sibling a handle is placed against.
"""
const OF = :of

"""
    AT

The `origin:` mapping key naming the handle on whatever is placed against.
"""
const AT = :at

"""
    OFFSET

The `origin:` mapping key displacing the placement in the parent's own axes.
"""
const OFFSET = :offset

"""
    FLOORPLAN_SECTIONS

The top-level keys a floorplan document may have, in the order the emitter writes them.
"""
const FLOORPLAN_SECTIONS = Symbol[FLOORPLAN, TEMPLATES]

"""
    LAYER_KEYS

The keys a `layer:` entry may carry.
"""
const LAYER_KEYS = Symbol[LAYER, EXTENT, CONTAINS]

"""
    SITE_KEYS

The keys a site may carry, in the order the format declares them.
"""
const SITE_KEYS = Symbol[
    PATH,
    ORIGIN,
    ORIENTATION,
    EXTENT,
    FOOTPRINT,
    CONTAINS,
    SUBDIVISION,
    VERTICAL_COUPLING,
    FROM,
]

"""
    HANDLE_KEYS

The keys the handle form of `origin:` may carry.
"""
const HANDLE_KEYS = Symbol[HANDLE, OF, AT, OFFSET]

# The floorplan is a separate document, so its words are not keys on a node -- but a reader
# of both should not have to hold two meanings for one word, and a kind named `from` would
# give it one. Only the two that were already reserved are kept here: widening the set would
# take away a kind name that descriptions are free to use today.
"""
    _RESERVED_FLOORPLAN_WORDS

The floorplan words that may not name a kind in a description either.
"""
const _RESERVED_FLOORPLAN_WORDS = Symbol[TEMPLATES, FROM]

# Built from the lists above rather than written out again: a hand-maintained second copy goes
# stale silently, the reader accepting a new key while the kind check still believes the word
# free. Attribute keys are checked separately and are not in here.
"""
    RESERVED_WORDS

Every word the format spends on structure, and so every word that may not name a kind.
"""
const RESERVED_WORDS = Set{Symbol}(
    Iterators.flatten((
        DOCUMENT_SECTIONS,
        VOCABULARY_KEYS,
        NODE_KEYS,
        DOMAIN_KEYS,
        SELECTION_KEYS,
        (ROOT,),
        _RESERVED_FLOORPLAN_WORDS,
    )),
)

"""
    isreserved(word::Symbol) -> Bool

Return whether `word` is in [`RESERVED_WORDS`](@ref), and so may not name a kind.

# Examples
```jldoctest
julia> CalvanaEngine.Grammar.isreserved(:tree)
true

julia> CalvanaEngine.Grammar.isreserved(:chiplet)
false
```
"""
isreserved(word::Symbol) = word in RESERVED_WORDS

end # module Grammar

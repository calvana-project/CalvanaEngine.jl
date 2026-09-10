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
    CLOCK_DOMAINS,
    CONTAINS,
    DOCUMENT_SECTIONS,
    DOMAIN_KEYS,
    KIND,
    MATCHING,
    NODE_KEYS,
    OVERRIDES,
    PACKAGE,
    PATH,
    RESERVED_WORDS,
    ROOT,
    SELECTION_KEYS,
    TREE,
    VOCABULARY,
    VOCABULARY_KEYS,
    VOLTAGE_DOMAINS,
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
    VOCABULARY_KEYS

The keys `vocabulary:` may carry. Attribute keys are not among them.
"""
const VOCABULARY_KEYS = Symbol[
    :strict,
    :warn_conflicts,
    :tree_kinds,
    :package_kinds,
    :voltage_domains,
    :clock_domains,
    :classes,
    :power_models,
    :subdivisions,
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

# Dropping one lets a description declare a kind that reading the word later takes away.
"""
    _RESERVED_AHEAD

Words the format reserves but does not read. Part of [`RESERVED_WORDS`](@ref), so they may
not name a kind.
"""
const _RESERVED_AHEAD = Symbol[:templates, :from]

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
        _RESERVED_AHEAD,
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

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Grammar

The words the two documents spend on structure, as `Symbol`s, grouped by where they appear.

Each group is a `NamedTuple` whose field names are roles and whose values are spellings, in
the order the format writes them: `Grammar.PLACEMENT.target` is the word `:of`. A reader
holding YAML `String` keys converts at its own boundary, for example with
`map(String, Grammar.SITE)`, which keeps the roles.

| Group | Holds the keys of |
|---|---|
| [`DOCUMENT`](@ref) | the chip document's top level |
| [`VOCABULARY`](@ref) | its `vocabulary:` section |
| [`MATERIAL`](@ref) | a material's definition under `materials:` |
| [`STACK_LAYER`](@ref) | an entry of `stack:` |
| [`INTERFACE`](@ref) | an entry of a stack layer's `interface:` |
| [`NODE`](@ref) | a tree node, beyond its kind and its attributes |
| [`DOMAIN`](@ref) | a domain definition |
| [`SELECTION`](@ref) | a selection entry, beyond its attribute filters |
| [`FLOORPLAN_DOCUMENT`](@ref) | the floorplan document's top level |
| [`FLOORPLAN_VOCABULARY`](@ref) | its `vocabulary:` section |
| [`LAYER`](@ref) | a floorplan's `layer:` entry |
| [`SITE`](@ref) | a site |
| [`PLACEMENT`](@ref) | the handle form of a site's `origin:` |

Nothing here is exported. Qualify a name as `CalvanaEngine.Grammar.isreserved`, or import it
by name.
"""
module Grammar

# Each spelling is written once, as a literal in the first group that uses it; a later group
# sharing the word takes it from there. Renaming a word is then one edit, and a test holds
# the file to it.

# --- the chip document ------------------------------------------------------------------
public DOCUMENT, VOCABULARY, MATERIAL, STACK_LAYER, INTERFACE, NODE, DOMAIN, SELECTION, ROOT

# --- the floorplan document -------------------------------------------------------------
public FLOORPLAN_DOCUMENT, FLOORPLAN_VOCABULARY, LAYER, SITE, PLACEMENT

# --- reserved words ---------------------------------------------------------------------
public RESERVED_WORDS, isreserved

"""
    DOCUMENT

The top-level keys of a chip document, by role, in the order the writer emits them: the
names declared, the physical chip, then the logical chip with its rules weakest first, domain
membership before the tree and the tree before `overrides:`.
"""
const DOCUMENT = (
    vocabulary=:vocabulary,
    materials=:materials,
    stack=:stack,
    voltage_domains=:voltage_domains,
    clock_domains=:clock_domains,
    tree=:tree,
    overrides=:overrides,
)

"""
    VOCABULARY

The keys of a chip document's `vocabulary:` section, by role.

`strict` and `warn_conflicts` are flags; `kinds` lists the tree's kinds outermost first; the
others each declare the names one attribute may take. The two domain keys are spelled as the
sections that define the domains' members.
"""
const VOCABULARY = (
    strict=:strict,
    warn_conflicts=:warn_conflicts,
    kinds=:kinds,
    voltage_domains=DOCUMENT.voltage_domains,
    clock_domains=DOCUMENT.clock_domains,
    classes=:classes,
    power_models=:power_models,
    subdivisions=:subdivisions,
)

"""
    MATERIAL

The keys of a material's definition under `materials:`, by role, in the order the writer emits
them. All three are required.
"""
const MATERIAL = (
    conductivity=:conductivity, density=:density, specific_heat=:specific_heat
)

"""
    STACK_LAYER

The keys of an entry of `stack:`, by role, in the order the writer emits them. `name` is the
key holding the layer's name, which a floorplan's layer entry shares; exactly one of `datum`,
`on` and `below` says where the layer sits.
"""
const STACK_LAYER = (
    name=:layer,
    material=:material,
    thickness=:thickness,
    datum=:datum,
    on=:on,
    below=:below,
    interface=:interface,
)

"""
    INTERFACE

The keys of an entry of a stack layer's `interface:`, by role, in the order the writer emits
them: the face it is on, the layers it is for, and the film's material and thickness.
"""
const INTERFACE = (
    face=:face, with=:with, material=STACK_LAYER.material, thickness=STACK_LAYER.thickness
)

"""
    NODE

The keys on a tree node that are structure rather than an attribute, by role.
"""
const NODE = (contains=:contains,)

"""
    DOMAIN

The keys of a domain definition, by role: its selection entries, and whether it may match no
node.
"""
const DOMAIN = (matching=:matching, allow_empty=:allow_empty)

"""
    SELECTION

The keys of a selection entry that are not attribute filters, by role. Any other key on an
entry filters by an attribute.
"""
const SELECTION = (path=:path, kind=:kind)

"""
    ROOT

The kind of the implicit root node, which no document may write.
"""
const ROOT = :root

"""
    FLOORPLAN_DOCUMENT

The top-level keys of a floorplan document, by role, in the order the writer emits them:
the floorplan's own settings, the layers, and the reusable units placements refer to by name.
"""
const FLOORPLAN_DOCUMENT = (
    vocabulary=DOCUMENT.vocabulary, floorplan=:floorplan, templates=:templates
)

"""
    FLOORPLAN_VOCABULARY

The keys of a floorplan document's `vocabulary:` section, by role: the largest distance at
which two footprints count as adjacent, and the tolerance for the floorplan's comparisons.
"""
const FLOORPLAN_VOCABULARY = (adjacency_distance=:adjacency_distance, tolerance=:tolerance)

"""
    LAYER

The keys of a floorplan's `layer:` entry, by role, in the order the writer emits them. `name`
is the key holding the layer's name, which the stack's entry for the layer shares;
`subdivision` cuts the extent of a layer holding no bound site into tiles.
"""
const LAYER = (
    name=STACK_LAYER.name, extent=:extent, subdivision=:subdivision, contains=NODE.contains
)

"""
    SITE

The keys a floorplan site may carry, by role, in the order the writer emits them.
`template` is the key naming the template a site is a placement of.
"""
const SITE = (
    path=SELECTION.path,
    origin=:origin,
    orientation=:orientation,
    extent=LAYER.extent,
    footprint=:footprint,
    subdivision=LAYER.subdivision,
    vertical_coupling=:vertical_coupling,
    template=:from,
    contains=NODE.contains,
)

"""
    PLACEMENT

The keys of the handle form of a site's `origin:`, by role: the handle on the site being
placed, the sibling it is placed against, the handle on that sibling, and a displacement.
"""
const PLACEMENT = (handle=:handle, target=:of, target_handle=:at, offset=:offset)

# The floorplan is a separate document, so its words are not keys on a node. But a reader of
# both should not have to hold two meanings for one word, and a kind named `from` would give
# it one. Only these two are reserved: widening the set would take away kind names that
# descriptions are free to use.
"""
    _RESERVED_FLOORPLAN_WORDS

The floorplan words that may not name a kind in a chip document either.
"""
const _RESERVED_FLOORPLAN_WORDS = (FLOORPLAN_DOCUMENT.templates, SITE.template)

# Built from the groups rather than written out again: a second copy goes stale silently, the
# reader accepting a new key while the kind check still believes the word free. Attribute
# keys are checked separately and are not in here.
"""
    RESERVED_WORDS

Every word the chip document spends on structure, and so every word that may not name a
kind.
"""
const RESERVED_WORDS = Set{Symbol}(
    Iterators.flatten((
        DOCUMENT,
        VOCABULARY,
        MATERIAL,
        STACK_LAYER,
        INTERFACE,
        NODE,
        DOMAIN,
        SELECTION,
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

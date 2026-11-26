# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Grammar

The words the documents spend on structure, as `Symbol`s, grouped by where they appear.

Each group is a `NamedTuple` whose field names are roles and whose values are spellings, in
the order the format writes them: `Grammar.PLACEMENT.target` is the word `:of`. A reader
holding YAML `String` keys converts at its own boundary, for example with
`map(String, Grammar.SITE)`, which keeps the roles.

| Group | Holds the keys of |
|---|---|
| [`DOCUMENT`](@ref) | the *Chip document*'s top level |
| [`VOCABULARY`](@ref) | its `vocabulary:` section |
| [`MATERIAL`](@ref) | a *Material*'s definition under `materials:` |
| [`STACK_LAYER`](@ref) | an entry of `stack:` |
| [`INTERFACE`](@ref) | an entry of a *Layer*'s `interface:` |
| [`NODE`](@ref) | a tree *Node*, beyond its *Kind* and its *Attributes* |
| [`DOMAIN`](@ref) | a *Domain* definition |
| [`SELECTION`](@ref) | a *Selection* entry, beyond its *Attribute* filters |
| [`FLOORPLAN_DOCUMENT`](@ref) | the *Floorplan* document's top level |
| [`FLOORPLAN_VOCABULARY`](@ref) | its `vocabulary:` section |
| [`LAYER`](@ref) | a *Floorplan*'s `layer:` entry |
| [`COUPLING`](@ref) | an entry of a *Layer*'s `vertical_coupling:` |
| [`SITE`](@ref) | a *Site* |
| [`PLACEMENT`](@ref) | the *Handle* form of a *Site*'s `origin:` |
| [`POWER_MODEL_DOCUMENT`](@ref) | a *Power model document*'s top level |
| [`MODEL`](@ref) | a model's entry in a document, beyond its type's parameters |
| [`SCENARIO`](@ref) | a *Scenario*'s top level |
| [`SCENARIO_ITEM`](@ref) | an item of its `workloads:` |
| [`SIMULATION`](@ref) | its `simulation:` block, the run's own settings |
| [`STREAM`](@ref) | the settings of an *Activity* under an item's `activities:`, those of its *Stream* |
| [`WORKLOAD_DOCUMENT`](@ref) | a *Workload file* |
| [`VALUE_TABLE`](@ref) | a *Value table*'s file |
| [`SAMPLE`](@ref) | a sample in a library's samples file |
| [`DATA_COLUMN`](@ref), [`LABEL_COLUMNS`](@ref) | a data file's header, beyond a value's fields |

Nothing here is exported. Qualify a name as `CalvanaEngine.Grammar.isreserved`, or import it
by name.
"""
module Grammar

# Each spelling is written once, as a literal in the first group that uses it; a later group
# sharing the word takes it from there. Renaming a word is then one edit, and a test holds
# the file to it.

# --- the chip document ------------------------------------------------------------------
public DOCUMENT, VOCABULARY, MATERIAL, STACK_LAYER, INTERFACE, NODE, DOMAIN, LIST, SELECTION
public ROOT

# --- the floorplan document -------------------------------------------------------------
public FLOORPLAN_DOCUMENT, FLOORPLAN_VOCABULARY, LAYER, COUPLING, SITE, PLACEMENT

# --- the power model document -----------------------------------------------------------
public POWER_MODEL_DOCUMENT, MODEL

# --- the scenario and its files ---------------------------------------------------------
public SCENARIO, SCENARIO_ITEM, SIMULATION, STREAM, WORKLOAD_DOCUMENT, VALUE_TABLE, SAMPLE
public DATA_COLUMN, LABEL_COLUMNS

# --- reserved words ---------------------------------------------------------------------
public RESERVED_WORDS, isreserved

"""
    DOCUMENT

The top-level keys of a *Chip document*, by role, in the order the writer emits them: the
names declared, the physical chip, then the logical chip with its rules weakest first,
*Domain* membership before the tree and the tree before `overrides:`.
"""
const DOCUMENT = (
    vocabulary=:vocabulary,
    materials=:materials,
    stack=:stack,
    voltage_domains=:voltage_domains,
    clock_domains=:clock_domains,
    power_models=:power_models,
    activities=:activities,
    tree=:tree,
    overrides=:overrides,
)

"""
    VOCABULARY

The keys of a *Chip document*'s `vocabulary:` section, by role.

`strict` and `warn_conflicts` are flags; `kinds` lists the tree's *Kinds* outermost first;
the others each declare the names one *Attribute* may take. The *Domain* keys are spelled
as the sections that define the *Domains*' members.
"""
const VOCABULARY = (
    strict=:strict,
    warn_conflicts=:warn_conflicts,
    kinds=:kinds,
    voltage_domains=DOCUMENT.voltage_domains,
    clock_domains=DOCUMENT.clock_domains,
    classes=:classes,
    power_models=DOCUMENT.power_models,
    activities=DOCUMENT.activities,
)

"""
    MATERIAL

The keys of a *Material*'s definition under `materials:`, by role, in the order the writer
emits them. All three are required.
"""
const MATERIAL = (
    conductivity=:conductivity, density=:density, specific_heat=:specific_heat
)

"""
    STACK_LAYER

The keys of an entry of `stack:`, by role, in the order the writer emits them. `name` is the
key holding the *Layer*'s name, which a *Floorplan*'s *Layer* entry shares; exactly one of
`datum`, `on` and `below` says where the *Layer* sits.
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

The keys of an entry of a *Layer*'s `interface:`, by role, in the order the writer emits
them: the face it is on, the *Layers* it is for, and the film's *Material* and thickness.
"""
const INTERFACE = (
    face=:face, with=:with, material=STACK_LAYER.material, thickness=STACK_LAYER.thickness
)

"""
    NODE

The keys on a tree *Node* that are structure rather than an *Attribute*, by role.
"""
const NODE = (contains=:contains,)

"""
    DOMAIN

The keys of a *Domain* definition, by role: its *Selection* entries, and whether it may
match no *Node*.
"""
const DOMAIN = (matching=:matching, allow_empty=:allow_empty)

"""
    LIST

The key of an *Attribute* list written as a mapping, by role: `add`, whose list adds to what
the *Node* inherits; a list written bare replaces it.
"""
const LIST = (add=:add,)

"""
    SELECTION

The keys of a *Selection* entry that are not *Attribute* filters, by role. Any other key on
an entry filters by an *Attribute*.
"""
const SELECTION = (path=:path, kind=:kind)

"""
    ROOT

The *Kind* of the implicit *Root*, which no document may write.
"""
const ROOT = :root

"""
    FLOORPLAN_DOCUMENT

The top-level keys of a *Floorplan* document, by role, in the order the writer emits them:
the *Floorplan*'s own settings, the *Layers*, and the reusable units *Placements* refer to
by name.
"""
const FLOORPLAN_DOCUMENT = (
    vocabulary=DOCUMENT.vocabulary, floorplan=:floorplan, templates=:templates
)

"""
    FLOORPLAN_VOCABULARY

The keys of a *Floorplan* document's `vocabulary:` section, by role: the largest distance at
which two *Footprints* count as adjacent, and the *Tolerance* for the *Floorplan*'s
comparisons.
"""
const FLOORPLAN_VOCABULARY = (adjacency_distance=:adjacency_distance, tolerance=:tolerance)

"""
    LAYER

The keys of a *Floorplan*'s `layer:` entry, by role, in the order the writer emits them.
`name` is the key holding the *Layer*'s name, which the *Stack*'s entry for the *Layer*
shares; `subdivision` cuts the *Layer*'s *Remainder*, the *Outline* less the *Sites* on it;
`vertical_coupling` lists the *Regions* of the *Layer* whose vertical conduction is
multiplied, each an entry of [`COUPLING`](@ref).
"""
const LAYER = (
    name=STACK_LAYER.name,
    extent=:extent,
    subdivision=:subdivision,
    vertical_coupling=:vertical_coupling,
    contains=NODE.contains,
)

"""
    COUPLING

The keys of one entry of a *Layer*'s `vertical_coupling:`, by role, in the order the writer
emits them: the *Region*, and the multiplier on vertical conduction through it.
"""
const COUPLING = (region=:region, value=:value)

"""
    SITE

The keys a *Site* may carry, by role, in the order the writer emits them.
`template` is the key naming the *Template* a *Site* is a *Placement* of.
"""
const SITE = (
    path=SELECTION.path,
    origin=:origin,
    orientation=:orientation,
    extent=LAYER.extent,
    footprint=:footprint,
    subdivision=LAYER.subdivision,
    template=:from,
    contains=NODE.contains,
)

"""
    PLACEMENT

The keys of the *Handle* form of a *Site*'s `origin:`, by role: the *Handle* on the *Site*
being placed, the sibling it is placed against, the *Handle* on that sibling, and a
displacement.
"""
const PLACEMENT = (handle=:handle, target=:of, target_handle=:at, offset=:offset)

"""
    POWER_MODEL_DOCUMENT

The top-level keys of a *Power model document*, by role, in the order the writer emits them:
the dynamic model and the static model.
"""
const POWER_MODEL_DOCUMENT = (dynamic=:dynamic, static=:static)

"""
    MODEL

The key a model's entry names its type by, in a *Power model document*: every other key of
the entry is one of that type's parameters.
"""
const MODEL = (type=:type,)

"""
    SCENARIO

The top-level keys of a *Scenario*, by role: the run's settings, which are keywords of the
workload stage, then the default value table, the workloads that run, and the block of the
simulation's own settings.
"""
const SCENARIO = (
    until=:until,
    record=:record,
    seed=:seed,
    at_end=:at_end,
    multiclock=:multiclock,
    values=:values,
    workloads=:workloads,
    simulation=:simulation,
)

"""
    SIMULATION

The keys of a *Scenario*'s `simulation:` block, by role: the length of a *Step*, how long a
call runs when given no length, the starting temperature, the frequencies and the voltages by
name, the *Discretization* and the *Coupling*, each of these two a word or a mapping whose
[`MODEL`](@ref)`.type` names it.
"""
const SIMULATION = (
    dt=:dt,
    duration=:duration,
    initial_temperature=:initial_temperature,
    F=:F,
    V=:V,
    discretization=:discretization,
    coupling=:coupling,
)

"""
    SCENARIO_ITEM

The keys of one item of a *Scenario*'s `workloads:`, by role: its *Workload file*, the value
table replacing the default, the workload's own seed, and the *Activities* it feeds, each with
the settings of its *Stream*.
"""
const SCENARIO_ITEM = (
    workload=:workload,
    values=SCENARIO.values,
    seed=SCENARIO.seed,
    activities=DOCUMENT.activities,
)

"""
    STREAM

The settings an *Activity* is given under a *Scenario* item's `activities:`, which are its
*Stream*'s, by role: the *Sequence* it reads, what it does at
its end, how its *Entries* on several clock domains run, and its idle value, a label or the value's
fields.
"""
const STREAM = (
    sequence=:sequence, at_end=SCENARIO.at_end, multiclock=SCENARIO.multiclock, idle=:idle
)

"""
    WORKLOAD_DOCUMENT

The keys of a *Workload file*, by role: its kind, by its key, the kind's parameters, and its
data, one file or *Sequence* names mapped to files.
"""
const WORKLOAD_DOCUMENT = (type=MODEL.type, parameters=:parameters, data=:data)

"""
    VALUE_TABLE

The key of a *Value table*'s file: each *Label*'s value.
"""
const VALUE_TABLE = (values=SCENARIO.values,)

"""
    SAMPLE

The keys of one sample in a library's samples file, by role: its *Label*, how much it asks
for, cycles or seconds, and its weight.
"""
const SAMPLE = (label=:label, cycles=:cycles, seconds=:seconds, weight=:weight)

"""
    DATA_COLUMN

The columns a data file's header may name beside a value's fields, by role: what a trace's
row asks for, a kernel's operations and bytes, and the *Labels*, one or, for a roofline's
kernels apart, one for each side.
"""
const DATA_COLUMN = (
    seconds=SAMPLE.seconds,
    cycles=SAMPLE.cycles,
    ops=:ops,
    bytes=:bytes,
    label=SAMPLE.label,
    compute=:compute,
    memory=:memory,
)

"""
    LABEL_COLUMNS

The columns of a data file whose cells are *Labels*; every other cell is a number.
"""
const LABEL_COLUMNS = (DATA_COLUMN.label, DATA_COLUMN.compute, DATA_COLUMN.memory)

# The floorplan is a separate document, so its words are not keys on a node. But a reader of
# both should not have to hold two meanings for one word, and a kind named `from` would give
# it one. Only these two are reserved: widening the set would take away kind names that
# descriptions are free to use.
"""
    _RESERVED_FLOORPLAN_WORDS

The *Floorplan* words that may not name a *Kind* in a *Chip document* either.
"""
const _RESERVED_FLOORPLAN_WORDS = (FLOORPLAN_DOCUMENT.templates, SITE.template)

# Built from the groups rather than written out again: a second copy goes stale silently, the
# reader accepting a new key while the kind check still believes the word free. Attribute
# keys are checked separately and are not in here.
"""
    RESERVED_WORDS

Every word the *Chip document* spends on structure, and so every word that may not name a
*Kind*.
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
        LIST,
        SELECTION,
        (ROOT,),
        _RESERVED_FLOORPLAN_WORDS,
    )),
)

"""
    isreserved(word::Symbol) -> Bool

Return whether `word` is in [`RESERVED_WORDS`](@ref), and so may not name a *Kind*.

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

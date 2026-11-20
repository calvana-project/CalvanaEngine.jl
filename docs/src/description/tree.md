# The logical tree

The logical tree says how a chip is **organised**: what its parts are called, how they nest, what
each one is, which rails, clocks and power models each is on, and which *Activities* it runs. It
holds no geometry: where a part sits is the [*Floorplan*](@ref glossary-documents)'s job, and
what it is built from is the [*Stack*](@ref glossary-stack)'s.

The tree is written in the chip document, under `vocabulary:`, `tree:`, `overrides:`,
`voltage_domains:`, `clock_domains:`, `power_models:` and `activities:`, and read into a
`ChipTree`, the `tree` of the `ChipDescription` that `load_config` returns. Its functions are in
`CalvanaEngine.Tree`.

## Nodes

A [*Node*](@ref glossary-tree) has a **name**, a *Kind*, *Attributes*, and **children, kept in
the order they were added**. The *Root* is implicit and unnamed: no document writes it, and the
top entries of `tree:` are its children.

```text
tree:
  - socket: SOCKET_0          # <kind>: <name>
    power_model: cmos_7nm     # an attribute
    contains:                 # the children
      - chiplet: CCD_0
```

A node is written `<kind>: <name>`. Every other key on it is an *Attribute*, except `contains:`,
which holds its children as a list. An entry with no kind key, or with two, is refused.

!!! note "`contains:` is the only way to nest"
    A node carries both attributes and children, and a YAML mapping cannot also be a list. JSON
    has the same limit.

The same tree, built in Julia:

```julia
using CalvanaEngine
using CalvanaEngine.Vocabulary: ChipVocabulary, PowerModelType, declare!
using CalvanaEngine.Tree: add_node!

vocabulary = ChipVocabulary()
declare!(vocabulary, PowerModelType, :cmos_7nm)
tree = ChipTree(vocabulary)
socket = add_node!(tree, "", :SOCKET_0, :socket;
                   attributes=Dict(:power_model => PowerModelType(:cmos_7nm)))
add_node!(tree, socket, :CCD_0, :chiplet)
```

`add_node!` checks each node as it adds it, and a failed call leaves the tree as it was.
`validate_tree` checks what needs the whole tree, such as a *Domain* that selects no node. The
reader runs it on every document.

### Kinds and their order

A node's *Kind* is its level: *where it sits*. Kinds are declared per document, as an ordered
list, and **a kind's position in the list is its level**:

```text
vocabulary:
  kinds: [socket, chiplet, cluster, component, block]
```

That list is also the default, so a document with no opinion about levels declares none.

**The rule: a child's level is strictly greater than its parent's.** So kinds appear in the
declared order, and any may be skipped:

- `socket → chiplet → component → block`: legal.
- `socket → chiplet → block`: a skipped level, legal.
- `socket → block`: two skipped levels, legal.
- `block → component`: reversed, **refused**.
- `chiplet → chiplet`: repeated, **refused**.

Because a level may be skipped, **adding a level costs nothing to documents that ignore it**.
That is why `cluster` is in the default list: a document that never writes `cluster:` behaves
exactly as if it were not there.

### Leaves

A [*Leaf*](@ref glossary-tree) is a *Node* with no children, whatever its *Kind*. A leaf is
what carries a *Footprint* in the floorplan and, once compiled, power. The kind `block` is only a
level: a `chiplet` with nothing inside it is a *Leaf* too, and so is Example A's `HBM_STACK_0`
below.

### Names and paths

Names are **unique among siblings**, and need not be unique anywhere else: `CCD_0` under two
sockets is two nodes, and the *Path* tells them apart. A name may not be empty, and may not
contain `/`, `*`, `?`, `[` or `]`, which a path or a pattern would read as syntax.

A [*Path*](@ref glossary-tree) is the names from the *Root* down, joined by `/`.

- **Absolute**, with a leading `/`: followed from the *Root*, whatever it is resolved against.
- **Relative**, without one: followed from the node it is resolved against. Resolved against
  the tree, it starts from the *Root*, so `SOCKET_0/CCD_0` reads the way it looks.

```julia
using CalvanaEngine.Tree: resolve_node

resolve_node(tree, "SOCKET_0/CCD_0")        # from the root
resolve_node(tree, "/SOCKET_0/CCD_0")       # the same node
resolve_node(chiplet, "CLUSTER_0/CORE_0")   # relative to that chiplet
resolve_node(chiplet, "/SOCKET_0/IOD")      # absolute: `chiplet` does not matter
```

Relative paths are what lets a unit written once name the parts inside it wherever it is
placed; the floorplan's *Templates* rely on it.

!!! note "Repeating a name is not instancing"
    Two nodes called `CCD_0` under different parents are two independent nodes that share a
    name. Nothing is shared and nothing is written once: the tree has no templates. See
    [Future features](future.md).

## Vocabulary

Every name a node's attributes refer to is a [*Typed symbol*](@ref glossary-tree): a `Symbol`
inside a type saying what it names, such as `VoltageDomain(:VC2)` or `Class(:core)`. Two
mechanisms, one job each:

- **the type** keeps kinds of name apart: a place that takes a `VoltageDomain` refuses a
  `ClockDomain`, and `:VC2` may be declared as both without the two meeting;
- **the *Vocabulary*** decides existence: a name is declared before it is used.

```text
vocabulary:
  voltage_domains: [VC2, VC3]
  clock_domains: [CD1]
  classes: [core, cache]
  power_models: [cmos_7nm, sram_7nm]
  activities: [COMPUTE, MEMORY]
```

### Strict and non-strict

**Strict is the default.** An undeclared name is refused where it is used, with a message naming
its type, the name, and every name that *is* declared.

**Non-strict** (`strict: false`) declares the name where it is first used instead, and warns,
**once per name**: the second use finds it declared. Without the warning a typo, `VC_2` for
`VC2`, would silently make a second domain and a plausible wrong answer, the failure strictness
exists to prevent.

## Attributes

An [*Attribute*](@ref glossary-tree) is a key and a value set on a node.

### The engine owns the keys

Attribute keys are **not declarable**. The engine defines them, and the type each value takes:

| Key | Value | Meaning |
|---|---|---|
| `voltage_domain` | `VoltageDomain` | the rail this node is on |
| `clock_domain` | `ClockDomain` | the clock this node is on |
| `class` | `Class` | what the node is: core, cache, phy |
| `power_model` | `PowerModelType` | the power model the node is evaluated with |
| `activity` | `ActivityList`, a list of `ActivityName`s | the [*Activities*](@ref glossary-power) the node runs |

So a misspelled key is an **error**, naming every key there is, rather than a line silently
ignored: `powr_model` is refused. It is also what tells the reader how to read a value: a bare
`VC2` under `voltage_domain:` becomes `VoltageDomain(:VC2)` because the table says so.

### Every value is a declared name

There are no bare numbers and no free words among the values. **Every attribute value is a
*Typed symbol* the document declares**, in the `vocabulary:` list for its type, or for
`activity`, a list of them. That is where
`strict` gets its reach: a value that were a plain word or number would be the one place a typo
could pass.

```text
power_model: cmsos      # refused: undeclared PowerModelType `:cmsos`
```

### Inheritance

**Every attribute inherits.** A node's *Resolved* value of an attribute is the one set on the
node itself or, failing that, on its nearest ancestor that sets it. A handful of nodes can so
describe many leaves.

- `resolved_attribute(node, key)`: the *Resolved* value, throwing if it is set nowhere between
  the node and the *Root*;
- `resolved_attribute(node, key, default)`: the *Resolved* value, or `default`;
- `own_attributes(node)`: only what is set on the node itself, its *Own* attributes.

## Selection

A [*Selection*](@ref glossary-tree) names a set of nodes without listing them: a path pattern,
and conditions every node it selects must also meet.

```julia
using CalvanaEngine.Tree: Selection, select

select(tree, Selection("SOCKET_0/**"; kind=:block, attributes=Dict(:class => :core)))
```

### Path patterns

| Pattern | Matches |
|---|---|
| `SOCKET_0/CCD_0` | exactly that path |
| `SOCKET_0/*` | exactly one more segment: `SOCKET_0/CCD_0`, not `SOCKET_0/CCD_0/CORE_0` |
| `SOCKET_0/**` | **zero or more** segments, so `SOCKET_0` itself too |
| `**` | every node of the tree |
| `**/HBM_STACK_0` | any node named `HBM_STACK_0`, at any depth |
| `SOCKET_0/*/CLUSTER_1` | `*` in the middle: any one segment between |
| `CCD_0/CORE_*` | one segment, by a glob **inside** the name |
| `CCD_0/PHY_?` | one segment, `?` standing for exactly one character |
| `CCD_0/L[123]` | one segment, with a character class; `[!0-9]` negates |

A pattern is always matched against a node's whole *Path* from the *Root*, so a leading `/`
changes nothing.

#### The convention, and where it differs

Patterns follow `globstar`, the convention `.gitignore`, Ant and `shopt -s globstar` share, in
two places deliberately not the shell's:

| | Here | A shell |
|---|---|---|
| `A/**` | includes `A` itself | usually only what is *inside* `A` |
| a bare `*` segment | never matches an empty name | can |

The first makes "this subtree" one pattern rather than two. The second is not a choice: a node
name is never empty. Inside a segment the shell's rule holds, so `CORE_*` matches a node named
`CORE_`.

Anything that is not a glob is literal, regex characters included: `B.C` matches the node named
`B.C` and nothing else. An unclosed `[` is an **error** naming the pattern.

!!! warning "`**` matches zero segments, so it includes the node it starts from"
    `SOCKET_0/**` matches `SOCKET_0` itself as well as everything under it. Add `kind: block`
    when only the blocks are meant.

#### `*` against `**`, exhaustively

`*` takes **exactly one** segment. `**` takes **zero or more**. Every difference follows from that
sentence, but the consequences are easy to get wrong, so here is the whole table, against a tree
holding `A`, `A/B`, `A/B/C`, `A/B/X/C`, `A/C`, `A/B/C/D` and `Z`:

```text
pattern  A         A/B       A/B/C     A/B/X/C   A/C       A/B/C/D   Z
-------------------------------------------------------------------------------
A        yes       ·         ·         ·         ·         ·         ·
A/*      ·         yes       ·         ·         yes       ·         ·
A/**     yes       yes       yes       yes       yes       yes       ·
A/*/C    ·         ·         yes       ·         ·         ·         ·
A/**/C   ·         ·         yes       yes       yes       ·         ·
**/C     ·         ·         yes       yes       yes       ·         ·
A/*/*    ·         ·         yes       ·         ·         ·         ·
**       yes       yes       yes       yes       yes       yes       yes
```

- **`A`, `A/*` and `A/**`.** `A` is only `A`. `A/*` is only the children of `A`. `A/**` is `A`
  *and every descendant*: written to mean "the blocks under `A`", it also gives `A` and every
  node between, which is what `kind:` is for.
- **`A/*/C` and `A/**/C`.** Both match `A/B/C`. Only `A/**/C` also matches `A/C`, with nothing
  between, and `A/B/X/C`, with two. `*` fixes the depth and `**` does not.
- **`A/*/*` and `A/**`.** `A/*/*` is exactly the grandchildren; `A/**` is everything at any
  depth, `A` included.
- **`**` matches everything**, the *Root* included, which is harmless: the *Root* is never
  selected.

The rule of thumb: **`**` for "anywhere below here", `*` when the depth matters.**

### Conditions

Every condition of a *Selection* must hold of a node its pattern matched:

- `kind`: the node's *Kind*;
- an attribute: the node's *Resolved* value of it, so an inherited value counts.

In a document, an entry's `path:` and `kind:` are the structural keys and **every other key is
an attribute condition**, as on a node every key but the kind and `contains:` is an attribute.

Selections join with `|`: a node either matches is selected. There is no difference or
intersection of selections.

### Matching nothing is an error

A selection matching no node throws. It is almost always a typo, and a silently empty domain is
the failure the strict vocabulary exists to prevent. The way out is written down:
`allow_empty: true` in a document, `allow_empty=true` in Julia.

## Domains

A [*Domain*](@ref glossary-tree) is a property every *Leaf* carries, one value of each kind:

| Kind | Attribute | Section | What it says |
|---|---|---|---|
| voltage | `voltage_domain` | `voltage_domains:` | the rail the *Leaf* is on |
| clock | `clock_domain` | `clock_domains:` | the clock the *Leaf* runs at |
| power model | `power_model` | `power_models:` | the power model its power is computed with |

Domains **cut across the tree**: a rail crosses block and component boundaries, one chiplet may
carry several, each spanning several components, and one power model may serve blocks anywhere.
Nesting is a tree; domains are not.

So there are **two ways to say that a node is in a domain**, and both work, the same for every
kind.

### 1. By attribute

Write `voltage_domain:`, `clock_domain:` or `power_model:` on the node. Attributes inherit, so writing it on a
component puts the whole subtree below it in the domain, and writing it again lower down
overrides it for that branch. One domain may be named on any number of nodes, anywhere.

### 2. By membership

Define the domain once, as a *Selection*, in the section of its kind: the author states a rule
instead of visiting nodes.

```text
voltage_domains:
  VC_SOC:
    allow_empty: false      # the default
    matching:               # a list: a node matching any entry is a member
      - path: "SOCKET_0/IOD/**"
        kind: block         # every condition of one entry must hold
        class: cache        # any other key is an attribute condition
      - path: "SOCKET_0/CCD_0/L3_0"
```

Where neither `allow_empty:` nor `matching:` is needed, the list may be written directly under
the domain's name:

```text
voltage_domains:
  VC_SOC:
    - path: "SOCKET_0/IOD/**"
      kind: block
```

### Which wins

| | Layer | What it is |
|---|---|---|
| 1 | **the tree** | the node's *Resolved* domain attribute, such as `voltage_domain`; within the tree, a value on the node beats one inherited from an ancestor |
| 2 | **membership** | the domain definitions whose selection matches the node |

Read as one sentence: **the tree, then membership**, and within the tree, children over
parents. A third layer above both, `assign:`, is a [future feature](future.md).

**Membership fills in what the tree did not say, and never overrules it.** An inherited value
is visible by scrolling up the same block, while a membership rule sits in another section, and
having the distant rule silently beat the near one is the more surprising failure.

A node matched by **two definitions of one domain type, with no attribute to settle it, is an
error** naming the node. Where the tree did say something, there is nothing to settle:
overriding is what the attribute is for.

!!! warning "A disagreement is warned about, not silently resolved"
    When membership would give a node another domain than the tree gives it, `validate_tree`
    warns, naming the node, both answers and which won: once per node and domain type each time
    it runs, and never where the two agree. The reader runs it on every document.

    It is the cost of the order above. Attributes inherit, so a domain attribute written high
    in the tree switches membership off for its whole subtree, and the warning is what keeps
    that from passing unseen. Two ways to turn it off, the caller winning:

    ```text
    vocabulary:
      warn_conflicts: false      # travels with the document
    ```

    ```julia
    load_config("chip.yaml"; warn_conflicts=false)   # overrides the document
    ```

    A query, `voltage_domain(tree, node)`, never warns: it runs on every call and at compile
    once per *Tile*.

### Choosing between them

Neither is more correct. They fail differently:

| | By attribute | By membership |
|---|---|---|
| Reads well when | few nodes, irregular membership | many nodes, regular membership |
| A new chiplet | every new node is touched | picked up by the rule |
| An exception inside an assigned subtree | an override written on each | a narrower pattern |
| Where membership is visible | spread through the tree | in one place |

!!! note "A node above the leaves reports a domain too"
    Attributes inherit, so `voltage_domain: VC_CORE` on a chiplet makes the chiplet itself
    report `VC_CORE`, not only its blocks. A node none of whose ancestors sets the attribute,
    and which no definition selects, reports `nothing`, even where its leaves are each in a
    domain: telling *mixed* from *none* is a [future feature](future.md).

### Every *Leaf* carries every domain

A *Leaf* is a heat source, so it needs a rail, a clock and a power model: **compile refuses a
*Leaf* that lacks any of them**, naming the *Leaf* and what it lacks. A description being built
or read may be incomplete; the check is compile's, where *Leaves* become *Tiles* that draw
power. A part that dissipates nothing, a silicon bridge or a dummy die, is not in the tree: it
belongs to the floorplan, or is the die's own material.

A block with no clock, such as an analog block or a regulator, is put in a clock domain of its
own, declared like any other and given a frequency, usually `0`. The pages call it
`UNCLOCKED`; the name is a convention, not a word the engine knows.

```text
vocabulary:
  clock_domains: [CLK_CORE, UNCLOCKED]
tree:
  - block: LDO
    clock_domain: UNCLOCKED
```

### Properties

A domain's name may carry **properties**, facts about the domain itself rather than about which
*Nodes* are in it: a rail's and a clock's `nominal` value, in V and in Hz, and a power model's
`file`, which holds its parameters. They are written in the domain's body, beside its rule or
alone:

```text
clock_domains:
  CLK_CORE:
    nominal: 2.0e9                     # beside a rule
    matching: [{path: "**/CORE_*"}]
  CLK_MEM: {nominal: 1.6e9}            # alone: the domain reaches its nodes by attribute
power_models:
  cmos_7nm: {file: power_models/cmos_7nm.yaml}
```

- **Properties and membership are independent.** A body with properties and no `matching:`
  defines no membership; `allow_empty:` belongs to a `matching:` rule, so writing it without
  one is refused.
- **A `nominal` value is a finite number above `0`**, or left out where it is unknown;
  anything else is refused, naming the domain and the value.
- **In Julia**, `set_domain_property!(tree, ClockDomain, :CLK_CORE; nominal=2e9)` sets them,
  and `domain_property(tree, ClockDomain, :CLK_CORE, :nominal)` reads one back.
- **Compile carries the nominal values** to the compiled chip, by code, `NaN` where none is
  given: [`nominal`](@ref CalvanaEngine.Compile.nominal)`(chip, ClockDomain)` holds each clock's
  nominal frequency in the order `F` is passed, and the workload measures progress at it.

## Activities

An [*Activity*](@ref glossary-power), such as `COMPUTE`, names an input of the power models: the
values a workload feeds, and the *Leaves* those values drive. This document says which
*Leaves* run which *Activities*; the workload's side is its [*Stream*](@ref glossary-workload),
the values it is given over a run. A *Scenario*, and a caller, write the *Activity*'s name,
never the *Stream*'s.

Unlike a domain, **a *Leaf* may run several *Activities*, or none**, so they are a set, given
two ways.

### By attribute: replace or add

`activity:` takes a list. Like any attribute it inherits, and a node writing its own either
**replaces** what it inherits, with a list, or **adds** to it, with `{add: [...]}`:

```text
tree:
  - cluster: CLUSTER
    activity: [COMPUTE]                   # its leaves run COMPUTE
    contains:
      - {block: CORE_0}                   # inherits: COMPUTE
      - {block: CORE_1, activity: [IO]}   # replaces: IO only
      - {block: CORE_2, activity: {add: [IO]}}   # adds: COMPUTE and IO
```

A single name stands for a list of one: `activity: IO` is `activity: [IO]`. There is no
`remove`: a node running less than it inherits replaces its list.

### By membership: only adds

```text
activities:
  MEMORY: [{path: "/CLUSTER/CORE_0"}]     # CORE_0 runs COMPUTE and MEMORY
```

**Membership only adds**: it never takes away an *Activity* the attribute gives, and a *Leaf*
named by both runs the *Activity* once. Replacing by membership would overrule the tree, which
membership never does.

### A set

- **A name written twice in one list is kept once**, with a warning naming the node: an
  *Activity* run twice is not twice the activity. Twice the switching is said by its values.
- **The order does not matter**: lists are sorted, and written back sorted.
- **A selection's condition on `activity` means "contains"**, and reads the attribute only, as
  every condition does: `{activity: IO}` matches a node whose list, with what it inherits,
  includes `IO`. Membership is not read, so no rule depends on another.

In Julia, `activities(tree, node)` returns what a node runs, both sources together.

Compile records which *Tiles* run each *Activity*,
[`activity_map`](@ref CalvanaEngine.Compile.activity_map)`(chip)`, one column per declared
*Activity* in sorted order, and warns of one declared that no *Leaf* runs. The catalog answers
by name: `tiles(catalog, ActivityName(:COMPUTE))` and `activities(catalog, tile)`.

## Classes

`class` is **not a level**. It is an attribute whose value is a declared `Class`, a tag to select
on. The *Path* stays `socket/chiplet/…/block`, and a *Class* never appears in it.

**The *Kind* is where a node sits; the *Class* is what it is.** In `block: CORE_0` with
`class: core`, `block` is where it sits, `CORE_0` its name, and `core` what it is. A node with no
class matches no condition on one.

## In the chip document

### `vocabulary:`

```text
vocabulary:
  strict: true                                          # default true
  warn_conflicts: true                                  # default true
  kinds: [socket, chiplet, cluster, component, block]   # position is level; this is the default
  voltage_domains: [VC2, VC3]                           # declared names, by type
  clock_domains: [CD1]
  classes: [core, cache]
  power_models: [cmos_7nm]
  activities: [COMPUTE, MEMORY]
```

There is **no `attributes:` key**: the engine owns that namespace.

A *Kind* shares a node's line with its attributes, `class: core` and `block: CORE_0` alike, so
kind names, attribute keys and reserved words may not overlap. That is checked when
`vocabulary:` is read, not at the first node that trips on it, and every clash is reported at
once:

```text
ArgumentError: `vocabulary.kinds`: the kinds are not consistent:
  - `class` is also an attribute; on a node both are written `class: <value>`, so they cannot be told apart
  - `tree` is a reserved structural word; it already means something as a section, a setting or a key
```

### `overrides:`

A flat section, keyed by *Path*, for reaching one node without walking down to it:

```text
overrides:
  /SOCKET_0/CCD_1/CLUSTER_0/CORE_0: {clock_domain: CLK_TEST}
```

It is for *"change the clock of one core for a quick test"* five levels down, and it keeps such
edits in one visible place.

!!! note "`overrides:` is not another layer of precedence"
    It sets an attribute **on the node it names**, which the tree already ranks above
    membership. It is a way to reach a node, not a new rule about who wins. A path naming no
    node is an error saying how far it resolved.

### What writing back normalises

`emit_config` writes the tree in its canonical form (see
[Writing a document back](@ref)):

- **every section is written**, an empty one as `{}` or `[]`;
- **defaults are written out**: both flags, the kinds, every declared name;
- **`overrides:` comes back as `{}`**, its attributes written on the nodes they named;
- **a domain written as a bare list** comes back with `allow_empty:` and `matching:`;
- **only *Own* attributes are written**, sorted by key, so inheritance never turns into
  repetition;
- **children keep the order they were added in**, and domains are sorted by name.

## Worked examples

Every `yaml` block below is a whole chip document, and the package's tests read every one: a
block followed by an `ArgumentError` is one that must fail with it, and every other must read and
write back to an equal description.

### A: two sockets, skipped levels, inheritance, a union, an override

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_SOC, VC_HBM]
  clock_domains: [CLK_CORE, CLK_UNCORE, CLK_MEM]
  classes: [core, cache, phy, memory, uncore]
  power_models: [cmos_7nm, cmos_12nm, sram_7nm]

tree:
  - socket: SOCKET_0
    power_model: cmos_7nm
    contains:
      - chiplet: CCD_0
        clock_domain: CLK_CORE
        contains:
          - component: CORE_CLUSTER_W
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: L3_SLICE_0
                class: cache
                power_model: sram_7nm
          - component: CORE_CLUSTER_E
            contains:
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
      - chiplet: IOD
        clock_domain: CLK_UNCORE
        power_model: cmos_12nm
        contains:
          - block: PHY_WEST
            class: phy
          - block: PHY_EAST
            class: phy
          - component: UNCORE
            contains:
              - block: FABRIC
                class: uncore
      - chiplet: HBM_STACK_0
        class: memory
        voltage_domain: VC_HBM
        clock_domain: CLK_MEM

  - socket: SOCKET_1
    power_model: cmos_7nm
    contains:
      - chiplet: CCD_0
        clock_domain: CLK_CORE
        contains:
          - block: CORE_0
            class: core

voltage_domains:
  VC_CORE:
    matching:
      - path: "**"
        kind: block
        class: core
  VC_SOC:
    matching:
      - path: "SOCKET_0/IOD/**"
        kind: block
      - path: "SOCKET_0/CCD_0/**"
        kind: block
        class: cache

clock_domains:
  CLK_MEM:
    matching:
      - path: "**/HBM_STACK_0"
```

Resolved, 18 nodes:

```text
/SOCKET_0                                  socket     V=-        C=-           pm=cmos_7nm   class=-
/SOCKET_0/CCD_0                            chiplet    V=-        C=CLK_CORE    pm=cmos_7nm   class=-
/SOCKET_0/CCD_0/CORE_CLUSTER_W             component  V=-        C=CLK_CORE    pm=cmos_7nm   class=-
/SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_0      block      V=VC_CORE  C=CLK_CORE    pm=cmos_7nm   class=core
/SOCKET_0/CCD_0/CORE_CLUSTER_W/CORE_1      block      V=VC_CORE  C=CLK_CORE    pm=cmos_7nm   class=core
/SOCKET_0/CCD_0/CORE_CLUSTER_W/L3_SLICE_0  block      V=VC_SOC   C=CLK_CORE    pm=sram_7nm   class=cache
/SOCKET_0/CCD_0/CORE_CLUSTER_E             component  V=-        C=CLK_CORE    pm=cmos_7nm   class=-
/SOCKET_0/CCD_0/CORE_CLUSTER_E/CORE_2      block      V=VC_CORE  C=CLK_CORE    pm=cmos_7nm   class=core
/SOCKET_0/CCD_0/CORE_CLUSTER_E/CORE_3      block      V=VC_CORE  C=CLK_CORE    pm=cmos_7nm   class=core
/SOCKET_0/IOD                              chiplet    V=-        C=CLK_UNCORE  pm=cmos_12nm  class=-
/SOCKET_0/IOD/PHY_WEST                     block      V=VC_SOC   C=CLK_UNCORE  pm=cmos_12nm  class=phy
/SOCKET_0/IOD/PHY_EAST                     block      V=VC_SOC   C=CLK_UNCORE  pm=cmos_12nm  class=phy
/SOCKET_0/IOD/UNCORE                       component  V=-        C=CLK_UNCORE  pm=cmos_12nm  class=-
/SOCKET_0/IOD/UNCORE/FABRIC                block      V=VC_SOC   C=CLK_UNCORE  pm=cmos_12nm  class=uncore
/SOCKET_0/HBM_STACK_0                      chiplet    V=VC_HBM   C=CLK_MEM     pm=cmos_7nm   class=memory
/SOCKET_1                                  socket     V=-        C=-           pm=cmos_7nm   class=-
/SOCKET_1/CCD_0                            chiplet    V=-        C=CLK_CORE    pm=cmos_7nm   class=-
/SOCKET_1/CCD_0/CORE_0                     block      V=VC_CORE  C=CLK_CORE    pm=cmos_7nm   class=core
```

To read off it: `VC_CORE` spans **both sockets**; `VC_SOC` spans **two chiplets**; `power_model`
reaches every *Leaf* from the socket but `L3_SLICE_0`, which overrides it; `HBM_STACK_0` is a
chiplet with no children, so a *Leaf*, and its own `voltage_domain` beats every membership rule.

### B: repetition, and the cost of writing it out

This is the whole document. It describes one socket with four identical chiplets, and it is here
to be *counted* rather than read.

| | Count | From |
|---|---|---|
| chiplets | 4 | `CCD_0` … `CCD_3` |
| clusters | 8 | 2 in each chiplet |
| blocks | **40** | 4 cores and 1 L3 per cluster, 8 clusters |
| nodes | **53** | 1 socket, 4 chiplets, 8 clusters, 40 blocks |

**108 of its lines are four copies of one 27-line unit**, which differ only in `CCD_0`,
`CCD_1`, `CCD_2` and `CCD_3`. Doubling the chiplets doubles the document; the two domain rules
at the bottom do not change. Selection scales, because it states a rule. The tree does not,
because a subtree cannot be written once and placed several times: the floorplan can, with
*Templates*, and the tree cannot (see [Future features](future.md)).

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_L3]
  clock_domains: [CLK_CORE]
  classes: [core, cache]
  power_models: [cmos_5nm]

tree:
  - socket: SOCKET_0
    power_model: cmos_5nm
    contains:
      - chiplet: CCD_0
        clock_domain: CLK_CORE
        contains:
          - cluster: CLUSTER_0
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_0
                class: cache
          - cluster: CLUSTER_1
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_1
                class: cache
      - chiplet: CCD_1
        clock_domain: CLK_CORE
        contains:
          - cluster: CLUSTER_0
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_0
                class: cache
          - cluster: CLUSTER_1
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_1
                class: cache
      - chiplet: CCD_2
        clock_domain: CLK_CORE
        contains:
          - cluster: CLUSTER_0
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_0
                class: cache
          - cluster: CLUSTER_1
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_1
                class: cache
      - chiplet: CCD_3
        clock_domain: CLK_CORE
        contains:
          - cluster: CLUSTER_0
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_0
                class: cache
          - cluster: CLUSTER_1
            contains:
              - block: CORE_0
                class: core
              - block: CORE_1
                class: core
              - block: CORE_2
                class: core
              - block: CORE_3
                class: core
              - block: L3_1
                class: cache

voltage_domains:
  VC_CORE:
    matching:
      - path: "SOCKET_0/**"
        kind: block
        class: core
  VC_L3:
    matching:
      - path: "SOCKET_0/**"
        kind: block
        class: cache
```

### C: non-strict, and minimal

Nothing is declared: no kinds, no names. Each name is declared where it is first used and warned
about once: ``registering undeclared Class `:core` (non-strict vocabulary)``, then `:VC_MAIN`,
then `:VC_SPARE`.

```yaml
vocabulary:
  strict: false

tree:
  - socket: S0
    contains:
      - block: BLK_0
        class: core
      - block: BLK_1
        class: core

voltage_domains:
  VC_MAIN:
    matching:
      - path: "S0/**"
        kind: block
  VC_SPARE:
    allow_empty: true
    matching:
      - path: "S0/FUTURE/**"
```

`BLK_0` and `BLK_1` skip `chiplet`, `cluster` and `component`. `VC_SPARE` matches nothing, and
says so.

### D: the mistake the design exists to catch

Two membership rules claiming one node:

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_A, VC_B]
  classes: [core]
tree:
  - socket: S0
    contains:
      - block: CORE_0
        class: core
voltage_domains:
  VC_A:
    matching:
      - path: "S0/**"
        kind: block
  VC_B:
    matching:
      - path: "**"
        class: core
```

```text
ArgumentError: `/S0/CORE_0` is claimed by 2 VoltageDomain selections (`:VC_A` by `S0/** where kind == block`, `:VC_B` by `** where class == :core`); a node belongs to at most one. Narrow a selection, or set the `voltage_domain` attribute on the node to override.
```

### E: the same domains across the tree, with no membership at all

Domains do **not** need selections. Example A's `VC_CORE` and `VC_SOC`, written as attributes
alone:

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_SOC]
tree:
  - socket: SOCKET_0
    contains:
      - chiplet: CCD_0
        contains:
          - block: CORE_0
            voltage_domain: VC_CORE
          - block: CORE_1
            voltage_domain: VC_CORE
          - block: L3_SLICE_0
            voltage_domain: VC_SOC
      - chiplet: IOD
        voltage_domain: VC_SOC
        contains:
          - block: PHY_WEST
          - block: PHY_EAST
  - socket: SOCKET_1
    contains:
      - chiplet: CCD_0
        contains:
          - block: CORE_0
            voltage_domain: VC_CORE
```

Resolved:

```text
/SOCKET_0                   V=-
/SOCKET_0/CCD_0             V=-
/SOCKET_0/CCD_0/CORE_0      V=VC_CORE
/SOCKET_0/CCD_0/CORE_1      V=VC_CORE
/SOCKET_0/CCD_0/L3_SLICE_0  V=VC_SOC
/SOCKET_0/IOD               V=VC_SOC    <- the chiplet itself, by carrying the attribute
/SOCKET_0/IOD/PHY_WEST      V=VC_SOC
/SOCKET_0/IOD/PHY_EAST      V=VC_SOC
/SOCKET_1                   V=-
/SOCKET_1/CCD_0             V=-
/SOCKET_1/CCD_0/CORE_0      V=VC_CORE
```

`VC_CORE` is named three times across two sockets. One name may appear as often as needed, which
is why a domain that cuts across the tree does **not** force a selection.

### F: both ways at once, an exception, and an override

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_SOC]
  clock_domains: [CLK_MAIN, CLK_TEST]
  classes: [core, cache]
tree:
  - socket: SOCKET_0
    clock_domain: CLK_MAIN
    contains:
      - chiplet: CCD_0
        voltage_domain: VC_CORE
        contains:
          - block: CORE_0
            class: core
          - block: CORE_1
            class: core
          - block: L3_SLICE_0
            class: cache
            voltage_domain: VC_SOC
      - chiplet: IOD
        contains:
          - block: PHY_WEST
            class: cache
voltage_domains:
  VC_SOC:
    matching:
      - path: "SOCKET_0/IOD/**"
        kind: block
overrides:
  /SOCKET_0/CCD_0/CORE_1: {clock_domain: CLK_TEST}
```

Resolved:

```text
/SOCKET_0                   V=-        C=CLK_MAIN
/SOCKET_0/CCD_0             V=VC_CORE  C=CLK_MAIN   <- the attribute on the chiplet
/SOCKET_0/CCD_0/CORE_0      V=VC_CORE  C=CLK_MAIN   <- both inherited
/SOCKET_0/CCD_0/CORE_1      V=VC_CORE  C=CLK_TEST   <- the override reached it
/SOCKET_0/CCD_0/L3_SLICE_0  V=VC_SOC   C=CLK_MAIN   <- the exception, overriding its ancestor
/SOCKET_0/IOD               V=-        C=CLK_MAIN   <- no attribute, and the rule wants blocks
/SOCKET_0/IOD/PHY_WEST      V=VC_SOC   C=CLK_MAIN   <- by membership
```

Three things at once. The attribute on `CCD_0` covers everything under it, the cache that
belongs on another rail included, so the exception is written on the cache itself. `PHY_WEST`
has no attribute anywhere above it, so membership fills it in. And `CORE_1`'s clock is changed
from `overrides:` without touching the tree: an attribute on the node, it beats what it
inherits.

## What fails, and what it says

Everything fails when the tree is built, naming the *Path*: never when it is used.

| Situation | The message names |
|---|---|
| an undeclared name, strict vocabulary | its type, the name, and every declared name |
| an unknown attribute key | the key, every key the engine defines, and that keys are not declarable |
| an attribute value of the wrong type | the key, the expected type and the type given |
| an attribute value that is not a plain name | the key, and that a name is expected |
| an unknown kind | the kind, every declared kind, and that a class is not a kind |
| a kind clashing with an attribute or a reserved word, or listed twice | each clash, all at once, when `vocabulary:` is read |
| nesting out of order | both kinds, both levels, and the parent's *Path* |
| a name used twice among siblings | the parent's *Path* and the name |
| a name holding `/`, `*`, `?`, `[` or `]`, or empty | the name and the characters refused |
| a *Path* that resolves nowhere | the missing segment, how far it resolved, and the children there |
| an attribute set nowhere between the node and the *Root* | the node's *Path* and the key |
| a *Selection* matching nothing | the selection with its conditions, and how to allow it |
| a node claimed by two membership rules | the node's *Path*, both domains with their *Selections*, and both remedies |
| a tree entry with no kind key, or two | how many were found, and the declared kinds |
| a domain entry with no `path:` | the domain being defined |
| an unknown section, or an unknown key in `vocabulary:` or a domain | the keys refused and the keys there are |
| an `overrides:` path naming no node | that it was an override, and how far it resolved |

And one **warning**, not an error: membership disagreeing with an attribute. It names the node,
both answers, which won, and how to silence it.

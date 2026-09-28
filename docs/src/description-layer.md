# The description layer

This page is the reference for the **logical tree**: what a chip description contains, what
every rule is, and what fails. Everything here describes behaviour that exists in the code —
where something is not implemented it says so explicitly.

A chip is described by three independent structures. This page covers the first.

| Structure | What it is | Status |
|---|---|---|
| **Logical tree** | how the design is *organised*: names, nesting, attributes, domains | this page |
| **Floorplan** | where things physically *are*: `block path → area`, per layer | not implemented |
| **Physical stack** | how silicon is *layered*: materials, layer order, vertical links | not implemented |

The tree holds **no geometry and no index**. Nothing in it is numbered; integers are assigned
later, by compile. This is the layer rule the whole package is built around: *the runtime never
learns a name, the description never learns an index.*

## Words this page uses precisely

One word, one concept. Where a word has an obvious near-neighbour that it does **not** mean,
the third column says so — those are the confusions worth naming.

| Word | Means | Not |
|---|---|---|
| **kind** | a node's structural level — `socket`, `chiplet`, `block` | a Julia type, and not a typed-symbol type; both of those are *types* |
| **tree kind** | a kind that nests — anything in `tree_kinds:` | a package kind |
| **package kind** | a kind in the physical stack — `heatsink`, `lid` | a tree kind |
| **closed** | a kind that forbids children, in every description | a leaf, which is a *node* that happens to have none |
| **class** | what a node *is* — `core`, `cache`, `phy` | where it sits, which is its kind |
| **symbol** | a declared name wrapped in the type saying what it is | a bare Julia `Symbol` |
| **attribute** | one of the engine's fixed keys on a node | anything a description can declare |
| **own** / **resolved** | set on this node / inherited from the nearest ancestor that set it | interchangeable — `own_attributes` and `resolved_attribute` are different questions |
| **domain** | a voltage or clock rail | any cross-cutting set; the general idea is a *membership set* |
| **membership set** | a set defined by selection, with per-node override and a precedence rule | a domain, which is one instance of it |
| **selection** | a path pattern plus predicates | the nodes it returns, which are its *members* |
| **node** | one entry in the tree | a leaf, a block, or a tile |
| **stack** | the chip's layers, what each is made of, and what each rests on | the floorplan, which says what each layer covers in the plane |
| **layer** | one slab of the stack: one material, one thickness, resting on another layer or a datum | a kind; a layer's name is a value, joined to the floorplan's layer of the same name |
| **datum** | a layer whose bottom is at elevation `0`, resting on nothing | the stack's bottom layer, which may be hung below a datum |
| **elevation** | the height of a layer's bottom face, found from what it rests on | a field anyone writes; it is always derived |
| **material** | the thermal properties a layer or an interface is made of: conductivity, density, specific heat | a layer, which is a slab of a material |
| **interface** | a thin film on a layer's face, such as a thermal paste, added to that face's contacts | a layer: it has no height and no tiles of its own |

A new noun in the codebase belongs in this table in the same change that introduces it. If the
right word is already taken, that is a signal the concept needs a different name — not that the
word needs a second meaning.

## Two ways in, one representation

The in-memory tree is canonical. The YAML file is a front-end that compiles down to it.

Anything expressible in a file is expressible programmatically and the other way round. There
are no parser-only features and no format-only defaults — if the file could say something the
API cannot, the file would have become a second semantics to keep in step.

```julia
tree = load_config("chip.yaml")               # from a file
write("expanded.yaml", emit_config(tree))     # back out again, canonically
```

### The API surface

**Two names are exported**, because `export` is a SemVer promise and the promise should be
small: `ChipTree`, the thing you get, and `load_config`, how you get one.

Everything else is `public` — documented and supported, but reached by qualifying it:

```julia
using CalvanaEngine                              # ChipTree, load_config

CalvanaEngine.voltage_domain(tree, "SOCKET_0/CCD_0/CORE_0")
using CalvanaEngine.Tree: select, attribute    # the query surface, by name
```

Names generic enough to collide in a caller's namespace — `select`, `attribute`, `path`,
`nodes` — are deliberately on the far side of that line. `select` in particular is exported by
DataFrames.

## The tree

### Nodes

A node has a **name**, a **kind**, **attributes**, and **children in authored order**. The root
is implicit and unnamed; sockets and package kinds are its children.

### Kinds and canonical order

A node's kind is its structural position — *where it sits*. Kinds are **declared per project**,
as an ordered list, and **position in that list is the level**:

```text
vocabulary:
  tree_kinds: [socket, chiplet, cluster, component, block]
  package_kinds: [heatsink, tim, lid, substrate]
```

Both lists have a default, so a description with no opinion about levels declares neither:

| List | Default | Level |
|---|---|---|
| `tree_kinds` | `socket`, `chiplet`, `cluster`, `component`, `block` | 1, 2, 3, 4, 5 — its position |
| `package_kinds` | `heatsink`, `tim`, `lid`, `substrate` | all 1, and **closed** |

**The rule: a child's level must be strictly greater than its parent's.** That single rule is
what "kinds appear in canonical order, and any may be absent" means:

- `socket → chiplet → component → block` — legal.
- `socket → chiplet → block` — a skipped level, legal.
- `socket → block` — two skipped levels, legal.
- `block → component` — reversed, **rejected**.
- `chiplet → chiplet` — repeated, **rejected**.

Because levels may be skipped, **adding a level costs nothing to descriptions that ignore it**.
That is why `cluster` sits in the default list: a file that never writes `cluster:` behaves
exactly as if it were absent.

A **closed** kind may not have children at all. The package kinds are closed: they carry
geometry and no power model, and nothing nests inside them.

!!! note "Package kinds sit at level 1, beside a socket"
    A heatsink is thermally *over* a socket but does not logically *contain* one, so it hangs
    off the root as a sibling. Renaming or reordering them is an edit to `package_kinds:` and
    nothing else.

### A leaf is a block

Users never say "tile". A **block** is a named design entity — a core, an HBM stack, a cache
bank. A *tile* is a thermal node in the compiled network, is internal, and does not appear in
this layer at all. The default is one block to one tile.

### Names and paths

Names must be **unique among siblings**. They need not be globally unique: `CCD_0` under two
different sockets is two different nodes, and the path disambiguates them.

A path is a `/`-separated list of names.

- **Absolute** — leading `/`. Resolves from the root, wherever it is resolved against.
- **Relative** — no leading `/`. Resolves from the node it is given.

Resolving a relative path against the tree resolves it from the root, so `SOCKET_0/CCD_0` reads
the way it looks.

Relative paths matter because a later milestone places floorplan fragments at a tree node:
a fragment is authored once and placed several times, so the paths inside it cannot name an
ancestor.

```julia
resolve_node(tree, "SOCKET_0/CCD_0")        # from the root
resolve_node(tree, "/SOCKET_0/CCD_0")       # identical
resolve_node(chiplet, "CLUSTER_0/CORE_0")   # relative to that chiplet
resolve_node(chiplet, "/SOCKET_0/IOD")      # absolute: ignores `chiplet`
```

!!! note "Repeating a name is not instancing"
    Two nodes called `CCD_0` under different parents are two independent nodes that happen to
    share a name. Nothing is shared and nothing is authored once. Authoring a subtree once and
    placing it several times is **not implemented and not yet specified**.

## Vocabulary

Every named entity is a `Symbol` carried inside a type naming its kind — `VoltageDomain`,
`ClockDomain`, `Class`. Two mechanisms with one job each:

- the **type** enforces the kind: a field typed `::VoltageDomain` cannot receive a clock domain;
- the **vocabulary** enforces existence: a symbol must be declared before it is used.

The type is per *kind*, never per instance. `:VC2` and `:VC3` are values of `VoltageDomain`,
not types of their own.

What a description declares is **symbols** and **kinds**. It does not declare attribute *keys*
— see below.

### Strict and non-strict

**Strict is the default.** An undeclared symbol is rejected where it is used, with a message
naming the kind, the symbol, and what *is* declared.

**Non-strict** registers the symbol instead and warns — **once per symbol registered**, never
again for that symbol. Without the warning a typo (`VC_2` for `VC2`) silently creates a second
domain and produces a plausible wrong answer, which is the exact failure the strictness exists
to prevent.

## Attributes

An attribute is a key and a value set on a node.

### The engine owns the attribute namespace

Attribute keys are **not declarable**. The engine defines them, with the type each value takes:

| Key | Value type | Meaning |
|---|---|---|
| `voltage_domain` | `VoltageDomain` | the rail this node is on |
| `clock_domain` | `ClockDomain` | the clock this node is on |
| `class` | `Class` | what the node is: core, cache, phy |
| `power_model` | `PowerModel` | the power model to evaluate the node with |
| `subdivision` | `Subdivision` | the scheme compile discretizes the node by |

This is what lets a short description declare nothing, and what makes a misspelled key an
**error** rather than a silently ignored line — `powr_model` is rejected, naming every key that
does exist. It also tells the parser how to read a *value*: a bare `VC2` becomes
`VoltageDomain(:VC2)` because the table says so, without the file having to say it.

A strategy that needs its own configuration is engine code, and is configured through a channel
that is not this file. One document does not have to carry everything.

#### Every value is a declared name

There are no bare scalars in that table — no `Symbol`, no `Int`. **Every attribute value is a
symbol the description declares**, in the `vocabulary:` list matching its type:

```text
vocabulary:
  voltage_domains: [VC2, VC3]
  clock_domains: [CD1]
  classes: [core, cache]
  power_models: [cmos_7nm, sram_7nm]
  subdivisions: [grid_2x2]
```

That uniformity is where `strict` gets its reach. A key whose value were a plain `Symbol` or
`Int` would be the one place a typo could pass unnoticed:

```text
power_model: cmsos      # rejected: undeclared PowerModel `:cmsos`
subdivision: grid_2x3   # rejected: undeclared Subdivision `:grid_2x3`
```

!!! note "A subdivision is a name, not a count"
    `subdivision: 4` is not expressible; `subdivision: grid_2x2` is. How many cells the scheme
    makes, and in which direction, belongs to the scheme — written once where it is declared
    rather than on every node that wants it. This is also how a value that would otherwise need
    to nest (`{strategy: grid, nx: 2}`) is expressed without the format growing nested values.

### Inheritance

**Every attribute inherits.** Resolving an attribute at a node walks up the tree and takes the
nearest ancestor that sets it; a value set on the node itself overrides. This is what makes the
tree earn its keep — a handful of nodes describing many blocks.

- `resolved_attribute(node, key)` — resolved value, throwing if set nowhere on the path to the root.
- `resolved_attribute(node, key, default)` — resolved value or `default`.
- `own_attributes(node)` — only what is set *directly* on the node.

Only own attributes are emitted, so a round-trip never flattens inheritance into repetition.

## Selection

A selection names a set of nodes without listing them.

### Path patterns

| Pattern | Matches |
|---|---|
| `SOCKET_0/CCD_0` | exactly that path |
| `SOCKET_0/*` | exactly one more segment — `SOCKET_0/CCD_0`, not `SOCKET_0/CCD_0/CORE_0` |
| `SOCKET_0/**` | **zero or more** segments — including `SOCKET_0` itself |
| `**` | every node in the tree |
| `**/HBM_STACK_0` | any node named `HBM_STACK_0`, at any depth |
| `SOCKET_0/*/CLUSTER_1` | `*` in the middle: any single intermediate segment |
| `CCD_0/CORE_*` | one segment, by a glob **inside** the name |
| `CCD_0/PHY_?` | one segment, `?` standing for exactly one character |
| `CCD_0/L[123]` | one segment, with a character class; `[!0-9]` negates |

A pattern is always matched against a node's full path from the root, so a leading `/` makes no
difference.

#### The convention, and where it deviates

Patterns follow `globstar` — the convention `.gitignore`, Ant and `shopt -s globstar` share.
Two places where this format is deliberately not the shell:

| | Here | A shell |
|---|---|---|
| `A/**` | includes `A` itself | usually only what is *inside* `A` |
| a bare `*` segment | never matches an empty name | can |

The first is what makes "this subtree" one pattern rather than two. The second is not really a
choice: a node name cannot be empty, so there is nothing for it to match. Inside a segment the
shell rule holds — `CORE_*` does match a node named `CORE_`.

Anything else that is not a glob is a literal, including regex metacharacters: `B.C` matches the
node named `B.C` and nothing else. An unclosed `[` is an **error** naming the pattern, not a node
named `CORE_[0-9`.

!!! warning "`**` matches zero segments, so it includes the anchor"
    `SOCKET_0/**` matches `SOCKET_0` itself as well as everything beneath it. Add `kind: block`
    when you mean only the leaves.

#### `*` against `**`, exhaustively

`*` consumes **exactly one** segment. `**` consumes **zero or more**. Every difference between
them follows from that one sentence, but the consequences are easy to get wrong, so here is the
full truth table against a tree containing `A`, `A/B`, `A/B/C`, `A/B/X/C`, `A/C`, `A/B/C/D`
and `Z`:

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

Read the rows that differ:

- **`A` vs `A/*` vs `A/**`.** `A` is only `A`. `A/*` is only the children of `A` — not `A`, and
  not the grandchildren. `A/**` is `A` *and every descendant*. If you write `A/**` meaning "the
  blocks under A", you also get `A` itself and every intermediate node; that is what `kind:`
  is for.
- **`A/*/C` vs `A/**/C`.** Both match `A/B/C`. Only `A/**/C` also matches `A/C` (zero segments
  between) and `A/B/X/C` (two). So `*` pins the depth and `**` does not.
- **`A/*/*` vs `A/**`.** `A/*/*` is exactly the grandchildren. `A/**` is everything at any
  depth including `A`. Use `*` when depth is part of what you mean.
- **`**` matches everything**, including the implicit root — harmless, because the root is
  never a result.

The rule of thumb: **`**` for "anywhere below here", `*` when the depth matters.**

### Predicates

A selection is a path pattern **plus** predicates that must *all* hold:

- `kind` — the node's structural kind.
- attribute equality — the node's **resolved** (inherited) attribute equals a value.

In a file, an entry's `path` and `kind` are the structural keys and **any other key is an
attribute filter** — symmetric with a node, where any key that is not the kind or `contains` is
an attribute.

Selections combine with union (`|`). Difference and intersection are deliberately absent:
nothing needs them yet, and the representation composes, so adding them later is one more type
rather than a rewrite.

### Matching nothing is an error

A selection that matches no nodes throws. A zero-match selection is almost always a typo, and a
silently empty domain is the same failure the strict vocabulary exists to prevent. The escape
hatch is explicit: `allow_empty: true` in the file, `allow_empty=true` in the API.

## Domains

Voltage and clock domains **cut across the hierarchy**. Power rails and clocks cross block and
component boundaries routinely, and a chiplet may host several domains that each span several
components. Containment nests; domains do not.

There are therefore **two ways to say that a node is in a domain**, and both are supported.

### 1. By attribute

Write `voltage_domain:` or `clock_domain:` on the node. Because attributes inherit, writing it
on a component assigns the whole subtree below it; writing it again deeper overrides for that
branch.

The same domain symbol may be used **any number of times, anywhere in the tree**. There is no
rule limiting a domain to one mention.

### 2. By membership

Define the domain once as a selection. The architect states a rule instead of visiting nodes.

### Precedence: three layers, highest wins

| | Layer | What it is |
|---|---|---|
| 1 | **`assign`** | a rule patching nodes from outside the tree — **not implemented**, so it never contributes today |
| 2 | **the tree** | the node's resolved `voltage_domain` / `clock_domain` attribute; *within* the tree, a value written on the node beats one inherited from an ancestor |
| 3 | **membership** | the domain definitions whose selection matches the node |

Read as one sentence: **`assign`, then the tree, then membership** — and inside the tree,
children over parent.

**Membership's job is to fill in what the tree did not say.** It never overrules it. The reason
is legibility: an inherited value is visible by scrolling up in the same block, while a
membership rule lives in a different section of the file, and having the remote thing silently
beat the local one is the more surprising failure.

A node matched by **two definitions of the same kind, with no attribute to settle it, is an
error**, named by path. When the tree *did* say something, that ambiguity is resolved rather
than raised — overriding is exactly what the attribute is for.

!!! warning "Disagreement is warned about, not silently resolved"
    When membership would have produced a different answer from the one the tree gives, a
    warning names both sides and says which won — **once per node and domain kind**, and never
    when the two agree.

    This is the accepted cost of the ordering. Because inheritance is blanket-on, writing a
    domain attribute high in the tree disables membership for that whole subtree; the warning
    is what stops that being silent.

    Two ways to turn it off, and the caller wins:

    ```text
    vocabulary:
      warn_conflicts: false      # travels with the document
    ```

    ```julia
    load_config("chip.yaml"; warn_conflicts=false)   # overrides the document, either way
    ```

    ⚠️ **Implementation consequence.** While the warning is on, resolution cannot short-circuit:
    membership must be evaluated even when the tree already answered, so the two can be
    compared. That is one pass over the domain definitions per node, on a layer that runs once
    at load.

### Choosing between them

Neither is more correct. They fail differently:

| | By attribute | By membership |
|---|---|---|
| Reads well when | few nodes, irregular membership | many nodes, regular membership |
| Adding a new chiplet | you must touch every new node | picked up automatically |
| Exceptions inside an assigned subtree | needs a counter-override on each | narrow the pattern |
| Where membership is visible | spread through the tree | gathered in one place |

!!! warning "A non-leaf carrying the attribute joins the domain too — and this is unresolved"
    Because attributes inherit, writing `voltage_domain: VC_CORE` on a chiplet makes the
    *chiplet node itself* report that domain, not only its blocks. Consumers must currently
    filter membership to the nodes they care about.

    Whether that is a bug depends on a question that is **open**: does an interior node — a
    chiplet, a component, a cluster — meaningfully *have* a voltage domain?

    - Where the interior node resolves to exactly one domain, reporting it is arguably right
      and useful: "what rail is this cluster on" is a real question.
    - The problem case is an interior node whose domain is **undefined** — its leaves are
      individually assigned, or some are overridden, so no single answer exists. Today that
      node simply reports `nothing`, which is indistinguishable from "not in any domain".

    The distinction that is missing is *undefined* versus *absent*. Nothing depends on it yet
    because nothing consumes membership, but compile will, and the answer changes what compile
    is allowed to assume.

!!! note "Assigning arbitrary attributes by selection is not implemented"
    Selections currently drive domain membership only. "Give `power_model: cmos_7nm` to every
    node with `class: core`" cannot be written today. That is the `assign:` layer, and it is
    what layer 1 of the precedence table is reserved for.

## Classes

`class` is **not a level**. It is an ordinary attribute whose value is a declared `Class`
symbol, used as a tag to query on. The path stays `socket/chiplet/…/block`; `class` never
appears in it.

🔑 **`kind` is where a node sits; `class` is what it is.** In `block: CORE_0` with `class: core`,
`block` is where it sits, `CORE_0` is its name, and `core` is what it is.

It is **optional**. A node without a class simply does not match class-based selections.

The only attribute keys the engine privileges in *resolution* are `voltage_domain` and
`clock_domain`. What is special about `class` is only that its values are declared, so that a
typo'd `cor` is caught the way a typo'd domain is.

## The config format

### Document structure

```text
vocabulary:        declarations — symbols and the kind order
package:           the package kinds, in stack order
tree:              the logical hierarchy, nested
overrides:         path-keyed attribute edits
voltage_domains:   membership rules, by domain name
clock_domains:     membership rules, by domain name
```

A top-level key that is not one of these is an **error** naming the six. So is an unknown key
inside `vocabulary:` or inside a domain body. A section quietly skipped because it was
misspelled — or because it was renamed under the author's feet — is the worst outcome
available.

### How the keywords were chosen

🔑 **The rule, not the word, is the decision.** Two axes: **position** says what a key governs,
**word class** says whether it is data.

> **Nouns name things. Anything that is not a thing is not a noun.**

| Class | Word class | Reads as | Examples |
|---|---|---|---|
| **Section** | noun — plural iff it holds independently named things | a heading | `vocabulary:` `tree:` `package:` `overrides:` `voltage_domains:` |
| **Kind** — what a node *is* structurally | singular noun | a label | `socket:` `chiplet:` `block:` `substrate:` |
| **Attribute** — what a node *has* | singular noun | a label | `class:` `power_model:` |
| **Structure** — how nodes *relate* | **verb** | an action | `contains:` |
| **Reference** — where something comes *from* | **preposition** | a pointer | `from:` (reserved, not implemented) |
| **Filter** — which nodes are *meant* | **participle** | an operation | `matching:` |
| **Flag** — a permission or state | **adjective, or `allow_`** | a predicate | `strict:` `allow_empty:` |

Every line of a node reads straight through as a sentence:

```text
- chiplet: CCD_0        # "chiplet: CCD_0"   noun, labels this thing
  class: compute        # "class: compute"   noun, labels this thing
  contains:             # "contains: ..."    verb, points down
    - block: CORE_0
```

`contains:` matches the internal predicate `can_contain(parent, child)`, so the error message
writes itself: *a block cannot contain a component*.

### `vocabulary`

```text
vocabulary:
  strict: true                                        # default true
  warn_conflicts: true                                # default true
  tree_kinds: [socket, chiplet, cluster, component, block] # position = level
  package_kinds: [heatsink, tim, lid, substrate]      # closed, level 1
  voltage_domains: [VC2, VC3]                         # declared symbols
  clock_domains: [CD1]
  classes: [core, cache]
  power_models: [cmos_7nm]
  subdivisions: [grid_2x2]
```

There is **no `attributes:` key** — the engine owns that namespace.

### `package` and `tree`

The two sections hold the same kind of node and use the same machinery. What separates them is
that a **vertical stack** and a **horizontal containment hierarchy** stop sharing one list:

```text
package:                 # vertical: the stack, top to bottom
  - heatsink: HS_MAIN
  - tim: TIM_TOP
  - lid: LID
  - substrate: PKG_SUB

tree:                    # horizontal: the logical hierarchy
  - socket: SOCKET_0
```

A package kind written in `tree:` is rejected, and a tree kind written in `package:` is
rejected — each with a message saying where it belongs.

A node is written `<kind>: <name>`. Every other key on the node is an **attribute**, except
`contains:`, which holds its sub-nodes as a list.

```text
- socket: SOCKET_0        # <kind>: <name>
  power_model: cmos_7nm   # an attribute
  contains:               # the one structural key
    - chiplet: CCD_0
```

An entry with no kind key, or with two, is rejected.

!!! note "`contains:` is the only way to nest"
    It exists because a node carries both attributes and sub-nodes, and a YAML mapping cannot
    also be a sequence. This is not a YAML tax — JSON has the identical limitation.

### `overrides`

A flat, path-keyed section for reaching one node without navigating to it:

```text
overrides:
  /SOCKET_0/CCD_1/CLUSTER_0/CORE_0: {clock_domain: CLK_TEST}
```

The motivating case is *"change the clock domain of one component for a quick test"* at depth
five. It also gathers such edits in one visible place instead of burying them in the tree.

!!! note "`overrides:` is not a fourth precedence layer"
    It writes a **direct attribute on the node it names** — which the tree layer already ranks
    above membership. It is syntax for reaching a node, not a new rule about who wins.

    Consequently emission **expands it back onto the nodes** and never writes an `overrides:`
    section. A path naming no node is an error reporting how far it resolved.

### `voltage_domains` and `clock_domains`

```text
voltage_domains:
  VC_SOC:
    allow_empty: false      # optional, default false
    matching:               # a LIST; entries are UNIONed (OR)
      - path: "SOCKET_0/IOD/**"
        kind: block         # optional structural filter
        class: cache        # any other key is an attribute filter, on resolved values
      - path: "SOCKET_0/CCD_0/L3_0"
```

Within one entry all conditions must hold (AND). Across entries, any (OR).

When neither `allow_empty` nor `matching` is needed, the list may be given directly:

```text
voltage_domains:
  VC_SOC:
    - path: "SOCKET_0/IOD/**"
      kind: block
```

Both forms parse; the emitter always writes the long one.

### Reserved words, and what happens when a name clashes

On a node, these keys are **not** attributes:

| Reserved | Why |
|---|---|
| every **kind** name the project declares | one of them, with a value, *is* the node |
| `contains` | the node's sub-nodes |

Kinds and attributes are both singular nouns and are deliberately indistinguishable on a node
line — that is correct, since both label the node and decorating one of them would be worse.
The cost is that **the two namespaces must not overlap**.

!!! note "The vocabulary is checked against itself, at declaration"
    Kind names, attribute keys and reserved structural words must be **pairwise disjoint**, and
    this is checked when `vocabulary:` is read — not at the first node that happens to use the
    clashing name. Declaring `tree_kinds: [socket, class]` gives:

    ```text
    ArgumentError: the kind vocabulary is not consistent:
      - kind `class` (in `tree_kinds`) is also the attribute `class` — on a node both are
        written `class: <value>`, so they cannot be told apart
    ```

    Every clash in the list is collected and reported together, so three mistakes are fixed in
    one pass rather than three. Reserved words (`contains`, `tree`, `matching`, `root`, …) and
    duplicates within or across the two lists are caught the same way.

    This matters more now that the author picks *both* name lists and can collide them
    directly.

### Quoting

Names that YAML would misread as something else are quoted on emit — a domain called `NO` is
written `"NO"` so it does not come back as `false`.

### What emission preserves, and what it destroys

`emit_config` produces the **canonical, fully expanded form of the tree**, not your file back.
The round-trip guarantee is about the tree: parse → emit → parse yields an *equal tree*, never
an equal document.

⚠️ **One exception, at the root only.** Package kinds are written to `package:` and everything
else to `tree:`, and the two sections cannot interleave. A root whose children alternate
between them — a socket, then a lid, then another socket — comes back with the package nodes
first, and the round-tripped tree is *not* equal to the original. Below the root, and for any
root whose children do not interleave, order is preserved.

!!! danger "Emission is a data tool, not a way to save your work"
    YAML comments are read and discarded. A file annotated
    `# do not merge with VC_CORE without checking the 2026-08 power budget` comes back out of
    `emit_config` with that line **gone, and with no warning**. A chip description is exactly
    the kind of document people annotate, so this matters more here than it would elsewhere.

    There is deliberately no `save_config`: a name that promises "save my work" and delivers
    "overwrite your annotated file with a machine dump" is a trap. Write it yourself, where the
    line says what it does:

    ```julia
    write("expanded.yaml", emit_config(tree))
    ```

    …and not at a hand-authored file you care about.

What emission is *for*: proving the parser is lossless (round-trip testing), writing out a tree
that was built programmatically and has no source document, and showing what a description
actually expanded to.

Also not preserved, all of them harmless but visible:

- **Omitted sections come back explicit.** A file with no clock domains emits `clock_domains:`
  followed by `{}`; a file with no package kinds emits `package:` followed by `[]`.
- **`overrides:` is expanded** onto the nodes it named, and the section disappears.
- **Shorthands are normalised.** A domain written without `matching:` emits with it.
- **Defaults come back written down.** An omitted `tree_kinds:` emits as the engine's list.
- **Key order is canonical**, not authored — sections in fixed order, symbols and attributes
  sorted.

Preserved exactly: the tree's shape, authored **child order** (including package stack order),
and each node's **own** attributes — inherited values are never written down at the nodes that
merely inherit them.

## Worked examples

Every YAML block in this section is a complete document, and the test suite parses all of them.

### A — two sockets, skipped levels, inheritance, union, override

```yaml
vocabulary:
  strict: true
  voltage_domains: [VC_CORE, VC_SOC, VC_HBM]
  clock_domains: [CLK_CORE, CLK_UNCORE, CLK_MEM]
  classes: [core, cache, phy, memory, uncore]
  power_models: [cmos_7nm, cmos_12nm, sram_7nm]
  subdivisions: [grid_2x2]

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
                subdivision: grid_2x2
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

Resolved — 22 nodes:

```text
/HS_MAIN                                   heatsink   V=-        C=-           pm=-          class=-
/TIM_TOP                                   tim        V=-        C=-           pm=-          class=-
/LID                                       lid        V=-        C=-           pm=-          class=-
/PKG_SUB                                   substrate  V=-        C=-           pm=-          class=-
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

Points to read off it: `VC_CORE` spans **both sockets**; `VC_SOC` spans **two chiplets**;
`power_model` reaches every leaf from the socket except `L3_SLICE_0`, which overrides it;
`HBM_STACK_0` is a chiplet that is a leaf, and its explicit `voltage_domain` beats every
membership rule. The package kinds are authored as a stack and are not mixed into the socket
list.

### B — repetition, and the authoring cliff

This is the complete file, not an extract. It describes one socket with four identical
chiplets, and it is here to be *counted* rather than read.

| | Count | Where it comes from |
|---|---|---|
| chiplets | 4 | `CCD_0` … `CCD_3` |
| clusters | 8 | 2 in each of the 4 chiplets |
| leaf blocks | **40** | 4 cores + 1 L3 = 5 per cluster, × 8 clusters |
| nodes total | **53** | 1 socket + 4 chiplets + 8 clusters + 40 blocks |
| lines total | **130** | see below |

The 130 lines divide sharply:

| Lines | What |
|---|---|
| 1–5 | the vocabulary |
| 7–10 | `tree:` and the socket |
| 11–118 | **the four chiplets — 27 lines each, and the four are identical apart from the name** |
| 120–130 | the two domain rules |

That middle band is the point. **108 of 130 lines are four copies of the same 27-line unit**,
and the only thing distinguishing them is `CCD_0` / `CCD_1` / `CCD_2` / `CCD_3`. Doubling the
chiplet count doubles the file; the two domain rules at the bottom do not change at all.

Selection scales, because it states a rule. The tree does not, because authoring a subtree
once and placing it several times does not exist yet.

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

### C — non-strict, minimal

Nothing is declared: no kinds, no symbols, no attribute keys. Each new symbol is registered on
first use and warns exactly once — `registering undeclared Class ':core'`, then `:VC_MAIN`,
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

`BLK_0` and `BLK_1` skip `chiplet`, `cluster` and `component`. `VC_SPARE` matches nothing and
must say so.

### D — the error the design exists to catch

Two membership rules claiming the same node:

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

Loading it throws:

```text
ArgumentError: `/S0/CORE_0` is claimed by 2 VoltageDomain selections (`:VC_A`, `:VC_B`);
a node belongs to at most one. Narrow a selection, or set the `voltage_domain` attribute
on the node to override.
```

### E — the same cross-cutting domains, with no membership rules at all

Domains do **not** require selections. Example A's `VC_CORE`/`VC_SOC` written purely as
attributes:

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
/SOCKET_0/CCD_0/CORE_0        V=VC_CORE
/SOCKET_0/CCD_0/CORE_1        V=VC_CORE
/SOCKET_0/CCD_0/L3_SLICE_0    V=VC_SOC
/SOCKET_0/IOD                 V=VC_SOC     <- the chiplet itself, by carrying the attribute
/SOCKET_0/IOD/PHY_WEST        V=VC_SOC
/SOCKET_0/IOD/PHY_EAST        V=VC_SOC
/SOCKET_1/CCD_0/CORE_0        V=VC_CORE
```

`VC_CORE` is used four times across two sockets. The same symbol may appear as often as needed,
which is why "a domain that cuts across containment" does **not** force you to use a selection.

### F — both mechanisms at once, an exception, and an override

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
/SOCKET_0/CCD_0               V=VC_CORE   C=CLK_MAIN   <- blanket assignment on the chiplet
/SOCKET_0/CCD_0/CORE_0        V=VC_CORE   C=CLK_MAIN   <- both inherited
/SOCKET_0/CCD_0/CORE_1        V=VC_CORE   C=CLK_TEST   <- the override reached it
/SOCKET_0/CCD_0/L3_SLICE_0    V=VC_SOC    C=CLK_MAIN   <- the exception, overriding its ancestor
/SOCKET_0/IOD                 V=-         C=CLK_MAIN   <- no attribute, and the rule wants blocks
/SOCKET_0/IOD/PHY_WEST        V=VC_SOC    C=CLK_MAIN   <- by membership
```

Three things at once. The blanket assignment on the chiplet catches everything under it,
including the cache that belongs on a different rail, so the exception needs its own override
written in place. `PHY_WEST` has no attribute anywhere above it, so membership fills it in.
And `CORE_1`'s clock is changed from the `overrides:` section without touching the tree —
which, being a direct attribute, simply beats what it inherits.

## What fails, and what it says

Everything fails at construction, naming the path. Never at use, never in a kernel.

| Situation | Message names |
|---|---|
| Undeclared symbol, strict vocabulary | the kind, the symbol, and everything that *is* declared |
| Unknown attribute key | the key, every key the engine defines, and that keys are not declarable |
| Attribute value of the wrong type | the key, the expected type, the type given |
| Attribute value that is not a plain name | the key, and that a declared name is expected |
| Unknown node kind | the offending kind, every kind the project declares, and that a class is not a kind |
| Kind name clashing with an attribute or a reserved word | both sides, at declaration, all clashes at once |
| A kind listed twice, or in both lists | the name and the list(s) it is in |
| Out-of-order nesting | both kinds, both levels, and the parent's path |
| Child under a closed kind | that the parent kind is closed |
| Duplicate sibling name | the parent's path and the repeated name |
| Path that resolves nowhere | the failing segment, how far it got, and the available children |
| Attribute set nowhere on the path to the root | the node's path and the key |
| Selection matching nothing | the selection, rendered with its predicates, and how to opt out |
| Node claimed by two membership rules | the node's path, both domain names, and both remedies |
| Tree entry with no kind key, or two | how many were found, and the legal kinds |
| Domain selection entry with no `path` | the domain being defined |
| Unknown top-level section | the offending keys and the six that exist |
| Unknown key in `vocabulary:` or in a domain body | the offending keys and the legal ones |
| A package kind in `tree:`, or a tree kind in `package:` | which section it belongs in |
| `overrides:` naming no node | that it was an override, plus the path diagnosis |

And one **warning**, not an error: membership disagreeing with a resolved attribute. It names
the node, both answers, which won, and how to silence it.

## Not implemented

Stated plainly so nothing here is mistaken for a promise.

- The layer stack, materials and adjacency. A **floorplan** is a separate document with its
  own reader and writer — `parse_floorplan` and `emit_floorplan`, both `public` — and nothing
  yet joins one to a tree: a floorplan names tree nodes by path and never resolves them.
- Compile, tiles, indices, `(A,B,C,D)`, discretization, power models, workloads, sensors.
- Instancing **in the tree**: authoring a subtree once and placing it several times. The
  floorplan document has it — `templates:` holds named units and `from:` places one — and
  `tree:` does not, so four identical chiplets are still four identical subtrees written out.
  Both words stay reserved here.
- Assigning arbitrary attributes by selection — the `assign:` layer. Its place in the
  precedence order is fixed; the mechanism does not exist.
- Parameters attached to a declaration — a `subdivisions:` entry is a bare name, so the scheme
  it names is defined in engine code rather than in the description.
- Set difference and intersection of selections.
- Display names: shortest unambiguous suffix, or an optional `label`.
- Splitting a description across several files, or across several named trees.
- Distinguishing an *undefined* domain at an interior node from an *absent* one.
- Preserving comments through a round trip.

# The description

```@meta
DocTestSetup = :(using CalvanaEngine)
```

A chip is described in two YAML documents, and read into structures the rest of the engine
builds on. This page says what the two documents are, how to reach them from Julia, the rules
both follow, and what every word on these pages means. The pages after it take one concept each:
[the logical tree](tree.md), [the stack](stack.md) and [the floorplan](floorplan.md).

The description holds **names and no indices**. Nothing in it is numbered; integers are assigned
later, when a description is compiled into the model a simulation runs. The rule the package is
built around is *the runtime never learns a name, and the description never learns an index.*

## Two documents

| Document | Holds | Its sections |
|---|---|---|
| **the chip document** | the names a chip declares, what it is built from, and how it is organised | `vocabulary:`, `materials:`, `stack:`, `voltage_domains:`, `clock_domains:`, `tree:`, `overrides:` |
| **the floorplan** | where the parts of the chip sit, on each layer of its stack | `vocabulary:`, `floorplan:`, `templates:` |

Each section belongs to one concept, and each concept has its page:

| Section | Concept | Page |
|---|---|---|
| `vocabulary:` of the chip document, `tree:`, `overrides:`, `voltage_domains:`, `clock_domains:` | the logical tree | [The logical tree](tree.md) |
| `materials:`, `stack:` | the stack | [The stack](stack.md) |
| the whole floorplan document | the floorplan | [The floorplan](floorplan.md) |

**Two names join the documents, and each is only a name.** A floorplan names a
[*Node*](@ref glossary-tree) of the tree by its *Path*, and a [*Layer*](@ref glossary-stack) of
the stack by the layer's name. So each document is read on its own: a floorplan is read without
a tree, and a path in it stays a path until something resolves it. Checking the two documents
against each other is the job of `validate_chip(description, floorplan)`, in
`CalvanaEngine.Compile`: every name the floorplan uses is looked up in the chip document.
[Future features](future.md) lists the checks still to come.

## Two ways in, one representation

What a document is read into is the canonical form. The YAML is one way to build it; Julia is the
other. Anything a document can say, Julia can say, and the other way round: there are no
reader-only features and no format-only defaults.

```julia
using CalvanaEngine

description = load_config("chip.yaml")              # a ChipDescription
floorplan = CalvanaEngine.load_floorplan("floorplan.yaml")

write("expanded.yaml", CalvanaEngine.emit_config(description))   # back out, canonically
```

| | The chip document | The floorplan |
|---|---|---|
| is read into | `ChipDescription`: its `vocabulary`, its `tree`, a `ChipTree`, and its `stack`, a `ChipStack` | `ChipFloorplan`: each layer's root `Site`, by the layer's name |
| from a file | `load_config(path)` | `load_floorplan(path)` |
| from a string | `parse_config(text)` | `parse_floorplan(text)` |
| written with | `emit_config(description)` | `emit_floorplan(floorplan)` |
| checked with | `validate_tree`, `validate_stack` | `validate_floorplan` |
| checked together with | `validate_chip(description, floorplan)` | |

Every reader runs its document's checks at the end, and every writer runs the same checks before
it writes, so a document that reads is whole and a document written reads back. `emit_config`
therefore warns about a [*Domain*](@ref glossary-tree) conflict just as `parse_config` does.

### Reaching a name

`CalvanaEngine` exports `ChipDescription`, `ChipTree`, the `load_*` calls (`load_config`,
`load_floorplan`, `load_power_models`, `load_scenario`, and `load_setup`, which sets up a run
from its files), the `build_*` calls that set up what a run steps, `compile_chip`,
`align_power_models`, `resolve_workload_streams` and `power_model_library`. It also publishes the submodules, the other
types the documents are read into (`ChipFloorplan`, `ChipStack`, `ChipVocabulary`), and the
readers and writers of both documents. Every other name is public in its submodule, reached by
qualifying it or importing it by name:

```julia
using CalvanaEngine                                   # ChipDescription, ChipTree, load_config, …

CalvanaEngine.Tree.voltage_domain(description.tree, "SOCKET_0/CCD_0/CORE_0")
using CalvanaEngine.Tree: select, resolved_attribute  # by name
```

| Module | Holds |
|---|---|
| `Geometry` | *Regions* and *Shapes* in the plane, *Orientations* and *Handles* |
| `Grammar` | the words the documents spend on structure |
| `Vocabulary` | *Typed symbols*, and the table that declares them |
| `Paths` | `NodePath`, the address of a *Node* |
| `Tree` | the logical tree |
| `Stack` | *Materials* and *Layers* |
| `Floorplan` | *Sites*, and the floorplan they make up |
| `Format` | the readers and writers of both documents |

## Writing a document

Both documents follow the same rules.

- **Sections may be written in any order**, and any may be left out; a missing section is
  empty.
- **A key the document does not define is an error** that names every key it does define, at
  the top level and inside every section. A section quietly skipped because a word was misspelled
  is the worst outcome available.
- **A key written twice in one mapping is an error**, naming the key and where it is. So is a key
  that overrides one merged in with YAML's `<<:`; a merge that overrides nothing is read as YAML
  reads it.
- **A name is a plain scalar.** YAML reads `true` and `false`, in any capitalisation, as
  booleans, and an unquoted number as a number, so `010` arrives as `8`: a name written as a
  bare boolean or number is an error saying so. Quote it: `"true"`, `"010"`. The writers also
  quote `NO`, `on`, `off`, `yes`, `y`, `n`, `null` and `~`, which other YAML readers take for
  booleans or null.

### How the keywords were chosen

**Position says what a key governs, and word class says what it is.** Nouns name things;
anything that is not a thing is not a noun.

| Class | Word class | Examples |
|---|---|---|
| **Section** | a noun, plural when it holds independently named things | `vocabulary:`, `tree:`, `materials:`, `stack:`, `templates:` |
| **Kind**: what level a node is | a singular noun | `socket:`, `chiplet:`, `block:` |
| **Attribute**: what a node has | a singular noun | `class:`, `power_model:` |
| **Entry**: one named item of a list | a singular noun | `layer:`, `material:` |
| **Structure**: how entries relate | a verb | `contains:` |
| **Reference**: where something comes from, or what it rests on | a preposition | `from:`, `of:`, `at:`, `on:`, `below:`, `with:` |
| **Filter**: which nodes are meant | a participle | `matching:` |
| **Flag**: a permission or a state | an adjective, or `allow_` | `strict:`, `datum:`, `allow_empty:` |

Every line reads straight through as a sentence: `chiplet: CCD_0`, `contains:`, `on: DIE`,
`from: ccd`.

### Reserved words

Every word the chip document spends on structure is reserved: it may not name a *Kind*, since a
kind is written as a key on a node and would collide with it. The two floorplan words `templates`
and `from` are reserved too, so one word never means two things across the documents:

```jldoctest
julia> join(sort!(collect(CalvanaEngine.Grammar.RESERVED_WORDS)), ", ")
"activities, add, allow_empty, below, classes, clock_domains, conductivity, contains, datum, density, face, from, interface, kind, kinds, layer, matching, material, materials, on, overrides, path, power_models, root, specific_heat, stack, strict, templates, thickness, tree, vocabulary, voltage_domains, warn_conflicts, with"
```

## Writing a document back

`emit_config` and `emit_floorplan` write the **canonical form** of what was read, not the file it
was read from. The guarantee is about the structure, never an equal file: a *Chip document* read,
written and read again gives an *equal* description, and a *Floorplan* written, read and written
again gives the same text. A `Site` has no `==`: comparing the text is the stricter test, since
it covers every field and every *Template* reference at once.

- **Comments are lost.** YAML comments are read and discarded, and a written document has none.
- **Order is canonical**: sections in a fixed order, names sorted where the order carries
  nothing.
- **What each writer normalises** is on each concept's page.

!!! danger "Writing is a data tool, not a way to save your work"
    A file annotated `# do not merge with VC_CORE before the power budget is agreed` comes back
    out of `emit_config` with that line gone, and no warning. There is deliberately no
    `save_config`: write the result yourself, where the line says what it does,

    ```julia
    write("expanded.yaml", CalvanaEngine.emit_config(description))
    ```

    and not over a hand-written file you care about.

Writing is for: proving a reader loses nothing, writing out what was built in Julia and has no
document, and showing what a description expanded to.

## Glossary

One word, one concept. A word below means exactly what its row says across these pages and the
package's docstrings; where the text means the concept, the word is written as a term, *Leaf*,
and where it means the ordinary English word, plainly. The last column names the confusion worth
ruling out.

### [The documents](@id glossary-documents)

| Term | Means | Not |
|---|---|---|
| *Chip document* | the YAML document holding a chip's vocabulary, materials, stack, domains, tree and overrides | the floorplan |
| *Floorplan* | the YAML document saying where the parts of a chip sit on each layer, and the `ChipFloorplan` it is read into | the stack |
| *Description* | what the two documents describe together, and the Julia structures they are read into | either document alone |
| *Power model document* | the YAML document holding one named set of a power model's parameters: its dynamic and its static model, each named by its type's key and given its parameters; a *Chip document*'s `power_models:` section names its file | the `PowerModel` it is read into, built by `Power` |
| *Scenario* | the YAML document saying what runs on a chip and how: the run's settings, which workloads run, the *Activities* each workload feeds, each with its *Stream*'s settings, the *Sequence* it reads among them, and the value tables; the one file naming both workloads and *Activities* | a *Workload file*, which names no *Activity* |
| *Workload file* | the YAML document holding one workload, for any chip: its kind, its kind's parameters and its data files, its *Sequences* named where it has several | a *Scenario*, which pairs its *Sequences* with *Activities* |

### [The tree](@id glossary-tree)

| Term | Means | Not |
|---|---|---|
| *Node* | one entry of the logical tree | a *Tile* |
| *Root* | the implicit *Node* every *Path* starts from; no document writes it | a socket |
| *Leaf* | a *Node* with no children, whatever its *Kind*: what carries a *Footprint* and power | the kind `block`, which is a level |
| *Kind* | a *Node*'s level in the tree, such as `socket` or `block`, declared in order under `kinds:` | what the node is, which is its *Class*; a Julia type |
| *Class* | what a *Node* is, such as `core`, `cache` or `phy`, written as the `class` attribute | where it sits, which is its *Kind* |
| *Path* | a *Node*'s names from the *Root* down, joined by `/`; *absolute* with a leading `/`, *relative* without one | a *Selection*, which may match many |
| *Typed symbol* | a declared name wrapped in the type saying what it names: `VoltageDomain(:VC2)` | a bare Julia `Symbol` |
| *Vocabulary* | the *Typed symbols* a chip document declares, each under its type | the words a document spends on structure, which are reserved |
| *Attribute* | one of the engine's fixed keys, set on a *Node* with a *Typed symbol* as its value | anything a document can declare |
| *Own* and *Resolved* | set on the *Node* itself; inherited from the nearest ancestor that sets it | interchangeable: `own_attributes` and `resolved_attribute` ask different questions |
| *Selection* | a path pattern and conditions, naming a set of *Nodes* | the nodes it matches, which are its members |
| *Domain* | a property every *Leaf* carries, one value of each kind, by *Attribute* or by membership: its voltage rail, its clock, its power model | any set cut across the tree, which is a *Membership set*; an *Activity*, of which a *Leaf* may run several or none |
| *Membership set* | a set of *Nodes* named by *Selection*, with a per-node override and a precedence rule | a *Domain* or an *Activity*, which are instances of it |
| *Property* | a fact about a *Domain* itself, kept with its name: a rail's or a clock's `nominal` value, a power model's `file` | its members, which membership decides |

### [The plane](@id glossary-plane)

| Term | Means | Not |
|---|---|---|
| *Region* | a set of points in a *Layer*'s plane, held as a finite union of axis-aligned rectangles; possibly disconnected, possibly with holes | a *Shape*, which is connected |
| *Shape* | one connected drawing primitive; every *Shape* is a *Region* | a *Region* of several |
| *Rect* | an axis-aligned rectangle, `AARect`, named by its four edges: a *Shape*, and the only one an `AARegion` is made of | a rectangle at an angle |
| *Coordinate* | the number a position, a distance or an area is held in: `Float64`. The documents write millimetres | a count |
| *Area* | the measure of a *Region* | the *Region* itself |
| *Bounding box* | the smallest *Rect* containing a *Region* | an *Extent* |
| *Frame* | the coordinate system a *Site*'s own fields are read in, placed in its parent's by an origin and an *Orientation* | a *Node* |
| *Orientation* | one of eight ways to place a *Shape* without resizing it: four turns, counter-clockwise, and four reflections | a sequence of operations |
| *Handle* | one of nine named points of a *Bounding box*: its corners, the middles of its edges, its centre | a *Node* |
| *Site* | one entry of a *Floorplan*: what it says about one *Node*, or a *Frame* holding other *Sites* | a *Node* |
| *Bound* and *Unbound* | a *Site* with a *Path*, naming a *Node*; a *Site* with none, naming nothing | |
| *Template* | a *Site* written once, under a name, to be placed in several places | its *Placements* |
| *Placement* | a *Site* whose geometry is a *Template*'s, read in its own *Frame* | the *Template* |
| *Footprint* | the *Region* a *Leaf* occupies on one *Layer* | an *Extent* |
| *Extent* | the *Region* a *Site* claims: declared, or computed from what it holds | its *Bounding box*; a *Footprint*, which is occupied rather than claimed |
| *Claim* | the *Extent* of the *Site* naming a *Node*, in the global *Frame* | an *Outline* |
| *Outline* | the *Extent* of an *Unbound* *Site* or of a *Layer*: area drawn around, claimed by no *Node* | a *Claim* |
| *Remainder* | the part of a *Site*'s or a *Layer*'s *Extent* that the *Sites* it holds do not take: what its *Subdivision* cuts where it has no *Footprint* | the gaps between *Footprints* in general |
| *Flat Floorplan* | a *Floorplan* read into the global *Frame*: for each *Site* naming a *Node*, its absolute *Path* and its *Regions*, with each *Template* expanded at each *Placement* | the *Floorplan* as written, whose *Sites* nest |
| *Tolerance* | the distance a *Floorplan* declares for its comparisons | an error bound on a solution |
| *Adjacency distance* | the largest distance at which two *Footprints* count as adjacent, declared by a *Floorplan* | a gap written between two *Sites* |
| *Face* | the stretch of a *Region*'s boundary, on one straight line and one side, that holds the place where it faces another *Region*: for a *Rect*, a whole side; for an L-shaped *Region*, its whole eastern edge where that edge is straight | a side of one of the *Region*'s rectangles, which depends on how the *Region* is cut |

### [The stack](@id glossary-stack)

| Term | Means | Not |
|---|---|---|
| *Stack* | the chip's *Layers*, what each is made of, and what each rests on | the *Floorplan*, which says what each layer covers in the plane |
| *Layer* | one slab of the *Stack*: one *Material*, one thickness, resting on another *Layer* or a *Datum*. Its plane is the *Floorplan*'s layer of the same name | a *Kind*; a *Tier* |
| *Datum* | a *Layer* whose bottom is at *Elevation* `0`; a *Stack* may have several | the lowest *Layer*, which may hang below a *Datum* |
| *Elevation* | the height of a *Layer*'s bottom face, found from what it rests on | a value anyone writes |
| *Material* | the thermal properties a *Layer* or an *Interface* is made of: conductivity, density, specific heat | a *Layer* |
| *Interface* | a thin film on a *Layer*'s face, such as a thermal paste, added to that face's *Contacts* | a *Layer*: it has no height and no *Tiles* |
| *Contact* | two *Layers* meeting, one's top at the other's bottom, found from their *Elevations* | anything a document writes |

### [Compile](@id glossary-compile)

Words these pages use for what compile makes of a *Description*.

| Term | Means | Not |
|---|---|---|
| *Tile* | one temperature in the compiled model: a state, or fixed where its *Material*'s capacity is infinite | a *Node*, and never a "thermal node" |
| *Boundary Tile* | a *Tile* held at a fixed temperature, since its *Material*'s capacity is infinite: numbered after every state, and an input of the thermal model | a *Tile* at the edge of the chip |
| *Subdivision* | the named scheme cutting a *Footprint*, or a *Remainder*, into *Tiles*: only that of the *Site* or *Layer* it is written on | a count; inherited |
| *Drive* | one *Activity* driving its *Tiles* within one voltage domain, one clock domain and one power model, as compile groups them: `COMPUTE` on the cores of one clock is one *Drive*, on those of another clock a second; a *Tile* is in one *Drive* for each *Activity* its *Leaf* runs | a *Channel*, which is power's and exists only where the power model draws that kind of power; an *Entry*, one *Stream* on one clock domain, whatever the voltage domain and power model |
| *Tier* | one of description, compile and runtime | a *Layer* |

### [Power](@id glossary-power)

| Term | Means | Not |
|---|---|---|
| *Activity* | a name, such as `COMPUTE`, for an input of the power models: the chip document gives it to *Leaves*, by the `activity` *Attribute* or by membership, and a workload supplies its values; power keys its *Channels* by it, and each dynamic model reads its values in a type of its own, such as `CMOSActivity` | a *Node*; a *Domain*, since a *Leaf* may run several *Activities* or none; a *Stream*, the values it is given over a run |
| *Channel* | one value a power model computes: the power of one whole *Leaf*, drawn alike by every *Leaf* the same in what the model reads, such as its voltage and clock *Domains*; each *Tile* of such a *Leaf* takes its share of it. A dynamic *Channel* is a *Drive* whose power model draws dynamic power | a *Tile*, which may take power from several *Channels*; a *Drive*, which is the chip's whatever its power model |

### [Workload](@id glossary-workload)

| Term | Means | Not |
|---|---|---|
| *Workload* | a model with its own state that gives the *Streams* it runs their *Quanta*; the manager turns them into each step's values at the frequencies and voltages the simulation runs at | a trace, which is one kind of workload |
| *Stream* | the values one *Activity* is given over a run, idle stretches and restarts included: drawn from the one *Sequence* it reads, as its settings say (its idle value, what it does at its end). It is never named on its own: a caller, and a *Scenario*, write the *Activity*, and the stages take it by the *Activity*'s code | an *Activity*, the name of the input it feeds; a *Sequence*, the workload's *Quanta* it is drawn from, which several *Streams* may read; a phase, one part of a *Sequence* |
| *Sequence* | one of a workload's sequences of *Quanta*, numbered: a trace's in the order written, a roofline's kernels apart `1` the compute and `2` the memory, a library's one per *Stream*; a *Stream* reads one, by its `sequence` setting, several may read the same, and a barrier names one | a *Stream*, which reads a *Sequence* for one *Activity* |
| *Entry* | one *Stream* on one clock domain: what a workload writes a value for and holds it over; a *Stream* whose *Tiles* are in one clock domain has one, and one whose *Activity* drives no dynamic *Channel* has none | a *Channel*, which also splits by voltage domain and power model, and which an *Entry*'s values reach |
| *Quantum* | one value of an *Entry*'s sequence and how much it asks for, in seconds or in cycles, so that its time follows from the frequency, and, where it waits, what it waits for: other *Sequences* of its workload having been served so many; several may fall within one step, which is their mix | a step, which is the simulation's, and a phase of a trace, which a *Quantum* stands for |
| *Label* | a name a *Quantum* carries in place of its value, such as `busy`, which a *Value table* values: the same workload runs on another technology by another table | an *Activity*, which names an input of the power models; a value |
| *Value table* | each *Label*'s value, all of one *Activity* type, given in code as a `Dict` from `Symbol` to value; a trace codes its *Labels* and reads each value from the table as it replays, a library or a roofline's kernels value theirs once, when built | a *Power model document*, which holds a power model's parameters |

### [Simulation](@id glossary-simulation)

| Term | Means | Not |
|---|---|---|
| *Simulation* | one call of `simulate!`: a chip and its workload advanced some *Steps* at the frequencies and voltages the call is given, held through it | a *Run*, *Simulations* in turn from one start; a controlled simulation, a controller calling *Simulations* in turn |
| *Step* | one step of the thermal model, of the fixed length `dt` its *Discretization* was built for; the static power is taken once a *Step*, as the *Coupling* says | an *Event*, which holds for one or more *Steps*; `dt`, a *Step*'s length |
| *Event* | an instant at which at least one *Entry*'s values change, one call of `next_input!`: the dynamic power is computed once an *Event*, and holds for the *Steps* until the next | a *Step*; a *Quantum*'s end, which may fall inside a *Step* without an *Event* of its own |
| *Run* | *Simulations* in turn from one starting state, as a `ChipRun` holds them: each goes on where the last left the temperatures and the workload, at the frequencies and voltages in force, until the run is reset | a *Simulation*, one call; a *Scenario*, the document that sets up what runs |
| *Coupling* | the way a step takes the static power, which depends on the temperatures the step changes: at the step's start (`ExplicitCoupling`), or between its start and its end (`ThetaCoupling`) | the conductance between two *Tiles*; the *Discretization*, which steps the temperatures at a given power |
| *Discretization* | the way the continuous thermal model is turned into steps of a fixed length `dt`, by one of the methods `discretize` takes: exact, or forward Euler, backward Euler or Crank–Nicolson | the step `dt` itself; a *Subdivision*, which cuts a *Footprint* into *Tiles* |

```@meta
DocTestSetup = nothing
```

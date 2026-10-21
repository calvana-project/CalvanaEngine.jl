# The floorplan

```@meta
DocTestSetup = quote
    using CalvanaEngine
    using CalvanaEngine.Floorplan: ChipFloorplan, Site, extent, footprint, validate_floorplan
    using CalvanaEngine.Geometry: AARect, AARegion, MY, SOUTH_EAST, SOUTH_WEST
end
```

The [*Floorplan*](@ref glossary-documents) says **where the parts of a chip sit**: on each
*Layer* of the *Stack*, which *Region* each *Leaf* occupies, and which area each part of the
tree claims. It is a document of its own, read without a tree: it names *Nodes* by their *Path*,
and a *Path* in it stays a path until compile resolves it.

A floorplan is read into a `ChipFloorplan`, which holds each *Layer*'s root *Site* by the
*Layer*'s name. Its functions are in `CalvanaEngine.Floorplan`, and the shapes it is drawn with
in `CalvanaEngine.Geometry`.

## Layers and sites

A *Layer* entry names a *Layer* of the *Stack*, and holds the *Sites* on it:

```text
floorplan:
  - layer: DIE                 # the stack layer of this name
    extent: [0, 0, 50, 30]     # its outline, optional
    contains:                  # the sites on it
      - path: /S0/C0
        …
```

A [*Site*](@ref glossary-plane) is one entry of the floorplan: what it says about one *Node*, or
a *Frame* holding other *Sites*, or both. Sites nest, through `contains:`. A *Site* has these
fields, every one optional:

| Key | Holds | When left out |
|---|---|---|
| `path:` | the *Path* of the *Node* this *Site* describes | none: the *Site* is *Unbound* and names no *Node* |
| `origin:` | where this *Site*'s *Frame* has its `(0, 0)`, in its parent's *Frame*: `[x, y]`, or a *Handle* placement | `[0, 0]` |
| `orientation:` | this *Frame*'s *Orientation*, against its parent's | `R0` |
| `extent:` | the *Region* this *Site* claims, or the word `boundingbox` | none: computed from what the *Site* holds |
| `footprint:` | the *Region* this *Site*'s *Node* occupies: only a *Leaf*'s | none |
| `subdivision:` | the *Subdivision* its *Footprint* is cut into *Tiles* by | none: the *Footprint* is one *Tile* |
| `from:` | the name of a *Template* this *Site* is a *Placement* of | none |
| `contains:` | the *Sites* it holds | none |

`x` increases to the east and `y` to the north, everywhere. *Coordinates* and thicknesses are
in millimetres, and *Areas* in square millimetres.

A *Layer*'s root is a *Site* too: an *Unbound* one at the global origin, whose `extent:` is the
*Layer*'s *Outline*.

A `subdivision:` is part of the geometry: it cuts the area of the *Site* or *Layer* it is
written on, and nothing else, by the same rule on every *Layer*:

- on a *Site* with a *Footprint*, it cuts the *Footprint*;
- on a *Site* without one, or on a *Layer* entry, it cuts the
  [*Remainder*](@ref glossary-plane): the *Extent*, or the *Outline*, less the *Extents* of the
  *Sites* it holds.

**Nothing in a floorplan is inherited**: a *Site* passes its *Frame* to the *Sites* it holds,
and a relative *Path* is read from the *Node* above, but no value written on a *Site* applies
to the *Sites* below it. To cut many *Footprints* the same way, write them once in a
*Template* and place it.

Which areas become *Tiles* depends on the *Layer*. Every *Footprint* does. On a *Layer* without
*Footprints*, such as a heatsink's, every *Remainder* does, its own and those of the *Sites*
drawn on it, so together they cover the *Outline*. On a *Layer* with *Footprints*, the area no
*Footprint* covers has no state, and its *Remainders* make no *Tiles*: a `subdivision:` there is
kept, and written back, but cuts nothing yet. On a *Layer* without *Footprints*, where every
*Remainder* is *Tiles*, two *Sites* may not overlap: `validate_chip` refuses it.

```yaml
floorplan:
  - layer: DIE
    extent: [0, 0, 20, 10]
    contains:
      - path: /S0/CCD_0
        extent: [0, 0, 14, 10]
        contains:
          - path: CORE_0
            footprint: [0, 0, 4, 6]
            subdivision: grid_2x2  # four Tiles
          - path: CORE_1
            footprint: [5, 0, 9, 6]   # one Tile
  - layer: HEATSINK
    extent: [0, 0, 20, 10]
    subdivision: grid_2x2          # cuts the Outline less [5, 0, 10, 5]
    contains:
      - extent: [5, 0, 10, 5]
        subdivision: grid_3x3      # cuts its own area: nine Tiles
```

A *Subdivision* is a name the engine defines, not a count: `subdivision: grid_2x2` cuts the
bounding box into 2 × 2 equal cells, `grid_3x3` into 3 × 3, and `subdivision: 4` cannot be
written. Any other name is refused when the floorplan is read, or when a `Subdivision` is built
in Julia. The chip document does not mention subdivisions.

## Vertical coupling

Vertical conduction can be made better or worse over part of a *Layer*: under a field of
through-silicon vias, or where bumps are denser. A *Layer* entry writes this as its
`vertical_coupling:`, a list of *Regions*, each with the multiplier on the vertical conduction
through it:

```yaml
floorplan:
  - layer: DIE
    extent: [0, 0, 20, 10]
    vertical_coupling:
      - region: [1, 1, 3, 7]      # a via field over half of CORE_0
        value: 3
      - region: [12, 0, 20, 10]   # denser bumps under the memory
        value: 1.5
    contains:
      - {path: /S0/CORE_0, footprint: [1, 1, 5, 7]}
      - {path: /S1/HBM_0, footprint: [12, 1, 19, 9]}
```

- **It belongs to the *Layer*, not to a *Site***: the *Regions* are drawn in the *Layer*'s
  *Frame*, the global one, and a *Site* cannot write a coupling. A *Tile* takes the coupling of
  the area it covers, whatever *Site* it comes from, on a *Layer* without *Footprints* too.
- **A *Tile* takes the mean over its area.** CORE_0 above is one *Tile*, half of it under the
  via field, so its multiplier is `(3 + 1) / 2 = 2`. Where no *Region* covers it, the
  multiplier is `1`, as it is on a *Layer* with no `vertical_coupling:`.
- **The *Regions* of one *Layer* do not overlap, and lie inside its *Outline***, so every point
  has one multiplier. Both are checked by `validate_chip`.
- **A multiplier is finite and not negative.** A multiplier of `0` cancels vertical conduction
  over its *Region*, for exploring a part that barely couples; `validate_floorplan` warns of it.

In Julia the coupling is `floorplan.vertical_coupling`, which holds each *Layer*'s list by its
name, as `region => value` pairs:

```jldoctest
julia> floorplan = ChipFloorplan();

julia> floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 20, 10));

julia> floorplan.vertical_coupling[:DIE] = [AARegion(AARect(1, 1, 3, 7)) => 3];

julia> validate_floorplan(floorplan) === floorplan
true
```

## Regions

A [*Region*](@ref glossary-plane) is written as the four edges of one *Rect*,
`[west, south, east, north]`, or as a list of them:

```text
footprint: [0, 0, 4, 6]                       # one rectangle
footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]       # an L, as two
```

A *Region* is stored in one canonical form, however it was drawn: rectangles that overlap or
share an edge merge, and parts with no area disappear. So the L above, drawn as three rectangles,
is the same *Region*, and is written back the same way. `west < east` and `south < north` are
required of each rectangle.

## Frames

Every *Site* has a [*Frame*](@ref glossary-plane): the coordinate system its own fields are read
in. A point `p` written in a *Site*'s *Frame* is, in its parent's,

```
origin + orientation(p)
```

the *Orientation* applied first, about the *Site*'s own `(0, 0)`, then the move to `origin`. A
*Layer*'s *Frame* is the global one, shared by every *Layer*. So one *Region* value is different
silicon under a different parent, and the same *Template* placed twice is two places.

### Orientations

An [*Orientation*](@ref glossary-plane) is one of eight ways to place a shape without resizing
it. **Turns are counter-clockwise**:

| Value | Maps `(x, y)` to | |
|---|---|---|
| `R0` | `( x,  y)` | the identity |
| `R90` | `(-y,  x)` | a quarter turn |
| `R180` | `(-x, -y)` | a half turn |
| `R270` | `( y, -x)` | three quarters |
| `MX` | `( x, -y)` | mirrored across the `x` axis |
| `MY` | `(-x,  y)` | mirrored across the `y` axis |
| `MXR90` | `( y,  x)` | `MX`, then `R90` |
| `MYR90` | `(-y, -x)` | `MY`, then `R90` |

Published references disagree on whether `R90` turns clockwise, and on which quarter-turned
reflection is which, so compass names such as `N` or `FE` are not accepted: each would mean one
thing to one tool and another to the next. Two *Orientations* compose in the order matrices do,
and do not commute: `R90 * MX` is `MXR90`, while `MX * R90` is `MYR90`.

## Which node a site names

A *Site* with a *Path* is [*Bound*](@ref glossary-plane); one without is *Unbound*, names no
*Node*, and only positions what it holds.

**A *Bound* *Site* names a *Node* from its base**, the *Node* named by the nearest *Bound* *Site*
above it, or the *Root* where there is none:

- a **relative** *Path* is appended to the base, so `CORE_0` under a *Site* naming `/S0/C0` names
  `/S0/C0/CORE_0`, and names another core under another parent;
- an **absolute** *Path* names that *Node*, and **must start with the base**, compared segment by
  segment: `/S0/C0/X` starts with `/S0/C0`, and `/S0/C1/X` does not.

An *Unbound* *Site* is passed over: a *Path* under it reads from the *Bound* *Site* above it. So
everything a *Site* naming `n` holds, however deeply, names `n` or one of its descendants.

**On one *Layer*, each *Node* is named by at most one *Site*.**

## What a site may state

**A finished *Site* states something**: a *Footprint*, an *Extent*, a *Site* it holds, or a
*Template* it is a *Placement* of. One stating none is refused. A *Site* may state nothing while
it is being built in Julia.

| A *Site* that is | may carry | may not carry |
|---|---|---|
| *Unbound* | `origin`, `orientation`, `extent`, `contains` | `footprint`: an occupation names the *Leaf* that occupies |
| *Bound* | every field | |
| a *Placement* (`from:`) | `path`, `origin`, `orientation` | `footprint`, `extent`, `contains`, `subdivision`: they are the *Template*'s |

A `footprint:` is for a *Leaf*. Whether a *Path* names one is known only against the tree, so a
*Footprint* on a *Node* with children is refused by `validate_chip`, which reads the floorplan
beside the chip document, not when the floorplan is read.

## Footprints and extents

A *Leaf* **occupies** its [*Footprint*](@ref glossary-plane). Any *Site* **claims** its
[*Extent*](@ref glossary-plane), which may hold area nothing occupies.

What a *Site* **holds** is its own *Footprint* and the *Extent* of every *Site* it contains,
carried into its *Frame* by that *Site*'s origin and *Orientation*. A *Placement* holds what its
*Template* holds. The *Extent* of a *Site*, in its own *Frame*, is then:

1. **its declared *Region***, if `extent:` is one, whatever it holds;
2. **the *Bounding box* of what it holds**, if `extent: boundingbox`; the empty *Region* if it
   holds nothing;
3. otherwise **exactly what it holds**, and no area around it: the empty *Region* for a *Site*
   holding nothing.

An *Extent* is computed on each call from what is there, so it follows every edit below the
*Site*. `extent(site)` returns it; the declared value is what the writer writes, so that an
*Extent* that follows its contents still follows them after a round trip.

The *Extent* of a *Bound* *Site*, in the global *Frame*, is its *Node*'s
[*Claim*](@ref glossary-plane). The *Extent* of an *Unbound* *Site*, or of a *Layer*, is an
*Outline*: area drawn around, claimed by no *Node*. `claims(floorplan, layer)` returns every
*Claim* on a *Layer*, by the *Node*'s absolute *Path*, so a *Template* placed twice gives each
*Placement*'s *Nodes* their own.

`FlatFloorplan(floorplan)` reads the whole floorplan into the global *Frame* at once, as a
[*Flat Floorplan*](@ref glossary-plane): each *Layer*'s *Outline* and vertical coupling, the
*Remainder* of its root and of each *Site* without a *Footprint* with that *Site*'s
*Subdivision*, and for each *Site* naming a *Node* a `FlatSite` holding its absolute *Path*, its
*Footprint*, its *Claim*, the *Extent* it declares and the *Subdivision* that cuts its
*Footprint*. A *Template* placed twice gives each *Placement* its own `FlatSite`s. It is read once, when
built, so a later edit to the floorplan does not reach it.

## Handles

A [*Handle*](@ref glossary-plane) is one of nine named points of a box: `SOUTH_WEST`, `SOUTH`,
`SOUTH_EAST`, `WEST`, `CENTRE`, `EAST`, `NORTH_WEST`, `NORTH`, `NORTH_EAST`. North is `+y` and
east `+x`, so a *Handle* name, unlike an *Orientation*'s, cannot be read two ways.

**A *Site* is placed by *Handle*** by writing its `origin:` as a mapping: *my* `handle:` at
*their* `at:` handle, moved by `offset:`.

```text
origin: {handle: SOUTH_WEST, of: /S0/CCD_0, at: SOUTH_EAST, offset: 2}
```

- **`of:`** is the sibling it is placed against, named by the *Path* that sibling is written
  with; left out, it is the parent.
- **`offset:`** is `[x, y]`, a displacement in the parent's axes, or a number: a clearance along
  the one direction the two *Handles* name, negative to overlap. *My west side against your east
  side* names east, so `offset: 1` there is `[1, 0]`; on the other side of the neighbour, *my
  east side against your west side*, it is `[-1, 0]`. Moving a part to the other side changes
  the *Handles*, not the sign. A number other than `0` between *Handles* naming no single
  direction, such as `CENTRE` on `CENTRE`, is refused. Left out, the offset is `[0, 0]`.
- **Siblings are placed in the order their `of:` requires**, whatever order they are written in,
  and a cycle of them is refused.

**The box a *Handle* is read on** is the *Bounding box* of the *Site*'s declared *Extent* if
that is a *Region*, else of its *Footprint*, **after its *Orientation***: a *Handle* names the
same side of a part whichever way it faces, so placing a mirrored part does not also move it.
A *Site* with neither has no *Handles*, and placing against it is refused. A box computed from
what a *Site* holds never counts: a placement is resolved to a fixed origin when it is made, and
a box grown from the *Sites* held would depend on how many had been added so far.

**A *Handle* placement is resolved when it is read**, or when `push!` runs in Julia, to the
origin it names, and is written back as that origin. Moving the part it was placed against
afterwards does not move it.

## Templates and placements

A [*Template*](@ref glossary-plane) is a *Site* written once, under a name in `templates:`. A
[*Placement*](@ref glossary-plane) is a *Site* that writes `from:` with that name: it shows the
*Template*'s *Footprint*, *Extent* and held *Sites*, read in its own *Frame*.

```text
templates:
  ccd:                          # the template's name
    extent: [0, 0, 14, 13.5]
    contains:
      - path: CORE_0            # relative: named from each placement
        footprint: [0.2, 2.5, 3.2, 7.5]
```

- A *Placement* carries its own `path:`, `origin:` and `orientation:`, and nothing else; a
  *Template* carries none of those three, since each *Placement* gives its own.
- A *Template* may itself be `from:` another *Template*. A *Template* placed inside itself,
  however deeply, is refused.
- The *Paths* inside a *Template* are relative, so each *Placement* names its own *Nodes*.
- **A *Template* nothing places is not read**, so it is not checked, and it is not written
  back: a *Floorplan* holds its *Layers*, and a *Template* only through its *Placements*.
- **Editing inside a *Placement* in Julia**, pushing a *Site* onto it or scaling it, first gives
  it its own copy of the *Template*'s geometry; it stops being a *Placement*, and the *Template*
  and its other *Placements* are untouched. Moving or turning a *Placement* changes only its
  *Frame*, and it stays one.

## Floorplan settings

A floorplan's own `vocabulary:` holds two settings, each optional:

| Key | Holds | When left out |
|---|---|---|
| `adjacency_distance:` | the largest distance at which two *Footprints* still count as adjacent | no limit |
| `tolerance:` | the *Tolerance* this floorplan declares for its comparisons | `sqrt(eps(Float64))`, about `1.5e-8`, times the longest side of the drawing |

Both must be non-negative numbers. They are read, stored on the `ChipFloorplan`, and written
back. [`tolerance`](@ref CalvanaEngine.Floorplan.tolerance) returns the *Tolerance* that
applies, declared or not.

## Building a floorplan in Julia

Each job has one call, and reading a document builds the same objects through the same calls.

| Job | Call |
|---|---|
| make any *Site* | `Site(; path, origin, orientation, footprint, extent, subdivision)`; `extent` takes a *Region*, a *Rect* or `:boundingbox` |
| make a *Template* | `Site(; name, …)` |
| make a *Placement* | `Site(; from=template, path, origin, orientation)` |
| add a *Site*, where its own `origin` says | `push!(parent, site)`, which returns `parent` |
| add it by *Handle* | `push!(parent, site; handle, of, at, offset)`, which computes and writes its `origin` |
| give a *Site* a *Path*, or remove it | `bind!(site, path)`, `bind!(site, nothing)` |
| move, turn, resize | `translate!`, `orient!`, `transform!`, `scale!` |
| read its *Extent*, its *Footprint* | `extent(site)`, `footprint(site)` |
| check a whole floorplan | `validate_floorplan(floorplan)` |
| read every *Site* naming a *Node* in the global *Frame* | `FlatFloorplan(floorplan)` |

The mirrored placement of the second worked example below, in Julia:

```jldoctest
julia> ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 13.5));

julia> die = Site(; extent=AARect(0, 0, 40, 20));

julia> ccd_0 = Site(; from=ccd, path="/S0/CCD_0");

julia> push!(die, ccd_0; handle=SOUTH_WEST, at=SOUTH_WEST, offset=(1, 1));

julia> ccd_1 = Site(; from=ccd, path="/S0/CCD_1", orientation=MY);

julia> push!(die, ccd_1; handle=SOUTH_WEST, of=ccd_0, at=SOUTH_EAST, offset=2);

julia> ccd_1.origin
Point(31.0, 1.0)
```

`push!` inserts the *Site* itself, never a copy, so an edit to it afterwards is an edit to the
floorplan.

## Which check runs where

| Check | Refuses | Where |
|---|---|---|
| a path | an empty segment, a segment holding `/`, the empty path | building a *Path* |
| a *Placement* | geometry beside `from` | `Site(…)` |
| an extent | a word other than `boundingbox` | `Site(…)` |
| a *Handle* | a *Handle* on a *Site* with no box to read it on; a number `offset` naming no direction | `push!` by *Handle* |
| stating something | a *Site* stating nothing | the reader, each entry; `validate_floorplan` |
| occupation | a `footprint` on an *Unbound* *Site* | the reader, each entry; `validate_floorplan` |
| the base | an absolute *Path* not starting with its base | `validate_floorplan` |
| uniqueness | two *Sites* naming one *Node* on a *Layer* | `validate_floorplan` |
| one object | one *Site* object held in two places, or holding itself | `validate_floorplan` |
| a *Layer*'s root | a *Path*, an origin, an *Orientation* | `validate_floorplan` |
| a *Subdivision* | a name the engine cannot cut by | the reader; `Subdivision(…)` |
| a vertical coupling | a *Layer* with no root, a *Region* with no area, a multiplier negative or not finite | `validate_floorplan` |
| a vertical coupling | *Regions* that overlap, or reach outside the *Outline* | `validate_chip` |

`validate_floorplan` checks every *Layer*, in the order of their names, so the same floorplan
always fails on the same problem. It runs at the end of every read and before every write. A
floorplan built in Julia may pass through states that fail it; the check runs at those
boundaries, not at each `push!`. What needs the tree or the stack, such as a *Path* naming no
*Node*, is checked by `validate_chip(description, floorplan)`, in `CalvanaEngine.Compile`. It
runs every check of both documents, then lists at once every problem it finds between them.

## Writing back

`emit_floorplan` writes a floorplan in its canonical form (see
[Writing a document back](@ref)):

- **The structure survives**: nesting, relative *Paths*, *Templates* and their *Placements*.
- **How a number was arrived at does not.** A *Handle* placement comes back as the origin it
  resolved to; a loop or a variable pitch in a Julia script has no written form. A script is the
  source of a parameterised design, and the document its result.
- **An *Extent* is written as declared**, a *Region* or `boundingbox`, never as computed.
- **Defaults are left out**: no `path:` for an *Unbound* *Site*, no origin of `[0, 0]`, no
  `R0`, no `vertical_coupling:` for a *Layer* without one, and no setting the floorplan does not
  declare.
- **A *Region* is written as its canonical rectangles**: one as four numbers, several as a list.
- **Layers and *Templates* are written in the order of their names.**

## Worked examples

Every `yaml` block below is a whole floorplan, and the package's tests read every one: each must
read, and write back to the same text on a second round.

### Nesting, relative paths, and an unbound frame

The tree has `/S0/C0/CORE_0`, `/S0/C0/CORE_1` and `/S1/HBM_0`.

```yaml
floorplan:
  - layer: DIE
    extent: [0, 0, 50, 30]
    contains:
      - path: /S0/C0
        origin: [2, 2]
        contains:
          - path: CORE_0
            footprint: [0, 0, 4, 6]
          - origin: [11, 0]
            orientation: R90
            contains:
              - path: CORE_1
                footprint: [0, 0, 4, 6]
      - extent: [30, 0, 50, 30]
        contains:
          - path: /S1/HBM_0
            origin: [32, 2]
            footprint: [0, 0, 8, 10]
```

Call the *Sites* A (`/S0/C0`), B (`CORE_0`), C (the *Unbound* one turned `R90`), D (`CORE_1`),
E (the *Unbound* outline) and F (`/S1/HBM_0`).

**Which *Node* each names.**

| *Site* | Base | Its *Path* | Names |
|---|---|---|---|
| A | `/` | `/S0/C0`, absolute | `/S0/C0` |
| B | `/S0/C0`, from A | `CORE_0`, relative | `/S0/C0/CORE_0` |
| C | | none | nothing |
| D | `/S0/C0`, from A: C is passed over | `CORE_1`, relative | `/S0/C0/CORE_1` |
| E | | none | nothing |
| F | `/`: E is *Unbound* | `/S1/HBM_0`, absolute | `/S1/HBM_0` |

**Their *Extents***, innermost first, each in its own *Frame*:

| *Site* | Declared | Holds | *Extent* |
|---|---|---|---|
| B, D | none | a *Footprint* `[0, 0, 4, 6]` | `[0, 0, 4, 6]` |
| C | none | D's *Extent*, D at `(0, 0)` | `[0, 0, 4, 6]` |
| A | none | B's `[0, 0, 4, 6]`, and C's carried into A's *Frame* | `[0, 0, 4, 6]` and `[5, 0, 11, 4]` |
| F | none | a *Footprint* `[0, 0, 8, 10]` | `[0, 0, 8, 10]` |
| E | `[30, 0, 50, 30]` | F at `(32, 2)`: `[32, 2, 40, 12]` | `[30, 0, 50, 30]`, an *Outline* |

C's *Extent* carried into A's *Frame*: `R90` takes `x ∈ [0, 4]`, `y ∈ [0, 6]` to
`x' = -y ∈ [-6, 0]` and `y' = x ∈ [0, 4]`, so `[-6, 0, 0, 4]`; moved by C's origin `(11, 0)`, it
is `[5, 0, 11, 4]`.

**The *Claims***, in the global *Frame*, A's origin being `(2, 2)`:

| *Node* | *Claim* |
|---|---|
| `/S0/C0` | `[2, 2, 6, 8]` and `[7, 2, 13, 6]` |
| `/S0/C0/CORE_0` | `[2, 2, 6, 8]` |
| `/S0/C0/CORE_1` | `[7, 2, 13, 6]` |
| `/S1/HBM_0` | `[32, 2, 40, 12]` |

E's `[30, 0, 50, 30]` is an *Outline*, nobody's *Claim*. B's *Handles* are read on
`[0, 0, 4, 6]`, its *Footprint*; A has none, declaring no *Extent* and having no *Footprint*;
E's are read on `[30, 0, 50, 30]`.

**What would be refused**, and what it says:

| Change | Refused because |
|---|---|
| under A, a *Site* `path: /S0/C1/CORE_1` | its base is `/S0/C0`, which it does not start with: *"on layer \`DIE\`, \`/S0/C1/CORE_1\` does not start with \`/S0/C0\`, the node named by the nearest site above it"* |
| under C, a *Site* `path: /S1/X` | C is passed over, so its base is still `/S0/C0` |
| under E, a *Site* with only `footprint: [0, 0, 1, 1]` | an *Unbound* *Site* occupies nothing: *"… has a footprint and no \`path:\`"* |
| on the *Layer*, a second *Site* `path: /S0/C0` | *"on layer \`DIE\`, two sites name the node \`/S0/C0\`"* |
| on the *Layer*, a *Site* with only `origin: [1, 1]` | it states nothing |
| in Julia, `push!(A, s; handle=WEST, at=EAST)` | A has no *Handles* |

### A template, placed twice by handle, once mirrored

```yaml
vocabulary:
  adjacency_distance: 0.5
floorplan:
  - layer: DIE
    extent: [0, 0, 40, 20]
    contains:
      - path: /S0/CCD_0
        origin: {handle: SOUTH_WEST, at: SOUTH_WEST, offset: [1, 1]}
        from: ccd
      - path: /S0/CCD_1
        origin: {handle: SOUTH_WEST, of: /S0/CCD_0, at: SOUTH_EAST, offset: 2}
        orientation: MY
        from: ccd
templates:
  ccd:
    extent: [0, 0, 14, 13.5]
    contains:
      - path: CORE_0
        footprint: [0.2, 2.5, 3.2, 7.5]
      - path: CORE_1
        footprint: [3.6, 2.5, 6.6, 7.5]
```

- `CCD_0`'s south-west corner goes on the die's, moved by `[1, 1]`: its origin is `(1, 1)`, and
  its *Extent* covers `x` from 1 to 15.
- `CCD_1` is mirrored by `MY`, so its box in the die's axes runs from `-14` to `0` in `x` before
  it is moved, and its `SOUTH_WEST` is that box's south-west corner, `(-14, 0)`. That corner
  goes on `CCD_0`'s `SOUTH_EAST`, `(15, 1)`, moved `2` east: `(17, 1)`. Its origin is therefore
  `(31, 1)`, and its *Extent* covers `x` from 17 to 31, mirrored.
- The cores inside are named `/S0/CCD_0/CORE_0`, `/S0/CCD_1/CORE_0`, and so on: relative *Paths*
  appended to each *Placement*'s.

Written back, the two origins are the numbers they resolved to, and nothing else changes:

```text
      - path: /S0/CCD_0
        origin: [1, 1]
        from: ccd
      - path: /S0/CCD_1
        origin: [31, 1]
        orientation: MY
        from: ccd
```

## What fails, and what it says

Messages name the *Layer* and the *Site*, by its *Path* or as an *Unbound* *Site* of its parent.

| Situation | The message names |
|---|---|
| an unknown section, or an unknown key on a *Layer*, a *Site*, a *Template* or a placement | the keys refused and the keys there are |
| a *Layer* written twice, or with no `layer:` | the *Layer* |
| a value that does not read as its key's: a *Region*, a point, an *Orientation*, a *Handle*, a *Path*, a number | the key, where it is, and what was written |
| a rectangle with its edges the wrong way round | the edges |
| a *Site* stating nothing | the *Site*, and the four keys that would state something |
| a `footprint:` on an *Unbound* *Site* | the *Site*, and that a *Footprint* needs a *Path* |
| an absolute *Path* not starting with its base | the *Path* and the base |
| two *Sites* naming one *Node* on a *Layer* | the *Node* |
| a *Placement* carrying geometry, or `from:` beside `contains:` | the *Site*, and the keys a *Placement* cannot carry |
| a *Template* writing a `path:`, `origin:` or `orientation:` | the *Template* and the key |
| a `from:` naming no *Template*, or *Templates* placed inside each other | the name, or the chain |
| an `of:` naming no sibling, or siblings placed against each other in a cycle | the sibling *Paths* there are, or the chain |
| a *Handle* on a *Site* with no box | the *Site* |
| a number `offset:` other than `0` between *Handles* naming no single direction | both *Handles* |
| a negative `adjacency_distance:` or `tolerance:` | the value |
| an entry of a `vertical_coupling:` without its `region:` or `value:` | the entry and the *Layer* |
| a `vertical_coupling:` on a *Site* | the key, as one a *Site* does not have |
| a `vertical_coupling:` with a *Region* of no area, or a multiplier negative or not finite | the *Region*'s place in the list, the *Layer*, and the value |
| a `subdivision:` the engine cannot cut by | the *Layer* or the *Site*, the name, and the *Subdivisions* it can cut by |

### Checked with the chip document

`validate_chip` reports every problem it finds in one error, headed *the chip document and the
floorplan have N problems*, one line per problem. Once every name is right, it also checks
the rules of the floorplan that need every *Site* of a *Layer* in view at once, which reading
one *Site* at a time cannot, comparing coordinates within the floorplan's tolerance. A
mistake that breaks two of them is reported once.

| Situation | The line names |
|---|---|
| a *Layer* the floorplan draws and the *Stack* does not have | the *Layer*, and the *Stack*'s *Layers* |
| a *Layer* of the *Stack* the floorplan does not draw | the *Layer*, and that it needs an entry with its extent |
| a *Path* naming no *Node* | the *Layer*, the *Path*, the deepest *Node* it reaches and what that *Node* holds |
| a *Footprint* on a *Node* with children | the *Layer*, the *Path*, and the *Nodes* it holds |
| a *Leaf* no *Site* gives a *Footprint* | the *Leaf*, and any *Path* beside it that named no *Node* |
| two *Footprints* on one *Layer* that overlap | the *Layer*, both *Paths*, and the area they share |
| a *Footprint* reaching outside an *Extent* declared by its own *Site* or one naming a *Node* above it | the *Layer*, the *Path*, and the *Node* whose *Extent* it is |
| a *Claim* reaching outside the *Claim* of a *Node* above it | the *Layer* and both *Paths* |
| two *Claims* that overlap where neither *Node* holds the other | the *Layer*, both *Paths*, and the area they share |
| a *Footprint*, a declared *Extent* or an *Unbound* *Site* reaching outside its *Layer*'s *Outline* | the *Layer*, the *Site* by its *Path* or as unbound, and the area outside with the box it lies in |
| on a *Layer* without *Footprints*, two *Sites* whose areas overlap, or one reaching outside the *Site* holding it | the *Layer*, each *Site* by its *Path* or as unbound, the area they share and the box it lies in |
| a *Layer* drawn apart from the *Layer* it rests on | both *Layers* |
| an *Interface* whose `with` names a *Layer* drawn apart from its own | the face, both *Layers* |
| an *Interface* naming no *Layer*, whose *Layer* is drawn apart from every *Layer* its face meets | the face and its *Layer* |
| two *Regions* of a *Layer*'s vertical coupling that overlap | their places in the list, the *Layer*, and the area they share |
| a *Region* of a *Layer*'s vertical coupling reaching outside its *Outline* | its place in the list and the *Layer* |

```@meta
DocTestSetup = nothing
```

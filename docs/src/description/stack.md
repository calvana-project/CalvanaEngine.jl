# The stack

```@meta
DocTestSetup = quote
    using CalvanaEngine
    using CalvanaEngine.Stack: ChipStack, Interface, Layer, Material, elevation, validate_stack
end
```

The [*Stack*](@ref glossary-stack) says how a chip is **built up**: the *Materials* it is made
of, and its *Layers*, each one *Material* at one thickness, resting on another. It says nothing
about the plane: what a *Layer* covers, and what sits on it, is the
[*Floorplan*](@ref glossary-documents)'s layer of the same name.

The stack is written in the chip document, under `materials:` and `stack:`, and read into a
`ChipStack`, the `stack` of the `ChipDescription` that `load_config` returns. Its functions are
in `CalvanaEngine.Stack`.

## Materials

A [*Material*](@ref glossary-stack) is three thermal properties, each a positive number:

| Property | Means |
|---|---|
| `conductivity` | how readily heat flows through it |
| `density` | its mass per unit of volume |
| `specific_heat` | the heat that warms a unit of its mass by one degree |

**They are in SI**: `conductivity` in W/(m·K), `density` in kg/m³ and `specific_heat` in
J/(kg·K). A thickness, like every length in the documents, is in millimetres.

`density` and `specific_heat` may be infinite, written `.inf`. Such a *Material* stores any heat
without warming, which is how an ambient that takes the heat away is written: a *Layer* of it
on top of the heatsink. `conductivity` is finite.

```text
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
```

## Layers

A [*Layer*](@ref glossary-stack) has a name, a *Material*, a thickness, and **exactly one** of
three ways of saying where it sits:

| Written | The layer's bottom is |
|---|---|
| `datum: true` | at *Elevation* `0`: the layer is a *Datum* |
| `on: DIE` | on the top of the layer `DIE` |
| `below: DIE` | its top is against the bottom of the layer `DIE`, so it hangs under it |

A *Stack* may have **several *Datums***. Two dies side by side, with nothing under them the
description needs, are two datums at `0`, whatever their thicknesses. A *Layer* stating none of
the three, or two of them, is refused, naming it; `datum: false` is refused too, since a layer
that is not a *Datum* says what it rests on.

**Where a *Layer* is, is never written.** Its [*Elevation*](@ref glossary-stack), the height of
its bottom face, is found by walking down what it rests on to a *Datum*, adding thicknesses on
the way. A *Layer* hung `below:` another may be at a negative *Elevation*.

## Interfaces

An [*Interface*](@ref glossary-stack) is a thin film on one face of a *Layer*, such as a thermal
paste or a bond line. It adds the resistance and the heat capacity of that much *Material* to the
*Contacts* the face makes, and has no height of its own: no *Elevation* changes for it. A film
thick enough to matter in height is written as a *Layer*.

```text
  - layer: LID
    material: copper
    thickness: 1
    on: CCD_0
    interface:
      - {face: bottom, material: tim_paste, thickness: 0.1}
      - {face: top, with: [HEATSINK], material: grease, thickness: 0.05}
```

- **`face:`** is `top` or `bottom`.
- **`material:`** names a *Material*, and **`thickness:`** is the film's, positive and finite.
- **`with:`** names the *Layers* on the other side of the face whose *Contacts* the film covers.
  Left out, it covers every *Contact* of the face.

**One *Contact*, at most one *Interface*.** A face carrying several names in `with:` which layers
each is for, and two *Interfaces* covering one *Contact*, from one face or from the two faces of
it, are refused.

### Contacts are found, not written

Two *Layers* are in [*Contact*](@ref glossary-stack) where one's top face is at the other's bottom
face: at one *Elevation*, allowing for the rounding of sums of thicknesses. The *Stack* does not
know where its *Layers* lie in the plane, so two faces meeting here need not touch in the
*Floorplan*; that is why `with:` names the *Layers* an *Interface* is for.

## Building and checking a stack

In Julia, *Materials* are written into the stack's table directly, and *Layers* are added with
`push!`, **in any order**: a *Layer* may name a support added after it.

```jldoctest
julia> stack = ChipStack();

julia> stack.materials[:silicon] = Material(; conductivity=150, density=2330, specific_heat=700);

julia> stack.materials[:copper] = Material(; conductivity=400, density=8960, specific_heat=385);

julia> lid = Layer(:LID; material=:copper, thickness=1.0, on=:DIE);

julia> push!(stack, lid, Layer(:DIE; material=:silicon, thickness=0.7, datum=true));

julia> elevation(stack, :LID)
0.7

julia> validate_stack(stack) === stack
true
```

Each value checks what it can alone, `push!` what it can against the stack, and `validate_stack`
what needs every *Layer* in view:

| Checked by | Refuses |
|---|---|
| `Material(…)` | a property that is not positive, and an infinite `conductivity` |
| `Interface(…)` | a face other than `:top` or `:bottom`, a thickness not positive and finite, a layer named twice in `with` |
| `Layer(…)` | a thickness not positive and finite; none, or more than one, of `datum`, `on` and `below`; a layer resting on itself; two *Interfaces* on one face covering one *Contact* |
| `push!(stack, layer)` | a name the stack already holds, and a *Material* it does not hold |
| `validate_stack(stack)` | a support the stack does not hold; *Layers* resting on each other in a cycle; an *Interface* on a face meeting no *Layer*, or naming in `with` one its face does not meet; one *Contact* covered twice |

`validate_stack` runs at the end of every read of a chip document and before every write.
`elevation` refuses a missing support and a cycle too, naming the *Layers*, so it can be asked
of a stack still being built.

## In the chip document

```text
materials:
  <name>: {conductivity: <number>, density: <number>, specific_heat: <number>}
stack:
  - layer: <name>
    material: <material>
    thickness: <number>
    datum: true            # or on: <layer>, or below: <layer>
    interface:             # optional: a list, one mapping each
      - {face: <top or bottom>, with: [<layer>, …], material: <material>, thickness: <number>}
```

**`stack:` entries may be written in any order**; the order they are written in carries nothing.
A single `interface:` mapping, not in a list, is read as a list of one.

### What writing back normalises

- **`materials:`** is written sorted by name, one line each.
- **`stack:`** is written **from the highest *Layer* down**, by *Elevation* and then by name
  where two are at one *Elevation*, so it reads as a cross-section. A tall branch beside a short
  one interleaves with it.
- Each entry writes its name, *Material* and thickness, then `datum: true` or what it rests on,
  then its *Interfaces*, one mapping per line, sorted by face and then by the *Layers* they name.
- A whole number is written as one: `thickness: 1`, not `1.0`. Infinity is written `.inf`.

## A worked example

Two dies as *Datums* on a substrate hung below the first, a lid on the larger die with a paste
under it, a heatsink, and an ambient on top. Written in any order; the writer puts it in the
order below.

```yaml
materials:
  ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
  copper: {conductivity: 400, density: 8960, specific_heat: 385}
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
stack:
  - layer: AMBIENT
    material: ambient
    thickness: 10
    on: HEATSINK
  - layer: HEATSINK
    material: copper
    thickness: 6
    on: LID
  - layer: LID
    material: copper
    thickness: 1
    on: CCD_0
    interface:
      - {face: bottom, material: tim_paste, thickness: 0.1}
  - layer: CCD_0
    material: silicon
    thickness: 0.7
    datum: true
  - layer: IOD
    material: silicon
    thickness: 0.5
    datum: true
  - layer: SUBSTRATE
    material: silicon
    thickness: 1
    below: CCD_0
```

| *Layer* | Rests | *Elevation* | Top face | In *Contact* with |
|---|---|---|---|---|
| `AMBIENT` | on `HEATSINK` | 7.7 | 17.7 | `HEATSINK` |
| `HEATSINK` | on `LID` | 1.7 | 7.7 | `LID`, `AMBIENT` |
| `LID` | on `CCD_0` | 0.7 | 1.7 | `CCD_0`, `HEATSINK` |
| `CCD_0` | *Datum* | 0 | 0.7 | `SUBSTRATE`, `LID` |
| `IOD` | *Datum* | 0 | 0.5 | `SUBSTRATE` |
| `SUBSTRATE` | below `CCD_0` | −1 | 0 | `CCD_0`, `IOD` |

The substrate hangs below `CCD_0`, and its top meets both dies, since both are at `0`: *Contacts*
follow *Elevations*, not what a *Layer* was written against. The lid's paste covers its one
bottom *Contact*, with `CCD_0`. The top of `IOD`, at 0.5, meets nothing: a real gap under a lid
at 0.7, found rather than hidden.

The same stack with a paste on top of the heatsink and no ambient above it:

```yaml
materials:
  copper: {conductivity: 400, density: 8960, specific_heat: 385}
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
  tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
stack:
  - layer: HEATSINK
    material: copper
    thickness: 6
    on: LID
    interface:
      - {face: top, material: tim_paste, thickness: 0.1}
  - layer: LID
    material: copper
    thickness: 1
    on: CCD_0
  - layer: CCD_0
    material: silicon
    thickness: 0.7
    datum: true
```

```text
ArgumentError: the top face of layer `HEATSINK` carries an interface, and meets no layer
```

## What fails, and what it says

| Situation | The message names |
|---|---|
| a property missing, not a number, not positive, or an infinite conductivity | the *Material* and the property |
| a stack entry with no `layer:` | that it names no *Layer* |
| an unknown key in a *Material*, a stack entry or an *Interface* | the keys refused and the keys there are |
| a thickness not positive and finite | the *Layer* and the value |
| none, or two, of `datum:`, `on:` and `below:`, or `datum: false` | the *Layer* |
| a *Layer* written twice | the name |
| a *Material* no entry of `materials:` defines | the *Layer*, the *Material*, and the *Materials* there are |
| a support no entry writes | the *Layer* and the support |
| *Layers* resting on each other in a cycle | the chain, `A → B → A` |
| an *Interface* on a face meeting no *Layer* | the face and the *Layer* |
| a `with:` naming a *Layer* the face does not meet, or one not in the stack | the face and the *Layer* named |
| one *Contact* covered by two *Interfaces* | both *Layers* of the *Contact* and the two carrying them |

```@meta
DocTestSetup = nothing
```

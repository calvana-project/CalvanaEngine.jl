# Future features

Everything on the other pages describes what the package does. This page gathers, in one place,
what it does not do yet: features planned, and questions still open. Nothing here is a promise
of a date or of a form.

## Joining the two documents

Compile reads a *Description* and its *Floorplan* together, and is not built. These checks wait
for it, since each needs both documents, or the tree beside the floorplan:

- every *Path* in a floorplan names a *Node* of the tree;
- a `footprint:` is on a *Leaf* only;
- a *Site*'s `subdivision:` names a *Subdivision* the chip document declares;
- every floorplan *Layer* is a *Layer* of the *Stack*, and every *Layer* of the *Stack* has an
  outline in the floorplan;
- the *Footprints* of two *Leaves* on one *Layer* do not overlap;
- a *Leaf*'s *Footprint* lies inside every *Extent* declared above it;
- every *Leaf* has a *Footprint* on some *Layer*;
- *Claims* are nested or disjoint, following the tree.

Also at compile: cutting *Footprints* and *Outlines* into *Tiles*, finding which *Tiles* are in
*Contact* across *Layers*, and treating a *Layer* of infinite heat capacity as a fixed
temperature.

## The tree

- **Templates in the tree.** A subtree written once and placed several times, as the floorplan's
  `templates:` and `from:` do for geometry. Both words are already reserved.
- **Several named trees** in one chip document.
- **`assign:`**, setting any *Attribute* on the *Nodes* a *Selection* names: "every node with
  `class: core` has `power_model: cmos_7nm`". Its place in the precedence of domains is fixed,
  above the tree.
- **Mixed or none.** A *Node* whose *Leaves* are on different *Domains* reports `nothing`, as a
  *Node* on no *Domain* does; telling the two apart.
- **Display names**: the shortest unambiguous end of a *Path*, or a `label`.
- **Parameters on a declaration**, such as a *Subdivision* written with its grid,
  `{strategy: grid, nx: 2}`, rather than a bare name defined in engine code.
- **Difference and intersection of *Selections***, beside the union `|`.

## Documents

- **Importing other YAML files**, to split a document or share a section between documents.
- **Overriding a YAML merge key** (`<<: *anchor`, then a key it merged): refused today as a
  key written twice, while a merge that overrides nothing is read.
- **Comments kept** through a round trip.

## The stack and the thermal model

- **Units**: a declared unit for *Coordinates*, thicknesses and *Material* properties.
- **Boundaries**: convection from a heatsink, and where heat leaves the chip, written as such
  rather than as a *Layer* of an ambient *Material*.
- **Anisotropic conductivity**: a *Material* conducting differently across and along a *Layer*.
- **A *Material* varying within a *Layer***, such as a substrate under a die.
- **An *Interface* of no thickness.**
- **Where an *Interface*'s heat capacity goes**, and whether it changes only conduction.

## The floorplan and geometry

- **Placements that follow their neighbours**: a *Handle* placement kept as written and resolved
  at compile, so that a *Site* placed against a sibling moves when the sibling does.
- **A process-wide *Tolerance*** read by the geometry's comparisons, beside the one a floorplan
  declares.
- **Shapes other than the *Rect***, and the segment between two points.
- **What an *Extent* means**: the area a *Node*'s power is spread over, where two *Claims* may
  overlap, or the unpopulated silicon a *Node* owns, where they may not.
- **How unclaimed area is cut up**, and its heat capacity.

## Beyond the description

Compile, the runtime, power models, workloads, sensors and plotting.

# Future features

Everything on the other pages describes what the package does. This page gathers, in one place,
what it does not do yet: features planned, and questions still open. Nothing here is a promise
of a date or of a form.

## Joining the two documents

`validate_chip`, in `CalvanaEngine.Compile`, checks the names that join the two documents. These
checks, which compare the regions of a *Floorplan*, are still to come:

- the *Footprints* of two *Leaves* on one *Layer* do not overlap;
- a *Leaf*'s *Footprint* lies inside every *Extent* declared above it;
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
- ***Subdivisions* an author defines**, such as a grid of any size, beside the ones the
  engine defines.
- **Difference and intersection of *Selections***, beside the union `|`.

## Documents

- **Importing other YAML files**, to split a document or share a section between documents.
- **Overriding a YAML merge key** (`<<: *anchor`, then a key it merged): refused today as a
  key written twice, while a merge that overrides nothing is read.
- **Comments kept** through a round trip.

## The stack and the thermal model

- **Units**: a unit other than the millimetre for *Coordinates* and thicknesses, declared in the
  document, and units carried by the numbers themselves.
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

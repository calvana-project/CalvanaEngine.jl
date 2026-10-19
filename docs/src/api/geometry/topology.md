```@meta
CurrentModule = CalvanaEngine
```

# Geometry — topology

Two questions about where regions lie relative to each other. Both take regions by position in
a vector and answer by position, so nothing here knows what a region stands for.

| | Facing: [`find_adjacency`](@ref CalvanaEngine.Geometry.find_adjacency) | Overlap: [`find_overlap`](@ref CalvanaEngine.Geometry.find_overlap) |
|:--- |:--- |:--- |
| Regions | all in one plane | in two planes, one above the other |
| What it measures | a length: how long two sides face each other, and across what gap | an area: how much of one region lies over the other |
| One row | `a, b, axis, at, span, gap, label` | `a, b, shared` |
| What compile builds from it | heat flowing sideways, within a [*Layer*](@ref glossary-stack) | heat flowing up and down, between *Layers* |
| Example | a core and a cache side by side face each other for 3, across a gap of 1 | a core under a heat spreader shares its whole area with it |

The label of a facing row, an [`EdgeType`](@ref CalvanaEngine.Geometry.EdgeType), is what the thermal model
reads to choose a formula: a part covering both [*Faces*](@ref glossary-plane) whole is one-dimensional conduction,
and a part covering one *Face* whole calls for spreading or constriction.

## Directions

`x` increases to the east and `y` to the north, as for every
[`AARect`](@ref CalvanaEngine.Geometry.AARect). A facing row is always ordered the same way. `a` is the
region at the smaller coordinate along the row's `axis`: the west one of two regions side by
side (`X_AXIS`), the south one of two stacked (`Y_AXIS`). `b` lies east or north of it. `at`
is the coordinate of `a`'s side, so `b`'s side is at `at + gap`. The order is fixed, not an
option.

## Internal helpers

```@autodocs
Modules = [Main.CalvanaEngine.Geometry]
Public = false
Pages = ["geometry/topology/facing.jl", "geometry/topology/overlap.jl"]
```

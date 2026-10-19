# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _Cells

What [`_split`](@ref) returns: the shapes of the *Tiles*, by *Layer*, each *Leaf*'s under
`leaves` and each *Outline*'s under `layers`.
"""
const _Cells = @NamedTuple{
    leaves::Dict{Symbol,Vector{Pair{NodePath,Vector{AARegion}}}},
    layers::Dict{Symbol,Vector{AARegion}},
}

"""
    _split(flat::FlatFloorplan) -> _Cells

Cut `flat` into the shapes of its *Tiles*, one shape per *Tile*, kept apart by what the
*Tiles* come from:

- **`leaves`** holds, for each *Layer* with *Footprints*, each *Leaf*'s *Path* paired with
  the cells its *Footprint* is cut into, in the order of the *Layer*'s `FlatSite`s. A
  *Footprint* is cut by the *Subdivision* its own *Site* states, and is one cell where it
  states none.
- **`layers`** holds, for each *Layer* without *Footprints*, the cells its *Outline* is cut
  into by the *Subdivision* of its root, one cell where it has none.

The cells of one *Footprint* or *Outline* are in the order [`cut`](@ref
CalvanaEngine.Description.Floorplan.cut) gives them. Checks nothing: a *Site* with a
*Footprint* is taken to name a *Leaf*, which link checks first.
"""
function _split(flat::FlatFloorplan)::_Cells
    leaves = Dict{Symbol,Vector{Pair{NodePath,Vector{AARegion}}}}()
    layers = Dict{Symbol,Vector{AARegion}}()
    for (layer, sites) in flat.sites
        placed = Pair{NodePath,Vector{AARegion}}[]
        for site in sites
            footprint = site.footprint
            footprint === nothing && continue
            # A Footprint is cut whole, even where it is two separate shapes.
            push!(placed, site.path => _cells(site.subdivision, footprint))
        end
        if isempty(placed)
            layers[layer] = _cells(flat.subdivisions[layer], flat.outlines[layer])
        else
            leaves[layer] = placed
        end
    end
    return (; leaves, layers)
end

"""
    _cells(subdivision, region::AARegion) -> Vector{AARegion}

Return the cells `subdivision` cuts `region` into, or `region` alone where `subdivision` is
`nothing`.
"""
_cells(::Nothing, region::AARegion) = [region]
_cells(subdivision::Subdivision, region::AARegion) = cut(subdivision, region)

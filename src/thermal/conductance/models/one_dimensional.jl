# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    OneDimensional()

A conductance model in which heat flows in one dimension between the centres of two
*Tiles*, each a lumped temperature, half of each *Tile*'s thickness on a vertical edge. Pass
it to [`build_thermal`](@ref CalvanaEngine.Thermal.build_thermal) as `conductance=OneDimensional()`;
[`PathToBoundary`](@ref) is the default.

- **Lateral:** from `a`'s centroid to its *Face*, across the gap, and on to `b`'s centroid,
  through the *Layer*'s *Material*: `g = k t span / (d_a + gap + d_b)`, with `k` and `t` the
  *Layer*'s conductivity and thickness, and `d_a`, `d_b` each centroid's distance to its
  *Face*. The edge's `label` is not read: every facing is treated as if it covered both
  *Faces* whole, so heat squeezing into a narrower *Face* meets no extra resistance.
- **Vertical:** in series through the upper half of `a`, the *Interface* where the *Contact*
  has one, and the lower half of `b`: `g = shared / (h_a + t_i / k_i + h_b)`, with
  `h = t / (2 c k)` for a *Tile* of thickness `t`, conductivity `k` and `coupling` `c`. A
  *Tile* held at a fixed temperature adds no half: its temperature is held at its *Face*,
  so the *Material* of an ambient *Layer* above a heatsink takes no part.

!!! warning "Its vertical rule may change"
    Where a `coupling` enters the series, and where a fixed temperature is held, are
    provisional: a later release may move either, and with it the conductance of any
    vertical edge with a `coupling` other than `1` or a *Tile* held at a fixed temperature.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal.Conductance: OneDimensional, vertical_conductance

julia> tile(thickness, conductivity) = (; centroid=(0.0, 0.0), area=1e-6, thickness,
           conductivity, density=1.0, specific_heat=1.0, coupling=1.0, boundary=false);

julia> silicon, copper = tile(7e-4, 150.0), tile(5e-3, 400.0);

julia> edge = (; a=1, b=2, shared=1.6e-5);

julia> round(vertical_conductance(OneDimensional(), edge, silicon, copper, nothing); digits=3)
1.864

julia> paste = (; thickness=1e-4, conductivity=5.0);

julia> round(vertical_conductance(OneDimensional(), edge, silicon, copper, paste); digits=3)
0.56
```
"""
struct OneDimensional <: AbstractConductanceModel end

function lateral_conductance(::OneDimensional, edge, a, b)
    along = edge.axis == X_AXIS ? 1 : 2
    d_a = edge.at - a.centroid[along]
    d_b = b.centroid[along] - (edge.at + edge.gap)
    return a.conductivity * a.thickness * edge.span / (d_a + edge.gap + d_b)
end

function vertical_conductance(::OneDimensional, edge, a, b, interface)
    film = isnothing(interface) ? 0.0 : interface.thickness / interface.conductivity
    return edge.shared / (_half(a) + film + _half(b))
end

"""
    _half(tile) -> Float64

Return the resistance of half of `tile`'s thickness, per unit of *Area*, in K·m²/W, scaled
by its `coupling`; `0.0` for a *Tile* held at a fixed temperature.
"""
function _half(tile)
    # TEMPORARY, by design. Two choices here are placeholders until the vertical rule is
    # settled with the conductance models that will replace this one:
    # - the coupling divides the Tile's own half, so two Tiles' multipliers never need a
    #   rule to combine them; whether it should scale the interface, or the whole path,
    #   instead is open;
    # - a Tile at a fixed temperature contributes nothing, holding the temperature at its
    #   face rather than at its centre, so an ambient's thickness and conductivity act as
    #   no hidden convection resistance until a convection boundary can be written.
    tile.boundary && return 0.0
    return tile.thickness / (2 * tile.coupling * tile.conductivity)
end

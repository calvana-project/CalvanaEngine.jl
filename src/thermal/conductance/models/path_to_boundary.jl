# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    PathToBoundary(; origin=1.0, destination=0.0)

The conductance model [`build_thermal`](@ref CalvanaEngine.Thermal.build_thermal) uses unless told
otherwise: vertically, heat leaves a *Tile*, the origin, and crosses its whole thickness on
the way to a fixed temperature; laterally, it flows as in [`OneDimensional`](@ref).

- **Vertical:** `g = shared / (origin r_o + t_i / k_i + destination r_d)`, with
  `r = t / (c k)` the resistance of a *Tile*'s whole thickness `t`, conductivity `k` and
  `coupling` `c`, per unit of *Area*, and `t_i / k_i` the *Interface*'s where the *Contact*
  has one. The origin is the lower *Tile*, or the upper where the lower is held at a fixed
  temperature; a *Tile* held at a fixed temperature adds no resistance.
- **The weights** share the two *Tiles*' resistances out: `origin=1, destination=0`, the
  default, counts the lower *Tile* whole and the upper not at all, so in a stack cooled from
  above each *Layer*'s thickness is crossed once, on the edge above it. `origin=0.8,
  destination=0.2` mixes the two.
- **Lateral:** across the *Layer*, centroid to centroid, as [`OneDimensional`](@ref).

!!! warning "Every fixed temperature is assumed to lie above"
    The origin is chosen by height alone. In a stack held at a fixed temperature below, a
    *Layer* between the two is counted from the wrong side, and with the default weights its
    thickness enters twice on one path and not at all on the other.

# Errors

Throws `ArgumentError` where a weight is negative or not finite, or both are zero.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal.Conductance: PathToBoundary, vertical_conductance

julia> tile(thickness, conductivity) = (; centroid=(0.0, 0.0), area=1e-6, thickness,
           conductivity, density=1.0, specific_heat=1.0, coupling=1.0, boundary=false);

julia> die, sink = tile(7e-4, 150.0), tile(5e-3, 400.0);

julia> edge = (; a=1, b=2, shared=1.6e-5);

julia> paste = (; thickness=1e-4, conductivity=5.0);

julia> round(vertical_conductance(PathToBoundary(), edge, die, sink, paste); digits=3)
0.649

julia> mixed = PathToBoundary(; origin=0.8, destination=0.2);

julia> round(vertical_conductance(mixed, edge, die, sink, paste); digits=3)
0.61
```
"""
struct PathToBoundary <: AbstractConductanceModel
    "The weight on the origin *Tile*'s resistance."
    origin::Float64
    "The weight on the other *Tile*'s resistance."
    destination::Float64
end

function PathToBoundary(; origin::Real=1.0, destination::Real=0.0)
    for (name, weight) in ((:origin, origin), (:destination, destination))
        (isfinite(weight) && weight >= 0) || throw(
            ArgumentError(
                "`$(name)` is $(weight); a weight must be finite and not negative"
            ),
        )
    end
    origin + destination > 0 || throw(
        ArgumentError("`origin` and `destination` are both zero, so no Tile is crossed")
    )
    return PathToBoundary(Float64(origin), Float64(destination))
end

function lateral_conductance(::PathToBoundary, edge, a, b)
    return lateral_conductance(OneDimensional(), edge, a, b)
end

function vertical_conductance(model::PathToBoundary, edge, a, b, interface)
    # TEMPORARY, by design: the origin is chosen by height, which assumes the fixed
    # temperature lies above. Telling each Tile which side its boundary is on, from the
    # stack, would make the choice right for a chip cooled from below as well.
    origin, destination = a.boundary ? (b, a) : (a, b)
    film = isnothing(interface) ? 0.0 : interface.thickness / interface.conductivity
    resistance =
        _weighted(model.origin, origin) + film + _weighted(model.destination, destination)
    return edge.shared / resistance
end

"""
    _weighted(weight::Float64, tile) -> Float64

Return `weight` times the resistance of `tile`'s whole thickness, `0.0` where `weight` is
zero, whatever the *Tile*'s `coupling`.
"""
function _weighted(weight::Float64, tile)
    # A coupling of 0 makes the resistance infinite, and `0 * Inf` is `NaN`: a side that
    # takes no part takes none whatever its coupling.
    iszero(weight) && return 0.0
    return weight * _whole(tile)
end

"""
    _whole(tile) -> Float64

Return the resistance of `tile`'s whole thickness, per unit of *Area*, in K·m²/W, scaled by
its `coupling`: `Inf` for a `coupling` of `0`, and `0.0` for a *Tile* held at a fixed
temperature.
"""
function _whole(tile)
    # TEMPORARY, by design: the coupling divides the Tile's own resistance, as in
    # `OneDimensional`, until it is settled which term a coupling scales.
    tile.boundary && return 0.0
    return tile.thickness / (tile.coupling * tile.conductivity)
end

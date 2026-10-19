# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ChipFloorplan(; layers, vertical_coupling, adjacency_distance=Inf, tolerance=nothing)

A chip's *Floorplan*: for each *Layer* of its *Stack*, by the *Layer*'s name, the root
[`Site`](@ref) holding everything placed on that *Layer*.

A *Layer*'s root is an *Unbound* *Site* at the global origin: its *Frame* is the *Frame*
every *Layer* shares, and a *Region* it declares as its *Extent* is the *Layer*'s *Outline*.
On a *Layer* without *Footprints*, such as a heatsink's, the root's *Subdivision* cuts that
*Outline* into *Tiles*. On a *Layer* with *Footprints* the root takes none: a *Subdivision*
cuts only the *Footprint* of the *Site* that states it, and is not inherited.

- **`vertical_coupling`** holds, by a *Layer*'s name, *Regions* of that *Layer* paired with
  a multiplier on the vertical conduction through them, `region => value`. Outside every
  *Region* the multiplier is `1`, as it is on a *Layer* with no entry. It belongs to the
  *Layer*, not to the *Sites* on it: a *Tile* takes the value of the area it covers,
  whichever *Site* it comes from.
- **`adjacency_distance`** is the largest distance at which two *Footprints* still count as
  adjacent; `Inf` means no cap.
- **`tolerance`** is the *Tolerance* this *Floorplan* declares for its comparisons, or
  `nothing` where it declares none.

Left out, `layers` and `vertical_coupling` are empty. Each keyword is also a field of the
same name. Throws `ArgumentError` for a negative or
`NaN` distance or tolerance; [`validate_floorplan`](@ref) checks the rest.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 50, 30));

julia> push!(floorplan.layers[:DIE], Site(; path="/S0/CORE_0", footprint=AARect(0, 0, 3, 5)));

julia> floorplan.vertical_coupling[:DIE] = [AARegion(AARect(0, 0, 10, 10)) => 3];

julia> floorplan.vertical_coupling[:DIE]
1-element Vector{Pair{AARegion, Float64}}:
 AARegion(AARect(0.0, 0.0, 10.0, 10.0)) => 3.0

julia> floorplan.adjacency_distance
Inf
```
"""
struct ChipFloorplan
    "Each *Layer*'s root *Site*, by the *Layer*'s name."
    layers::Dict{Symbol,Site}
    "Each *Layer*'s *Regions* with their multiplier on vertical conduction, by the *Layer*'s name."
    vertical_coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}}
    "The largest distance at which two *Footprints* count as adjacent; `Inf` for no cap."
    adjacency_distance::Coordinate
    "The *Tolerance* declared for this *Floorplan*'s comparisons, or `nothing` where none is."
    tolerance::Union{Nothing,Coordinate}

    # Validates: the arguments are the fields, so a check in an outer constructor would leave
    # the generated one as a way around it.
    function ChipFloorplan(
        layers::Dict{Symbol,Site},
        vertical_coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}},
        adjacency_distance::Real,
        tolerance::Union{Nothing,Real},
    )
        adjacency_distance >= 0 || throw(
            ArgumentError(
                "`adjacency_distance` is a distance, so it cannot be negative or NaN; " *
                "got $(adjacency_distance)",
            ),
        )
        (tolerance === nothing || tolerance >= 0) ||
            throw(ArgumentError("`tolerance` cannot be negative or NaN; got $(tolerance)"))
        return new(layers, vertical_coupling, adjacency_distance, tolerance)
    end
end

function ChipFloorplan(;
    layers::Dict{Symbol,Site}=Dict{Symbol,Site}(),
    vertical_coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}}=Dict{
        Symbol,Vector{Pair{AARegion,Coordinate}}
    }(),
    adjacency_distance::Real=Inf,
    tolerance::Union{Nothing,Real}=nothing,
)
    return ChipFloorplan(layers, vertical_coupling, adjacency_distance, tolerance)
end

# One function for every check that needs a whole layer, rather than one site, in view: a
# site knows neither its parent nor the sites around it, so these can only run from the top.
# Building a floorplan in code may pass through states that fail it, so it runs at the
# boundaries instead: when a document is read, before one is written, and before compile.
"""
    validate_floorplan(floorplan::ChipFloorplan) -> ChipFloorplan

Check the *Sites* and the vertical coupling of every *Layer* of `floorplan`, and return
`floorplan`.

These are the checks that need a whole *Layer* in view, which adding one *Site* at a time
cannot make. *Layers* are checked in the order of their names, so the same *Floorplan*
always fails on the same problem.
[`parse_floorplan`](@ref CalvanaEngine.Description.Format.parse_floorplan) runs it on every
document it reads, and
[`emit_floorplan`](@ref CalvanaEngine.Description.Format.emit_floorplan) before it writes.

# Errors

Throws `ArgumentError`, naming the *Layer* and the *Site*:

- for a *Layer*'s root with a *Path*, an origin other than the global origin, or an
  *Orientation* other than `R0`;
- for one *Site* object held in two places, or a *Site* that holds itself, however deeply;
- for a *Site* that states nothing: no *Footprint*, no *Extent*, no *Site* held and no
  *Template*;
- for a *Footprint* on a *Site* that names no *Node*;
- for an absolute *Path* that does not start with the *Path* of the *Node* named by the
  nearest *Site* above it;
- for two *Sites* on one *Layer* naming one *Node*;
- for a *Subdivision* on a *Site* with no *Footprint* of its own, or on the root of a
  *Layer* with *Footprints*, since it would cut nothing;
- for a vertical coupling on a *Layer* `floorplan` has no root for, a *Region* in it with
  no area, or a multiplier that is negative, infinite or `NaN`.

Whether two *Regions* of one *Layer*'s vertical coupling overlap, and whether each lies
inside the *Layer*'s *Outline*, needs a *Tolerance*, and is checked by `validate_chip`.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> die = floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 20, 20));

julia> chiplet = Site(; path="/S0/C0", extent=AARect(0, 0, 10, 10));

julia> push!(die, chiplet);

julia> push!(chiplet, Site(; path="/S0/C1/CORE_1", footprint=AARect(0, 0, 4, 6)));

julia> validate_floorplan(floorplan)
ERROR: ArgumentError: on layer `DIE`, `/S0/C1/CORE_1` does not start with `/S0/C0`, the node named by the nearest site above it
[...]
```
"""
function validate_floorplan(floorplan::ChipFloorplan)
    held = Base.IdSet{Site}()
    checked = Base.IdSet{Site}()
    for layer in sort!(collect(keys(floorplan.layers)))
        root = floorplan.layers[layer]
        _check_root(layer, root)
        _check_held!(held, checked, Site[], root, layer)
        named = Dict{NodePath,Site}()
        _check_site!(named, root, NodePath(Symbol[], true), layer)
        _check_cuts(layer, root)
    end
    for layer in sort!(collect(keys(floorplan.vertical_coupling)))
        _check_coupling(floorplan, layer)
    end
    return floorplan
end

"""
    _check_coupling(floorplan::ChipFloorplan, layer::Symbol)

Validate the vertical coupling `floorplan` writes on `layer`: the *Layer* has a root, and
each *Region* has area and a multiplier that is finite and not negative.
"""
function _check_coupling(floorplan::ChipFloorplan, layer::Symbol)
    haskey(floorplan.layers, layer) || throw(
        ArgumentError(
            "the vertical coupling names layer `$(layer)`, which the floorplan does not " *
            "draw; give the layer an entry, or remove its coupling",
        ),
    )
    for (index, (region, value)) in enumerate(floorplan.vertical_coupling[layer])
        here = "region $(index) of the vertical coupling of layer `$(layer)`"
        isempty(region) &&
            throw(ArgumentError("$(here) has no area, so it couples nothing"))
        (isfinite(value) && value >= 0) || throw(
            ArgumentError(
                "$(here) has a multiplier of $(value); it multiplies a conductance, so it " *
                "must be finite and not negative",
            ),
        )
    end
    return nothing
end

# A subdivision cuts the footprint of the site it is written on, or, on a layer's root where
# the layer has no footprints, the layer's outline. It does not reach the sites below, so
# anywhere else it would be a line that looks meaningful and does nothing.
"""
    _check_cuts(layer::Symbol, root::Site)

Validate that every *Site* on `layer` that states a *Subdivision* has a *Footprint* of its
own, and that `root`, the *Layer*'s root, states one only where the *Layer* has no
*Footprints*.
"""
function _check_cuts(layer::Symbol, root::Site)
    (root.subdivision === nothing || !_has_footprint(root)) || throw(
        ArgumentError(
            "layer `$(layer)` has a subdivision and footprints; a layer's subdivision cuts " *
            "its outline, which makes no tiles where the layer has footprints, so write " *
            "the subdivision on the site of each footprint it should cut",
        ),
    )
    _check_site_cuts(layer, root)
    return nothing
end

"""
    _check_site_cuts(layer::Symbol, site::Site)

Validate that every *Site* below `site` on `layer` that states a *Subdivision* has a
*Footprint* of its own.
"""
function _check_site_cuts(layer::Symbol, site::Site)
    for child in geometry(site).contains
        source = geometry(child)
        (source.subdivision === nothing || source.footprint !== nothing) || throw(
            ArgumentError(
                "on layer `$(layer)`, $(_describe(child)) has a subdivision and no " *
                "footprint, so it cuts nothing; a subdivision cuts only the footprint of " *
                "the site it is written on, and is not inherited by the sites below",
            ),
        )
        _check_site_cuts(layer, child)
    end
    return nothing
end

"""
    _has_footprint(site::Site) -> Bool

Return whether `site`, or any *Site* below it, has a *Footprint*.
"""
function _has_footprint(site::Site)
    source = geometry(site)
    return source.footprint !== nothing || any(_has_footprint, source.contains)
end

"""
    _check_root(layer::Symbol, root::Site)

Validate that `root` can be the root of `layer`: it names no *Node* and its *Frame* is the
global one.
"""
function _check_root(layer::Symbol, root::Site)
    problem = if root.path !== nothing
        "a path, `$(string(root.path))`; a layer names no node"
    elseif root.origin != Point(0, 0)
        "an origin, $(root.origin); a layer's frame is the global one"
    elseif root.orientation !== R0
        "an orientation, `$(Symbol(root.orientation))`; a layer's frame is the global one"
    else
        return nothing
    end
    return throw(ArgumentError("the root of layer `$(layer)` has $(problem)"))
end

"""
    _check_held!(held, checked, expanding::Vector{Site}, site::Site, layer::Symbol)

Validate that `site`, and every *Site* below it, is held in one place only, adding each to
`held`, and that no *Template* is placed inside itself.

A *Template*'s own *Sites* are visited once, the first time one of its *Placements* is
reached, and recorded in `checked`; `expanding` holds the *Templates* being visited,
outermost first.
"""
function _check_held!(
    held::Base.IdSet{Site},
    checked::Base.IdSet{Site},
    expanding::Vector{Site},
    site::Site,
    layer::Symbol,
)
    site in held && throw(
        ArgumentError(
            "on layer `$(layer)`, $(_describe(site)) is held in two places, or holds " *
            "itself; add a copy, or a placement of a template, instead",
        ),
    )
    push!(held, site)
    for child in site.contains
        _check_held!(held, checked, expanding, child, layer)
    end
    site.from === nothing && return nothing
    source = geometry(site)
    any(open -> open === source, expanding) && throw(
        ArgumentError("on layer `$(layer)`, $(_describe(source)) is placed inside itself"),
    )
    source in checked && return nothing
    push!(checked, source)
    push!(expanding, source)
    for child in source.contains
        _check_held!(held, checked, expanding, child, layer)
    end
    pop!(expanding)
    return nothing
end

"""
    _check_site!(named::Dict{NodePath,Site}, site::Site, base::NodePath, layer::Symbol)

Validate `site` and every *Site* below it on `layer`, where `base` is the *Path* of the
*Node* named by the nearest *Site* above `site` that names one, `/` where none does, and
record in `named` each *Node* named.

The *Sites* are expected to form a tree, as [`_check_held!`](@ref) checks first.
"""
function _check_site!(named::Dict{NodePath,Site}, site::Site, base::NodePath, layer::Symbol)
    source = geometry(site)
    states =
        site.from !== nothing ||
        source.footprint !== nothing ||
        source.extent !== nothing ||
        !isempty(source.contains)
    states || throw(
        ArgumentError(
            "on layer `$(layer)`, $(_describe(site)) under `$(string(base))` states " *
            "nothing: give it a footprint, an extent, a site to hold or a template",
        ),
    )
    path = site.path
    if path === nothing
        source.footprint === nothing || throw(
            ArgumentError(
                "on layer `$(layer)`, an unbound site under `$(string(base))` has a " *
                "footprint; a footprint is what a node occupies, so give the site the " *
                "node's path",
            ),
        )
    elseif path.absolute
        _startswith(path, base) || throw(
            ArgumentError(
                "on layer `$(layer)`, `$(string(path))` does not start with " *
                "`$(string(base))`, the node named by the nearest site above it",
            ),
        )
    end
    here = _named(site, base)
    if path !== nothing
        haskey(named, here) && throw(
            ArgumentError("on layer `$(layer)`, two sites name the node `$(string(here))`"),
        )
        named[here] = site
    end
    for child in source.contains
        _check_site!(named, child, here, layer)
    end
    return nothing
end

"""
    _named(site::Site, base::NodePath) -> NodePath

Return the *Path* of the *Node* `site` names, read from `base`, the *Node* named by the
nearest *Site* above it, or `base` itself for an *Unbound* *Site*.

Checks nothing: [`_check_site!`](@ref) checks that an absolute *Path* starts with `base`.
"""
function _named(site::Site, base::NodePath)
    path = site.path
    path === nothing && return base
    path.absolute && return path
    return NodePath(vcat(base.segments, path.segments), true)
end

"""
    _startswith(path::NodePath, base::NodePath) -> Bool

Return whether `base`'s segments are the first segments of `path`, compared whole: `/S0/C1`
starts with `/S0` and not with `/S0/C`.
"""
function _startswith(path::NodePath, base::NodePath)
    return length(path) >= length(base) &&
           first(path.segments, length(base)) == base.segments
end

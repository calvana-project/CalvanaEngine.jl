# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ChipFloorplan(; layers=Dict{Symbol,Site}(), adjacency_distance=Inf, tolerance=nothing)

A chip's floorplan: for each layer of its stack, by the layer's name, the root [`Site`](@ref)
holding everything placed on that layer.

A layer's root is an unbound site at the global origin: its frame is the frame every layer
shares, and a region it declares as its extent is the layer's outline. On a layer holding no
site that names a node, such as a heatsink's, the root's subdivision cuts that outline into
tiles.

- **`adjacency_distance`** is the largest distance at which two footprints still count as
  adjacent; `Inf` means no cap.
- **`tolerance`** is the tolerance this floorplan declares for its comparisons, or `nothing`
  where it declares none.

Throws `ArgumentError` for a negative or `NaN` distance or tolerance.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 50, 30));

julia> push!(floorplan.layers[:DIE], Site(; path="/S0/CORE_0", footprint=AARect(0, 0, 3, 5)));

julia> floorplan.adjacency_distance
Inf
```
"""
struct ChipFloorplan
    "Each layer's root site, by the layer's name."
    layers::Dict{Symbol,Site}
    "The largest distance at which two footprints count as adjacent; `Inf` for no cap."
    adjacency_distance::Coordinate
    "The tolerance declared for this floorplan's comparisons, or `nothing` where none is."
    tolerance::Union{Nothing,Coordinate}

    # Validates: the arguments are the fields, so a check in an outer constructor would leave
    # the generated one as a way around it.
    function ChipFloorplan(
        layers::Dict{Symbol,Site}, adjacency_distance::Real, tolerance::Union{Nothing,Real}
    )
        adjacency_distance >= 0 || throw(
            ArgumentError(
                "`adjacency_distance` is a distance, so it cannot be negative or NaN; " *
                "got $(adjacency_distance)",
            ),
        )
        (tolerance === nothing || tolerance >= 0) ||
            throw(ArgumentError("`tolerance` cannot be negative or NaN; got $(tolerance)"))
        return new(layers, adjacency_distance, tolerance)
    end
end

function ChipFloorplan(;
    layers::Dict{Symbol,Site}=Dict{Symbol,Site}(),
    adjacency_distance::Real=Inf,
    tolerance::Union{Nothing,Real}=nothing,
)
    return ChipFloorplan(layers, adjacency_distance, tolerance)
end

# One function for every check that needs a whole layer, rather than one site, in view: a
# site knows neither its parent nor the sites around it, so these can only run from the top.
# Building a floorplan in code may pass through states that fail it, so it runs at the
# boundaries instead: when a document is read, before one is written, and before compile.
"""
    validate_floorplan(floorplan::ChipFloorplan) -> ChipFloorplan

Check the sites of every layer of `floorplan`, and return `floorplan`.

These are the checks that need a whole layer in view, which adding one site at a time
cannot make. Layers are checked in the order of their names, so the same floorplan always
fails on the same problem. [`parse_floorplan`](@ref CalvanaEngine.Description.Format.parse_floorplan)
runs it on every document it reads, and
[`emit_floorplan`](@ref CalvanaEngine.Description.Format.emit_floorplan) before it writes.

# Errors

Throws `ArgumentError`, naming the layer and the site:

- for a layer's root with a path, an origin other than the global origin, or an
  orientation other than `R0`;
- for one site object held in two places, or a site that holds itself, however deeply;
- for a site that states nothing: no footprint, no extent, no site held and no template;
- for a footprint on a site that names no node;
- for an absolute path that does not start with the path of the node named by the nearest
  site above it;
- for two sites on one layer naming one node;
- for a layer's root with a subdivision, on a layer holding a site that names a node.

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
        (root.subdivision === nothing || isempty(named)) || throw(
            ArgumentError(
                "layer `$(layer)` has a subdivision and holds sites naming nodes; a " *
                "layer's subdivision cuts the extent of a layer whose tiles come from no " *
                "node, so give it to the sites instead",
            ),
        )
    end
    return floorplan
end

"""
    _check_root(layer::Symbol, root::Site)

Validate that `root` can be the root of `layer`: it names no node and its frame is the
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

Validate that `site`, and every site below it, is held in one place only, adding each to
`held`, and that no template is placed inside itself.

A template's own sites are visited once, the first time one of its placements is reached,
and recorded in `checked`; `expanding` holds the templates being visited, outermost first.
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

Validate `site` and every site below it on `layer`, where `base` is the path of the node
named by the nearest site above `site` that names one, `/` where none does, and record in
`named` each node named.

The sites are expected to form a tree, as [`_check_held!`](@ref) checks first.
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
    here = if path === nothing
        source.footprint === nothing || throw(
            ArgumentError(
                "on layer `$(layer)`, an unbound site under `$(string(base))` has a " *
                "footprint; a footprint is what a node occupies, so give the site the " *
                "node's path",
            ),
        )
        base
    elseif path.absolute
        _startswith(path, base) || throw(
            ArgumentError(
                "on layer `$(layer)`, `$(string(path))` does not start with " *
                "`$(string(base))`, the node named by the nearest site above it",
            ),
        )
        path
    else
        NodePath(vcat(base.segments, path.segments), true)
    end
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
    _startswith(path::NodePath, base::NodePath) -> Bool

Return whether `base`'s segments are the first segments of `path`, compared whole: `/S0/C1`
starts with `/S0` and not with `/S0/C`.
"""
function _startswith(path::NodePath, base::NodePath)
    return length(path) >= length(base) &&
           first(path.segments, length(base)) == base.segments
end

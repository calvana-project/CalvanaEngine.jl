# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Written here rather than in `Floorplan` so that one module owns the YAML quoting rules. A
# second copy of `_scalar` is the retyped-vocabulary defect in another costume: it would agree
# with this one until the day the rules change, and nothing would catch the disagreement.

"""
    emit_floorplan(layers) -> String
    emit_floorplan(layer::Floorplan.Layer) -> String

Render the layers and everything on them as a floorplan YAML document.

The floorplan is its own document, with its own entry point: `floorplan:` holds the layers,
and `templates:` holds every reusable unit any placement refers to.

- **Sites are written as authored** — nesting, relative paths and template references all
  survive. What does not survive is how the numbers were arrived at: a loop, a variable pitch
  and a handle placement have no authored form, so a script is the source of a parameterised
  design and this document is its artifact.
- **Defaults are omitted.** An origin of `[0, 0]`, an orientation of `R0` and a vertical
  coupling of `1` are left out, so a document says what was set.
- **A region is written as its rectangles** — one as four numbers, several as a list of four.
  The four are `west`, `south`, `east`, `north`, in that order.

# Errors

- `ArgumentError` naming a site that has no path. Geometry with no path is legitimate while
  building — it is what gets plotted — and at emit it is a leaf that would contribute nothing.
- `ArgumentError` naming a path held by two sites. The compiled map is single-valued, so two
  sites on one path is one of them silently overwriting the other.
- `ArgumentError` naming a unit that is placed but never named. A template's name is what a
  placement refers to, and the author gives it rather than the emitter inventing one.

!!! warning "Comments in a source document are not preserved"
    Nothing here reads a document, so this writes a new one rather than updating one.

# Examples
```jldoctest
julia> plane = Floorplan.Layer(:DIE_0; extent=Floorplan.Footprint(Floorplan.AARect(0, 0, 8, 8)));

julia> push!(plane, Floorplan.Footprint(Floorplan.AARect(0, 0, 3, 5)); path="S0/CORE_0");

julia> print(emit_floorplan(plane))
floorplan:
  - layer: DIE_0
    extent: [0, 0, 8, 8]
    contains:
      - path: S0/CORE_0
        footprint: [0, 0, 3, 5]
```

See also [`parse_floorplan`](@ref) and [`emit_config`](@ref).
"""
function emit_floorplan(layers::AbstractVector{Floorplan.Layer})
    templates = Floorplan.Site[]
    for layer in layers
        _collect_templates!(templates, layer.contains)
        _check_paths(layer)
    end
    io = IOBuffer()
    println(io, FLOORPLAN_SECTION, ":")
    for layer in layers
        _emit_layer(io, layer)
    end
    if !isempty(templates)
        println(io, TEMPLATES_SECTION, ":")
        for unit in templates
            println(io, "  ", _scalar(_template_name(unit)), ":")
            _emit_body(io, unit, 2)
        end
    end
    return String(take!(io))
end

emit_floorplan(layer::Floorplan.Layer) = emit_floorplan(Floorplan.Layer[layer])

"""
    _emit_layer(io::IO, layer::Floorplan.Layer)

Write one layer as an entry of the `floorplan:` list, with its root sites under it.
"""
function _emit_layer(io::IO, layer::Floorplan.Layer)
    println(io, "  - ", LAYER_KEY, ": ", _scalar(String(layer.name)))
    covered = layer.extent
    covered === nothing || println(io, "    ", EXTENT_KEY, ": ", _emit_region(covered))
    isempty(layer.contains) && return nothing
    println(io, "    ", CONTAINS_KEY, ":")
    for site in layer.contains
        _emit_site(io, site, 3)
    end
    return nothing
end

"""
    _template_name(site::Floorplan.Site) -> String

Return the name a placement spells when it refers to `site`.

Throws `ArgumentError` where the unit was never named. The author names a reusable unit; a
name the emitter derived instead would change whenever a placement was deleted.
"""
function _template_name(site::Floorplan.Site)
    named = site.name
    named === nothing && throw(
        ArgumentError(
            "a placed unit has no name, so nothing can refer to it; give it a `name` when " *
            "it is built",
        ),
    )
    return String(named)
end

"""
    _collect_templates!(found::Vector{Site}, sites) -> Vector{Site}

Gather every unit the sites below `sites` are uses of, outermost first and each once.

Throws `ArgumentError` naming a unit that is placed without having been named, because the
name is what the emitted reference spells.
"""
function _collect_templates!(found::Vector{Floorplan.Site}, sites)
    for site in sites
        source = Floorplan.template(site)
        if source !== nothing
            _template_name(source)
            any(held -> held === source, found) || push!(found, source)
            _collect_templates!(found, source.contains)
        end
        _collect_templates!(found, site.contains)
    end
    return found
end

"""
    _check_paths(layer::Floorplan.Layer)

Throw `ArgumentError` unless every site under `layer` is bound, to a path no other site holds.
"""
function _check_paths(layer::Floorplan.Layer)
    seen = Dict{String,Bool}()
    _check_paths!(seen, layer.contains, String[])
    return nothing
end

"""
    _check_paths!(seen::Dict{String,Bool}, sites, prefix::Vector{String})

Walk `sites`, accumulating each one's path onto `prefix` and recording where it lands.
"""
function _check_paths!(seen::Dict{String,Bool}, sites, prefix::Vector{String})
    for site in sites
        bound = site.path
        bound === nothing && throw(
            ArgumentError(
                "a site under `$(string("/", join(prefix, "/")))` has no path, so it names " *
                "no tree node; bind it or leave it out",
            ),
        )
        segments = String[String(segment) for segment in bound.segments]
        here = bound.absolute ? segments : vcat(prefix, segments)
        key = string("/", join(here, "/"))
        if !isempty(segments)
            haskey(seen, key) && throw(
                ArgumentError(
                    "two sites are bound to `$(key)`; the compiled map holds one site per " *
                    "path, so the second would replace the first",
                ),
            )
            seen[key] = true
        end
        _check_paths!(seen, Floorplan.geometry(site).contains, here)
    end
    return nothing
end

"""
    _emit_site(io::IO, site::Floorplan.Site, depth::Int)

Write one site as a list entry, indented for `depth`, with its children under it.
"""
function _emit_site(io::IO, site::Floorplan.Site, depth::Int)
    pad = "  "^depth
    println(io, pad, "- ", PATH_KEY, ": ", _scalar(string(site.path)))
    return _emit_body(io, site, depth + 1)
end

"""
    _emit_body(io::IO, site::Floorplan.Site, depth::Int)

Write every field of `site` other than its path, indented for `depth`.

Fields are written in the order the format declares them, and a field holding its default is
left out.
"""
function _emit_body(io::IO, site::Floorplan.Site, depth::Int)
    pad = "  "^depth
    site.origin == Floorplan.Point(0, 0) ||
        println(io, pad, ORIGIN_KEY, ": ", _emit_point(site.origin))
    site.orientation === Floorplan.R0 ||
        println(io, pad, ORIENTATION_KEY, ": ", Symbol(site.orientation))
    claimed = site.extent
    claimed === nothing || println(io, pad, EXTENT_KEY, ": ", _emit_region(claimed))
    occupied = site.footprint
    occupied === nothing || println(io, pad, FOOTPRINT_KEY, ": ", _emit_region(occupied))
    split = site.subdivision
    split === nothing ||
        println(io, pad, SUBDIVISION_KEY, ": ", _scalar(String(split.name)))
    site.vertical_coupling == 1 ||
        println(io, pad, VERTICAL_COUPLING_KEY, ": ", _emit_number(site.vertical_coupling))
    source = Floorplan.template(site)
    source === nothing || println(io, pad, FROM_KEY, ": ", _scalar(_template_name(source)))
    if !isempty(site.contains)
        println(io, pad, CONTAINS_KEY, ":")
        for child in site.contains
            _emit_site(io, child, depth + 1)
        end
    end
    return nothing
end

"""
    _emit_number(value::Real) -> String

Render a coordinate, dropping a trailing `.0` from a whole number.

`[6, 1.5]` reads as it was written; `[6.0, 1.5]` is the same value spelled as the storage
happens to hold it.
"""
function _emit_number(value::Real)
    isinteger(value) && isfinite(value) && return string(Int(value))
    return string(value)
end

"""
    _emit_point(point::Floorplan.Point) -> String

Render a point as the flow pair `[x, y]`.
"""
function _emit_point(point::Floorplan.Point)
    return string("[", _emit_number(point.x), ", ", _emit_number(point.y), "]")
end

"""
    _emit_rect(rect::Floorplan.AARect) -> String

Render a rectangle as the flow list `[west, south, east, north]`.
"""
function _emit_rect(rect::Floorplan.AARect)
    parts = (rect.west, rect.south, rect.east, rect.north)
    return string("[", join((_emit_number(part) for part in parts), ", "), "]")
end

"""
    _emit_region(region::Floorplan.Footprint) -> String

Render a region as its rectangles — four numbers for one, a flow list of them for several.

A region is normalised when it is built, so which rectangles appear is a property of the
region and not of how it was drawn.
"""
function _emit_region(region::Floorplan.Footprint)
    parts = Floorplan.rects(region)
    length(parts) == 1 && return _emit_rect(only(parts))
    return string("[", join((_emit_rect(part) for part in parts), ", "), "]")
end

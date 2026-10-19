# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The writer for the floorplan: it turns a `ChipFloorplan` back into the YAML document that
# `parse_floorplan` reads, printing the YAML itself for the reasons the chip description's
# writer gives.

"""
    emit_floorplan(floorplan::ChipFloorplan) -> String

Render `floorplan` as a *Floorplan* document.

- **Sites are written as built**: nesting, relative *Paths* and *Template* references all
  survive. How the numbers were arrived at does not: a loop, a variable pitch and a *Handle*
  placement have no written form, so a script is the source of a parameterised design and
  this document is its artifact.
- **Layers are written in the order of their names**, and *Templates* likewise.
- **Defaults are left out**, so a document says what was set: a *Site*'s *Path* where it has
  none, an origin of `[0, 0]`, an *Orientation* of `R0`, and the *Floorplan*'s settings where
  it declares none. A *Layer*'s vertical coupling is written where `floorplan` holds an entry
  for the *Layer*, in the order of its *Regions*.
- **An *Extent* is written as declared**, a *Region* or `boundingbox`, never as computed, so
  an *Extent* that follows what a *Site* holds still follows it after a round trip.
- **A *Region* is written as its rectangles**: one as the four numbers `[west, south, east,
  north]`, several as a list of them.

# Errors

Throws `ArgumentError`, before writing anything:

- for whatever makes the *Sites* of a *Layer* something that cannot be read back or
  compiled: a *Layer*'s root with a *Path*, an origin or an *Orientation*; a *Site* that
  states nothing; an *Unbound* *Site* with a *Footprint*; an absolute *Path* that does not
  start with the *Path* of the *Node* above it; two *Sites* naming one *Node* on a *Layer*;
  one *Site* held in two places; a *Subdivision* on a *Site* with no *Footprint* of its own,
  or on the root of a *Layer* with *Footprints*; a vertical coupling on a *Layer* with no
  root, or with a *Region* of no area or a multiplier that is negative or not finite;
- for a *Layer*'s root that is a *Placement* of a *Template*, which a *Layer* does not
  write;
- for a *Template* with no name, two *Templates* with one name, and a *Template* carrying a
  *Path*, an origin or an *Orientation*, which its *Placements* carry.

!!! warning "Comments in a source document are not preserved"
    Nothing here reads a document, so this writes a new one rather than updating one.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> die = floorplan.layers[:DIE_0] = Site(; extent=AARect(0, 0, 8, 8));

julia> push!(die, Site(; path="/S0/CORE_0", footprint=AARect(0, 0, 3, 5)));

julia> print(emit_floorplan(floorplan))
floorplan:
  - layer: DIE_0
    extent: [0, 0, 8, 8]
    contains:
      - path: /S0/CORE_0
        footprint: [0, 0, 3, 5]
```

See also [`parse_floorplan`](@ref) and [`emit_config`](@ref).
"""
function emit_floorplan(floorplan::ChipFloorplan)
    validate_floorplan(floorplan)
    templates = _templates(floorplan)
    io = IOBuffer()
    for role in keys(Grammar.FLOORPLAN_DOCUMENT)
        _FLOORPLAN_WRITERS[role](io, floorplan, templates)
    end
    return String(take!(io))
end

"""
    _emit_floorplan_vocabulary(io::IO, floorplan::ChipFloorplan, templates)

Write `vocabulary:` with the settings `floorplan` declares, or nothing where it declares
none: an *Adjacency distance* that is finite, and a *Tolerance* that is set.
"""
function _emit_floorplan_vocabulary(io::IO, floorplan::ChipFloorplan, _)
    words = Grammar.FLOORPLAN_VOCABULARY
    settings = Tuple{Symbol,String}[]
    isfinite(floorplan.adjacency_distance) &&
        push!(settings, (words.adjacency_distance, _emit(floorplan.adjacency_distance)))
    tolerance = floorplan.tolerance
    tolerance === nothing || push!(settings, (words.tolerance, _emit(tolerance)))
    isempty(settings) && return nothing
    println(io, Grammar.FLOORPLAN_DOCUMENT.vocabulary, ":")
    for (word, text) in settings
        println(io, "  ", word, ": ", text)
    end
    return nothing
end

"""
    _emit_layers(io::IO, floorplan::ChipFloorplan, templates)

Write `floorplan:`, one entry per *Layer* in the order of their names, each with its
*Outline*, its *Subdivision*, its vertical coupling and the *Sites* on it.

Throws `ArgumentError` for a root that is a *Placement* of a *Template*, which a *Layer*
entry does not write.
"""
function _emit_layers(io::IO, floorplan::ChipFloorplan, _)
    words = Grammar.LAYER
    println(io, Grammar.FLOORPLAN_DOCUMENT.floorplan, ":")
    isempty(floorplan.layers) && println(io, "  []")
    for name in sort!(collect(keys(floorplan.layers)))
        root = floorplan.layers[name]
        root.from === nothing || throw(
            ArgumentError(
                "the root of layer `$(name)` is a placement of a template, which a layer " *
                "does not write; place the template on a site of the layer instead",
            ),
        )
        println(io, "  - ", words.name, ": ", _emit(name))
        outline = root.extent
        outline === nothing || println(io, "    ", words.extent, ": ", _emit(outline))
        split = root.subdivision
        split === nothing || println(io, "    ", words.subdivision, ": ", _emit(split))
        coupling = get(floorplan.vertical_coupling, name, nothing)
        coupling === nothing || _emit_coupling(io, coupling)
        isempty(root.contains) && continue
        println(io, "    ", words.contains, ":")
        for site in root.contains
            _emit_site(io, site, "      - ", "        ")
        end
    end
    return nothing
end

"""
    _emit_coupling(io::IO, coupling::Vector{Pair{AARegion,Coordinate}})

Write a *Layer* entry's `vertical_coupling:`, one entry per *Region* in the order held,
each with its multiplier.
"""
function _emit_coupling(io::IO, coupling::Vector{Pair{AARegion,Coordinate}})
    words = Grammar.COUPLING
    println(
        io, "    ", Grammar.LAYER.vertical_coupling, ":", isempty(coupling) ? " []" : ""
    )
    for (region, value) in coupling
        println(io, "      - ", words.region, ": ", _emit(region))
        println(io, "        ", words.value, ": ", _emit(value))
    end
    return nothing
end

"""
    _emit_templates(io::IO, floorplan::ChipFloorplan, templates::Vector{Site})

Write `templates:`, one body per *Template*, or nothing where there are none.
"""
function _emit_templates(io::IO, ::ChipFloorplan, templates::Vector{Site})
    isempty(templates) && return nothing
    println(io, Grammar.FLOORPLAN_DOCUMENT.templates, ":")
    for body in templates
        println(io, "  ", _emit(something(body.name)), ":")
        _emit_site(io, body, "    ", "    ")
    end
    return nothing
end

"""
    _emit_site(io::IO, site::Site, lead::AbstractString, pad::AbstractString)

Write `site`'s fields in the grammar's order, the first line opening with `lead` and the
rest with `pad`, and the *Sites* it holds as a `contains:` list below them.

A field holding its default is left out.
"""
function _emit_site(io::IO, site::Site, lead::AbstractString, pad::AbstractString)
    words = Grammar.SITE
    lines = Tuple{Symbol,String}[]
    # Each field is bound before it is tested: a site is mutable, so a second read of the
    # field is not known to hold what the first one tested.
    path = site.path
    path === nothing || push!(lines, (words.path, _emit(path)))
    site.origin == Point(0, 0) || push!(lines, (words.origin, _emit(site.origin)))
    site.orientation === R0 || push!(lines, (words.orientation, _emit(site.orientation)))
    declared = site.extent
    declared === nothing || push!(lines, (words.extent, _emit(declared)))
    occupied = site.footprint
    occupied === nothing || push!(lines, (words.footprint, _emit(occupied)))
    split = site.subdivision
    split === nothing || push!(lines, (words.subdivision, _emit(split)))
    source = template(site)
    source === nothing || push!(lines, (words.template, _emit(something(source.name))))
    isempty(site.contains) || push!(lines, (words.contains, ""))
    for (index, (word, text)) in enumerate(lines)
        println(io, index == 1 ? lead : pad, word, ":", isempty(text) ? "" : " " * text)
    end
    for child in site.contains
        _emit_site(io, child, pad * "  - ", pad * "    ")
    end
    return nothing
end

"""
    _templates(floorplan::ChipFloorplan) -> Vector{Site}

Return every *Template* a *Site* of `floorplan` is a *Placement* of, each once, in the order
of their names.

# Errors

Throws `ArgumentError`:

- for a *Template* with no name, which a *Placement* could not refer to;
- for two *Templates* with one name, which would read back as one;
- for a *Template* with a *Path*, an origin or an *Orientation*, which its *Placements*
  carry.
"""
function _templates(floorplan::ChipFloorplan)
    found = Site[]
    for name in sort!(collect(keys(floorplan.layers)))
        _collect_templates!(found, floorplan.layers[name].contains)
    end
    for unit in found
        unit.name === nothing && throw(
            ArgumentError(
                "a template has no name, so no placement can refer to it; give it a " *
                "`name` when it is built",
            ),
        )
        twins = count(other -> other.name === unit.name, found)
        twins == 1 || throw(
            ArgumentError(
                "$(twins) different templates are named `$(unit.name)`, and a document " *
                "would read them back as one; give each its own name",
            ),
        )
        (unit.path === nothing && unit.origin == Point(0, 0) && unit.orientation === R0) ||
            throw(
                ArgumentError(
                    "the template `$(unit.name)` has a path, an origin or an " *
                    "orientation, which its placements carry and a document does not write",
                ),
            )
    end
    return sort!(found; by=unit -> String(something(unit.name)))
end

"""
    _collect_templates!(found::Vector{Site}, sites) -> Vector{Site}

Add to `found` every *Template* the *Sites* below `sites` are *Placements* of, each object
once, following the *Templates*' own *Templates* and the *Sites* they hold.
"""
function _collect_templates!(found::Vector{Site}, sites)
    for site in sites
        source = template(site)
        if source !== nothing && !any(held -> held === source, found)
            push!(found, source)
            _collect_templates!(found, (source,))
        end
        _collect_templates!(found, site.contains)
    end
    return found
end

"""
    _FLOORPLAN_WRITERS

The writer of each *Floorplan* document section, by the role of the section in
`Grammar.FLOORPLAN_DOCUMENT`.

[`emit_floorplan`](@ref) walks `Grammar.FLOORPLAN_DOCUMENT` and looks each section up here,
so the grammar's order is the order written.
"""
const _FLOORPLAN_WRITERS = (
    vocabulary=_emit_floorplan_vocabulary, floorplan=_emit_layers, templates=_emit_templates
)

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The reader builds through the public constructive API, `Site` and `push!`, so that a handle
# written in a document and a handle written in a script resolve through one piece of
# arithmetic, and a document can say nothing a script cannot.

"""
    parse_floorplan(text::AbstractString) -> ChipFloorplan

Build the *Floorplan* written in `text`.

A *Floorplan* is its own document, read without a tree: it names tree *Nodes* by *Path*, and
a *Path* is syntax until something resolves it. It has three sections, any of which may be
absent: `vocabulary:` holds the *Floorplan*'s own settings, `floorplan:` its *Layers*, and
`templates:` the reusable units that `from:` names.

- **A *Handle* origin is resolved as it is read**, to the point it names, exactly as a
  script placing the same *Site* resolves it at the moment of the call. What survives a read
  is the structure, nesting, relative *Paths* and *Template* references, and not the
  sentence a *Coordinate* was arrived at by.
- **`of:` names a sibling in the same `contains:` list**, by the *Path* it is written with,
  and defaults to the parent. Siblings are added in the order their `of:` references
  require, whatever order they are written in.
- **A left-out field takes its default**: no *Path*, which makes the *Site* *Unbound*, an
  origin of `[0, 0]` and an *Orientation* of `R0`; a *Layer* with no `vertical_coupling:`
  has a multiplier of `1` everywhere.

# Errors

Throws `ArgumentError` for:

- a document that is not a mapping of sections, an unknown section or key, or a key written
  twice in one mapping;
- two *Layers* with one name, or a *Layer* entry with no `layer:`;
- a value that does not read as what its key holds: a *Region*, a point, an *Orientation*, a
  *Handle*, a *Path*, a number;
- an entry of a `vertical_coupling:` without its `region:` or its `value:`, a *Region* in it
  with no area, or a multiplier that is negative;
- a *Site* stating nothing, or an *Unbound* *Site* with a *Footprint*;
- an absolute *Path* that does not start with the *Path* of the *Node* named by the nearest
  *Site* above it, or two *Sites* on one *Layer* naming one *Node*;
- a *Placement* carrying anything but a *Path*, an origin and an *Orientation*;
- a *Template* writing a *Path*, an origin or an *Orientation*, which its *Placements*
  carry;
- a `from:` naming no *Template*, or *Templates* placing each other in a cycle;
- an `of:` naming no sibling, or siblings placed against each other in a cycle;
- anything `Site` or `push!` refuses.

# Examples
```jldoctest
julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE_0
           extent: [0, 0, 8, 8]
           contains:
             - path: /S0/CORE_0
               footprint: [0, 0, 3, 5]
       \"\"\");

julia> only(floorplan.layers[:DIE_0].contains).path
NodePath("/S0/CORE_0")
```

See also [`emit_floorplan`](@ref) and [`load_floorplan`](@ref).
"""
function parse_floorplan(text::AbstractString)
    return _read_floorplan(_as_document(_parse_yaml(text), "a floorplan"))
end

"""
    load_floorplan(path::AbstractString) -> ChipFloorplan

Build the *Floorplan* written in the file at `path`.

Reads the file and then behaves as [`parse_floorplan`](@ref). Throws `SystemError` if `path`
cannot be opened.
"""
function load_floorplan(path::AbstractString)
    return _read_floorplan(_as_document(_load_yaml(path), "a floorplan"))
end

# One registry threaded through the whole read, because a template may be reached from a layer
# or from inside another template and both must arrive at the same site: two placements that
# built one template each would be written as two templates.
"""
    _Templates(section)

The *Templates* of a *Floorplan* document, each built the first time a `from:` names it and
kept, so every *Placement* of one records the same *Site*.
"""
struct _Templates
    "Each *Template*'s body as the document wrote it, by name."
    bodies::Dict{String,Any}
    "The *Templates* already built, by name."
    built::Dict{String,Site}
    "The *Templates* being built, outermost first, for the message naming a cycle."
    building::Vector{String}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function _Templates(
        bodies::Dict{String,Any}, built::Dict{String,Site}, building::Vector{String}
    )
        return new(bodies, built, building)
    end
end

function _Templates(section)
    section === nothing &&
        return _Templates(Dict{String,Any}(), Dict{String,Site}(), String[])
    entries = _as_mapping(section, "`$(Grammar.FLOORPLAN_DOCUMENT.templates)`")
    bodies = Dict{String,Any}(String(name) => body for (name, body) in entries)
    return _Templates(bodies, Dict{String,Site}(), String[])
end

"""
    _read_floorplan(document::AbstractDict) -> ChipFloorplan

Build a *Floorplan* from a document that YAML has already read into a dictionary.

A missing section counts as empty, so the empty document is a *Floorplan* with no *Layers*.
The result is checked with `validate_floorplan` before it is returned.

Throws `ArgumentError` for an unknown section, for two *Layers* with one name, and whatever
the readers of the settings, the *Layers* and the *Sites*, and `validate_floorplan`, throw.
"""
function _read_floorplan(document::AbstractDict)
    sections = Grammar.FLOORPLAN_DOCUMENT
    _check_keys(document, sections, "a floorplan", "section")
    settings = _read_floorplan_vocabulary(
        get(document, String(sections.vocabulary), nothing)
    )
    here = "the floorplan's `$(sections.vocabulary)`"
    floorplan = _within(() -> ChipFloorplan(; settings...), here)
    templates = _Templates(get(document, String(sections.templates), nothing))
    top = "`$(sections.floorplan)`"
    for entry in _as_list(get(document, String(sections.floorplan), []), top)
        (; name, root, coupling) = _read_layer(entry, templates)
        haskey(floorplan.layers, name) && throw(
            ArgumentError(
                "$(top) writes the layer `$(name)` twice; a layer is written once, with " *
                "everything on it",
            ),
        )
        floorplan.layers[name] = root
        coupling === nothing || (floorplan.vertical_coupling[name] = coupling)
    end
    return validate_floorplan(floorplan)
end

"""
    _read_floorplan_vocabulary(section) -> NamedTuple

Return a *Floorplan*'s `vocabulary:` section as the keywords of `ChipFloorplan`, holding
only the settings it declares.

Throws `ArgumentError` for a section that is not a mapping, an unknown key, and a setting
that is not a number.
"""
function _read_floorplan_vocabulary(section)
    section === nothing && return (;)
    words = Grammar.FLOORPLAN_VOCABULARY
    here = "the floorplan's `$(Grammar.FLOORPLAN_DOCUMENT.vocabulary)`"
    entries = _as_mapping(section, here)
    _check_keys(entries, words, here, "key")
    declared = (role => _field(Real, entries, word, here) for (role, word) in pairs(words))
    return (; (setting for setting in declared if setting.second !== nothing)...)
end

"""
    _read_layer(entry, templates::_Templates) -> NamedTuple

Return one `layer:` entry as `(; name, root, coupling)`: its name, its root *Site* with
everything on it, and its vertical coupling, or `nothing` where it writes none.

The root is an *Unbound* *Site* at the global origin whose declared *Extent* is the
*Layer*'s *Outline*, and whose *Subdivision*, if written, cuts that *Outline* into *Tiles*.

Throws `ArgumentError` for an entry that is not a mapping, an unknown key, and an entry with
no `layer:` name, and whatever [`_read_coupling`](@ref) throws.
"""
function _read_layer(entry, templates::_Templates)
    words = Grammar.LAYER
    body = _as_mapping(entry, "an entry of `$(Grammar.FLOORPLAN_DOCUMENT.floorplan)`")
    _check_keys(body, words, "a layer", "key")
    haskey(body, String(words.name)) || throw(
        ArgumentError(
            "an entry of `$(Grammar.FLOORPLAN_DOCUMENT.floorplan)` has no " *
            "`$(words.name):`, so it names no layer of the stack",
        ),
    )
    name = _read(Symbol, body[String(words.name)], "the `$(words.name):` of a layer")
    context = "layer `$(name)`"
    written = get(body, String(words.extent), nothing)
    extent = if written === nothing
        nothing
    else
        _read_extent(written, "the `$(words.extent):` of $(context)")
    end
    subdivision = _field(Subdivision, body, words.subdivision, context)
    root = _within(() -> Site(; extent=extent, subdivision=subdivision), context)
    _read_contains!(root, get(body, String(words.contains), nothing), templates, context)
    written = get(body, String(words.vertical_coupling), nothing)
    coupling = written === nothing ? nothing : _read_coupling(written, context)
    return (; name, root, coupling)
end

"""
    _read_coupling(section, context::AbstractString) -> Vector{Pair{AARegion,Coordinate}}

Return a *Layer*'s `vertical_coupling:` list, `context` naming the *Layer*, as its
*Regions* paired with their multipliers, in the order written.

Throws `ArgumentError` for a section that is not a list, an entry that is not a mapping or
writes an unknown key, and an entry without its `region:` or its `value:`, or with one
that does not read as a *Region* or a number.
"""
function _read_coupling(section, context::AbstractString)
    words = Grammar.COUPLING
    here = "the `$(Grammar.LAYER.vertical_coupling):` of $(context)"
    coupling = Pair{AARegion,Coordinate}[]
    for (index, entry) in enumerate(_as_list(section, here))
        place = "entry $(index) of $(here)"
        body = _as_mapping(entry, place)
        _check_keys(body, words, place, "key")
        region = _required(AARegion, body, words.region, place)
        value = _required(Real, body, words.value, place)
        push!(coupling, region => Coordinate(value))
    end
    return coupling
end

"""
    _read_contains!(parent::Site, section, templates::_Templates, context::AbstractString)

Read a `contains:` list into `parent`, each *Site* added where its origin says.

A *Site* placed against a sibling with `of:` is added after that sibling, so the list is
added in the order its `of:` references require and otherwise in the order written.

Throws `ArgumentError` for an `of:` naming no sibling, siblings placed against each other in
a cycle, two siblings written with one *Path*, and whatever reading a *Site* throws.
"""
function _read_contains!(
    parent::Site, section, templates::_Templates, context::AbstractString
)
    section === nothing && return nothing
    entries = [
        _read_site(entry, templates, context) for
        entry in _as_list(section, "the `$(Grammar.SITE.contains):` of $(context)")
    ]
    for index in _placement_order(entries, context)
        (; site, handle, of, at, offset) = entries[index]
        target = of === nothing ? nothing : entries[_sibling(entries, of, context)].site
        _within(
            () -> push!(parent, site; handle=handle, of=target, at=at, offset=offset),
            _describe_entry(site, context),
        )
    end
    return nothing
end

"""
    _read_site(entry, templates::_Templates, context::AbstractString) -> NamedTuple

Build the *Site* one entry of a `contains:` list writes, with the *Sites* it holds, and
return it with its *Handle* placement: `(; site, handle, of, at, offset)`, `of` being the
*Path* the entry names its target by, or `nothing`.

# Errors

Throws `ArgumentError` for:

- an entry that is not a mapping, or an unknown key;
- a value that does not read as what its key holds;
- `contains:` beside `from:`, and anything else `Site` refuses beside it;
- a *Site* that states nothing, or that has a *Footprint* and no *Path*.
"""
function _read_site(entry, templates::_Templates, context::AbstractString)
    words = Grammar.SITE
    body = _as_mapping(entry, "a site of $(context)")
    _check_keys(body, words, "a site of $(context)", "key")
    path = _field(NodePath, body, words.path, context)
    here = if path === nothing
        "an unbound site of $(context)"
    else
        "`$(string(path))` of $(context)"
    end
    origin = get(body, String(words.origin), nothing)
    placement = if origin isa AbstractDict
        _read_placement(origin, here)
    else
        (; handle=nothing, of=nothing, at=nothing, offset=nothing)
    end
    source = _field(String, body, words.template, here)
    if source !== nothing && haskey(body, String(words.contains))
        throw(
            ArgumentError(
                "$(here) writes both `$(words.template):` and `$(words.contains):`; a " *
                "placement holds what its template holds",
            ),
        )
    end
    position = if origin === nothing || origin isa AbstractDict
        Point(0, 0)
    else
        _read(Point, origin, "the `$(words.origin):` of $(here)")
    end
    fields = _site_fields(body, here)
    from = source === nothing ? nothing : _template(templates, source)
    site = _within(() -> Site(; path=path, origin=position, fields..., from=from), here)
    _read_contains!(site, get(body, String(words.contains), nothing), templates, here)
    _check_states(site, here)
    (footprint(site) === nothing || haspath(site)) || throw(
        ArgumentError(
            "$(here) has a footprint and no `$(words.path):`; a footprint is what a node " *
            "occupies, so give the site the node's path",
        ),
    )
    return (; site, placement...)
end

"""
    _site_fields(body::AbstractDict, context::AbstractString) -> NamedTuple

Return the fields of a *Site*'s own geometry and *Frame* that `body` writes, as keywords of
`Site`: its *Orientation*, *Extent*, *Footprint* and *Subdivision*, each left out where the
document leaves it out.
"""
function _site_fields(body::AbstractDict, context::AbstractString)
    words = Grammar.SITE
    extent = get(body, String(words.extent), nothing)
    fields = (
        orientation=_field(Orientation, body, words.orientation, context),
        extent=if extent === nothing
            nothing
        else
            _read_extent(extent, "the `$(words.extent):` of $(context)")
        end,
        footprint=_field(AARegion, body, words.footprint, context),
        subdivision=_field(Subdivision, body, words.subdivision, context),
    )
    return (; (field for field in pairs(fields) if field.second !== nothing)...)
end

"""
    _check_states(site::Site, context::AbstractString)

Validate that `site`, as one entry of a document, states something: a *Footprint*, an
*Extent*, a *Site* it holds, or a *Template*.

Throws `ArgumentError` naming `context` otherwise.
"""
function _check_states(site::Site, context::AbstractString)
    words = Grammar.SITE
    states =
        template(site) !== nothing ||
        footprint(site) !== nothing ||
        site.extent !== nothing ||
        !isempty(site.contains)
    states || throw(
        ArgumentError(
            "$(context) states nothing: give it a `$(words.footprint):`, an " *
            "`$(words.extent):`, a `$(words.contains):` or a `$(words.template):`",
        ),
    )
    return nothing
end

"""
    _read_placement(origin::AbstractDict, context::AbstractString) -> NamedTuple

Return the *Handle* form of an `origin:` as `(; handle, of, at, offset)`, `of` being the
*Path* of the sibling it names, or `nothing` for the parent.

Throws `ArgumentError` for an unknown key and for a value that does not read as a *Handle*,
a *Path*, or an offset: a pair or a number.
"""
function _read_placement(origin::AbstractDict, context::AbstractString)
    words = Grammar.PLACEMENT
    here = "the `$(Grammar.SITE.origin):` of $(context)"
    _check_keys(origin, words, here, "key")
    offset = get(origin, String(words.offset), nothing)
    return (;
        handle=_field(Handle, origin, words.handle, here),
        of=_field(NodePath, origin, words.target, here),
        at=_field(Handle, origin, words.target_handle, here),
        offset=if offset === nothing
            nothing
        else
            _read_offset(offset, "the `$(words.offset):` of $(here)")
        end,
    )
end

"""
    _placement_order(entries, context::AbstractString) -> Vector{Int}

Return the indices of `entries` in an order where every entry comes after the sibling its
`of:` names, and otherwise in the order written.

Throws `ArgumentError` naming the chain where siblings are placed against each other in a
cycle, and whatever [`_sibling`](@ref) throws.
"""
function _placement_order(entries, context::AbstractString)
    order = Int[]
    visiting = Int[]
    function visit(index)
        index in order && return nothing
        if index in visiting
            chain = [
                _describe_entry(entries[i].site, "") for
                i in visiting[findfirst(==(index), visiting):end]
            ]
            throw(
                ArgumentError(
                    "the sites of $(context) are placed against each other in a cycle: " *
                    join(chain, " → ") *
                    " → " *
                    first(chain),
                ),
            )
        end
        push!(visiting, index)
        of = entries[index].of
        of === nothing || visit(_sibling(entries, of, context))
        pop!(visiting)
        push!(order, index)
        return nothing
    end
    foreach(visit, eachindex(entries))
    return order
end

"""
    _sibling(entries, path::NodePath, context::AbstractString) -> Int

Return the index of the entry written with `path`, which an `of:` names.

Throws `ArgumentError` listing the *Paths* written where none is, and where two siblings are
written with `path`.
"""
function _sibling(entries, path::NodePath, context::AbstractString)
    found = findall(entry -> entry.site.path == path, entries)
    length(found) == 1 && return only(found)
    written = [string(entry.site.path) for entry in entries if haspath(entry.site)]
    return throw(
        ArgumentError(
            "the `$(Grammar.PLACEMENT.target): $(string(path))` of a site of $(context) " *
            (
                if isempty(found)
                    "names no site beside it; the sites written with a path are " *
                    (isempty(written) ? "none" : join(("`$(p)`" for p in written), ", "))
                else
                    "names $(length(found)) sites, which one path cannot tell apart"
                end
            ),
        ),
    )
end

"""
    _describe_entry(site::Site, context::AbstractString) -> String

Return how an error names `site`: by its *Path*, or as an *Unbound* *Site*, followed by `of
<context>` where `context` is not empty.
"""
function _describe_entry(site::Site, context::AbstractString)
    name = haspath(site) ? "`$(string(site.path))`" : "an unbound site"
    return isempty(context) ? name : "$(name) of $(context)"
end

# --- templates --------------------------------------------------------------------------

"""
    _template(templates::_Templates, name::AbstractString) -> Site

Return the *Template* called `name`, building it the first time it is asked for.

Throws `ArgumentError` naming `name` where no *Template* is written under it, and naming the
chain where *Templates* place each other in a cycle.
"""
function _template(templates::_Templates, name::AbstractString)
    built = get(templates.built, name, nothing)
    built === nothing || return built
    word = Grammar.SITE.template
    position = findfirst(isequal(name), templates.building)
    position === nothing || throw(
        ArgumentError(
            "the template `$(name)` is placed inside itself, through " *
            join(("`$(held)`" for held in templates.building[position:end]), " → ") *
            " → `$(name)`",
        ),
    )
    haskey(templates.bodies, name) || throw(
        ArgumentError(
            "`$(word): $(name)` names no template; the templates are " * (
                if isempty(templates.bodies)
                    "none"
                else
                    join(
                        ("`$(held)`" for held in sort!(collect(keys(templates.bodies)))),
                        ", ",
                    )
                end
            ),
        ),
    )
    push!(templates.building, name)
    body = _read_template(templates.bodies[name], templates, name)
    pop!(templates.building)
    templates.built[name] = body
    return body
end

"""
    _read_template(body, templates::_Templates, name::AbstractString) -> Site

Build the *Template* `name` from its `templates:` entry `body`.

A *Template* is placed by reference, and each *Placement* carries the *Path*, the origin and
the *Orientation*, so a *Template* writes none of them. Throws `ArgumentError` for a body
that is not a mapping, one that writes any of those three, and one that states nothing.
"""
function _read_template(body, templates::_Templates, name::AbstractString)
    words = Grammar.SITE
    context = "the template `$(name)`"
    entries = _as_mapping(body, context)
    _check_keys(entries, words, context, "key")
    for role in (:path, :origin, :orientation)
        haskey(entries, String(words[role])) && throw(
            ArgumentError(
                "$(context) writes `$(words[role]):`, which its placements carry; a " *
                "template is placed by reference",
            ),
        )
    end
    source = _field(String, entries, words.template, context)
    if source !== nothing && haskey(entries, String(words.contains))
        throw(
            ArgumentError(
                "$(context) writes both `$(words.template):` and `$(words.contains):`; a " *
                "placement holds what its template holds",
            ),
        )
    end
    fields = _site_fields(entries, context)
    from = source === nothing ? nothing : _template(templates, source)
    built = _within(() -> Site(; name=name, fields..., from=from), context)
    _read_contains!(
        built, get(entries, String(words.contains), nothing), templates, context
    )
    _check_states(built, context)
    return built
end

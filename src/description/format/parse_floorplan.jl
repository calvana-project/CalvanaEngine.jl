# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The reader builds through the constructive API rather than assigning fields, so that a
# handle written in a document and a handle written in a script resolve through one piece of
# arithmetic. A second resolver here would agree with that one until the frame rule changed.

"""
    parse_floorplan(text::AbstractString) -> Vector{Floorplan.Layer}

Build the layers of the floorplan YAML document in `text`.

A floorplan is its own document, read without a tree: it names tree nodes by path, and a path
is syntax until something resolves it. Two sections, either of which may be absent —
`floorplan:` holds the layers, and `templates:` holds the reusable units that `from:` refers
to, by name.

- **A handle origin is resolved as it is read**, to the point it names, exactly as a script
  placing the same part resolves it at the moment of the call. What survives a read is
  therefore the structure — nesting, relative paths and template references — and not the
  sentence a coordinate was arrived at by.
- **`of:` names a sibling written earlier in the same `contains:` list**, and defaults to the
  parent. A site is placed in its parent's frame, so those are the two things whose handles
  are in that frame.
- **A default that was left out is supplied**: an origin of `[0, 0]`, an orientation of `R0`,
  a vertical coupling of `1`, and the empty relative path.

# Errors

Throws `ArgumentError` for:

- a document that is not a mapping of sections, or an unknown section or key;
- a layer entry with no `layer:` name;
- a region that is not four numbers, or a list of four numbers;
- an orientation, a handle or a path that does not parse;
- a site stating nothing — no footprint, extent, children or `from:`;
- a placement carrying anything but its own path, origin and orientation;
- a `from:` naming no unit, or units that refer to each other in a cycle;
- an `of:` naming no sibling written before it.

# Examples
```jldoctest
julia> layers = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE_0
           extent: [0, 0, 8, 8]
           contains:
             - path: S0/CORE_0
               footprint: [0, 0, 3, 5]
       \"\"\");

julia> only(layers).name
:DIE_0
```

See also [`emit_floorplan`](@ref) and [`load_floorplan`](@ref).
"""
function parse_floorplan(text::AbstractString)
    document = YAML.load(text; dicttype=Dict{String,Any})
    return _build_floorplan(_as_document(document, "a floorplan"))
end

"""
    load_floorplan(path::AbstractString) -> Vector{Floorplan.Layer}

Build the layers of the floorplan YAML file at `path`.

Reads the file and then behaves as [`parse_floorplan`](@ref).
Throws `SystemError` if `path` cannot be opened.
"""
function load_floorplan(path::AbstractString)
    document = YAML.load_file(path; dicttype=Dict{String,Any})
    return _build_floorplan(_as_document(document, "a floorplan"))
end

# One registry threaded through the whole read, because a unit may be reached from a layer or
# from inside another unit and both have to arrive at the same site: two placements of `ccd`
# that built one site each would emit the unit twice and lose what made it one unit.
"""
    _Units(section)

The reusable units of a document, built on demand from the `templates:` mapping `section`.

A unit is built the first time something refers to it and kept, so every placement of one
records the same site.
"""
struct _Units
    "Unit bodies as the document wrote them, by name."
    bodies::Dict{String,Any}
    "Units already built, by name."
    built::Dict{String,Floorplan.Site}
    "The chain of units being built, outermost first, for the cycle message."
    building::Vector{String}

    # Takes its fields on trust: it exists so the type has one construction point, and the
    # only caller is the constructor below, which is where the section is checked.
    function _Units(
        bodies::Dict{String,Any},
        built::Dict{String,Floorplan.Site},
        building::Vector{String},
    )
        return new(bodies, built, building)
    end
end

function _Units(section)
    section === nothing &&
        return _Units(Dict{String,Any}(), Dict{String,Floorplan.Site}(), String[])
    section isa AbstractDict || throw(
        ArgumentError(
            "`$(TEMPLATES_SECTION)` must be a mapping of unit name to unit, got a $(typeof(section))",
        ),
    )
    bodies = Dict{String,Any}(String(name) => body for (name, body) in section)
    return _Units(bodies, Dict{String,Floorplan.Site}(), String[])
end

"""
    _build_floorplan(document::AbstractDict) -> Vector{Floorplan.Layer}

Build the layers of an already-parsed floorplan `document`.

A missing section is read as an empty one, so the empty document is a floorplan with no
layers. Throws `ArgumentError` for an unknown top-level section, and whatever the layer and
site readers throw.
"""
function _build_floorplan(document::AbstractDict)
    _check_keys(document, FLOORPLAN_SECTIONS, "a floorplan", "section")
    units = _Units(get(document, TEMPLATES_SECTION, nothing))
    layers = Floorplan.Layer[]
    for entry in _as_list(get(document, FLOORPLAN_SECTION, []), FLOORPLAN_SECTION)
        push!(layers, _build_layer(entry, units))
    end
    return layers
end

"""
    _build_layer(entry, units::_Units) -> Floorplan.Layer

Build one `layer:` entry and everything written under it.

Throws `ArgumentError` if `entry` is not a mapping, or carries no `layer:` name.
"""
function _build_layer(entry, units::_Units)
    entry isa AbstractDict || throw(
        ArgumentError(
            "an entry of `$(FLOORPLAN_SECTION)` must be a `$(LAYER_KEY):` mapping, got a $(typeof(entry))",
        ),
    )
    _check_keys(entry, LAYER_KEYS, "a layer", "key")
    haskey(entry, LAYER_KEY) || throw(
        ArgumentError(
            "an entry of `$(FLOORPLAN_SECTION)` has no `$(LAYER_KEY):`, so it names no layer of the stack",
        ),
    )
    name = _as_scalar_string(entry[LAYER_KEY], LAYER_KEY)
    context = "layer `$(name)`"
    layer = Floorplan.Layer(
        Symbol(name);
        extent=_read_region(get(entry, EXTENT_KEY, nothing), EXTENT_KEY, context),
    )
    _read_children(layer, get(entry, CONTAINS_KEY, nothing), units, context)
    return layer
end

"""
    _read_children(parent, section, units::_Units, context::AbstractString)

Read a `contains:` list into `parent`, in the order it is written.

Document order is evaluation order, which is what lets a site be placed against a sibling:
the handle form reads a target that is already where it sits, so a target written later has
no position yet and is reported as unknown rather than read at the origin.
"""
function _read_children(parent, section, units::_Units, context::AbstractString)
    section === nothing && return nothing
    siblings = Floorplan.Site[]
    for entry in _as_list(section, CONTAINS_KEY)
        push!(siblings, _read_site(parent, entry, units, siblings, context))
    end
    return nothing
end

"""
    _read_site(parent, entry, units::_Units, siblings, context::AbstractString) -> Site

Build one site of a `contains:` list, add it to `parent`, and return it.

`siblings` are the sites of the same list already built, which is what an `of:` may name.
Throws `ArgumentError` for an entry that is not a mapping, for an unknown key, and for a
site that states nothing.
"""
function _read_site(
    parent, entry, units::_Units, siblings::Vector{Floorplan.Site}, context::AbstractString
)
    entry isa AbstractDict || throw(
        ArgumentError("a site of $(context) must be a mapping, got a $(typeof(entry))")
    )
    _check_keys(entry, SITE_KEYS, "a site of $(context)", "key")
    path = _read_path(get(entry, PATH_KEY, nothing), context)
    here = path === nothing ? context : "`$(string(path))` of $(context)"
    placement = _read_placement(get(entry, ORIGIN_KEY, nothing), siblings, here)
    orientation = _read_orientation(get(entry, ORIENTATION_KEY, nothing), here)
    haskey(entry, FROM_KEY) &&
        return _read_placed_unit(parent, entry, units, path, placement, orientation, here)
    contained = get(entry, CONTAINS_KEY, nothing)
    extent = _read_region(get(entry, EXTENT_KEY, nothing), EXTENT_KEY, here)
    footprint = _read_region(get(entry, FOOTPRINT_KEY, nothing), FOOTPRINT_KEY, here)
    extent === nothing &&
        footprint === nothing &&
        contained === nothing &&
        throw(
            ArgumentError(
                "$(here) states nothing: give it a `$(FOOTPRINT_KEY):`, an `$(EXTENT_KEY):`, " *
                "`$(CONTAINS_KEY):` or a `$(FROM_KEY):`",
            ),
        )
    site = Floorplan.Site(
        path === nothing ? Floorplan.NodePath("") : path,
        nothing,
        Floorplan.Point(0, 0),
        orientation,
        extent,
        footprint,
        Floorplan.Site[],
        _read_subdivision(get(entry, SUBDIVISION_KEY, nothing), here),
        Floorplan._canonical(
            _read_number(get(entry, VERTICAL_COUPLING_KEY, 1), VERTICAL_COUPLING_KEY, here)
        ),
        nothing,
    )
    Floorplan._place!(parent, site; placement...)
    _read_children(site, contained, units, here)
    return site
end

"""
    _read_placed_unit(parent, entry, units, path, placement, orientation, context) -> Site

Build a site that is a use of the unit its `from:` names, and add it to `parent`.

A placement contributes a frame and a path prefix and nothing else, so anything on it that
would be geometry of its own is refused rather than silently ignored — it would name a
different shape from the one the reference says it is.
"""
function _read_placed_unit(
    parent,
    entry::AbstractDict,
    units::_Units,
    path,
    placement,
    orientation::Floorplan.Orientation,
    context::AbstractString,
)
    for key in
        (EXTENT_KEY, FOOTPRINT_KEY, CONTAINS_KEY, SUBDIVISION_KEY, VERTICAL_COUPLING_KEY)
        haskey(entry, key) && throw(
            ArgumentError(
                "$(context) carries both `$(FROM_KEY):` and `$(key):`; a placement carries " *
                "its own `$(PATH_KEY):`, `$(ORIGIN_KEY):` and `$(ORIENTATION_KEY):`, and " *
                "takes everything else from the unit it names",
            ),
        )
    end
    unit = _unit(units, _as_scalar_string(entry[FROM_KEY], FROM_KEY))
    return push!(
        parent,
        unit;
        path=path === nothing ? Floorplan.NodePath("") : path,
        orientation=orientation,
        placement...,
    )
end

"""
    _unit(units::_Units, name::AbstractString) -> Floorplan.Site

Return the unit called `name`, building it the first time it is asked for.

Throws `ArgumentError` naming `name` where no unit is written under it, and naming the chain
where units refer to each other in a cycle.
"""
function _unit(units::_Units, name::AbstractString)
    built = get(units.built, name, nothing)
    built === nothing || return built
    position = findfirst(isequal(name), units.building)
    position === nothing || throw(
        ArgumentError(
            "the unit `$(name)` is placed inside itself, through " *
            join(("`$(held)`" for held in units.building[position:end]), " → ") *
            " → `$(name)`",
        ),
    )
    haskey(units.bodies, name) || throw(
        ArgumentError(
            "`$(FROM_KEY): $(name)` names no unit; the units are " * (
                if isempty(units.bodies)
                    "none"
                else
                    join(("`$(held)`" for held in sort!(collect(keys(units.bodies)))), ", ")
                end
            ),
        ),
    )
    push!(units.building, name)
    unit = _build_unit(units.bodies[name], units, name)
    pop!(units.building)
    units.built[name] = unit
    return unit
end

"""
    _build_unit(body, units::_Units, name::AbstractString) -> Floorplan.Site

Build the unit `name` from its `templates:` entry `body`.

A unit is authored once and placed by reference, so the placement carries the path and the
body carries none. Throws `ArgumentError` for a body that is not a mapping, for one that
writes a `path:`, and for one that states nothing.
"""
function _build_unit(body, units::_Units, name::AbstractString)
    context = "the unit `$(name)`"
    body isa AbstractDict ||
        throw(ArgumentError("$(context) must be a mapping, got a $(typeof(body))"))
    _check_keys(body, SITE_KEYS, context, "key")
    haskey(body, PATH_KEY) && throw(
        ArgumentError(
            "$(context) writes a `$(PATH_KEY):`, which names nothing: a unit is placed by " *
            "reference and the placement carries the path",
        ),
    )
    contained = get(body, CONTAINS_KEY, nothing)
    extent = _read_region(get(body, EXTENT_KEY, nothing), EXTENT_KEY, context)
    footprint = _read_region(get(body, FOOTPRINT_KEY, nothing), FOOTPRINT_KEY, context)
    extent === nothing &&
        footprint === nothing &&
        contained === nothing &&
        throw(
            ArgumentError(
                "$(context) states nothing: give it a `$(FOOTPRINT_KEY):`, an " *
                "`$(EXTENT_KEY):` or `$(CONTAINS_KEY):`",
            ),
        )
    unit = Floorplan.Site(
        nothing,
        Symbol(name),
        _read_point(get(body, ORIGIN_KEY, nothing), context),
        _read_orientation(get(body, ORIENTATION_KEY, nothing), context),
        extent,
        footprint,
        Floorplan.Site[],
        _read_subdivision(get(body, SUBDIVISION_KEY, nothing), context),
        Floorplan._canonical(
            _read_number(
                get(body, VERTICAL_COUPLING_KEY, 1), VERTICAL_COUPLING_KEY, context
            ),
        ),
        nothing,
    )
    _read_children(unit, contained, units, context)
    return unit
end

# --- fields -------------------------------------------------------------------------------

"""
    _read_placement(value, siblings, context::AbstractString) -> NamedTuple

Return an `origin:` as the keywords that place a site, for either form it was written in.

A pair is an origin in the parent's frame; a mapping is the handle form, and its `of:` is
resolved here against `siblings` so that what reaches the placement is a site rather than a
path.
"""
function _read_placement(value, siblings::Vector{Floorplan.Site}, context::AbstractString)
    value isa AbstractDict || return (; origin=_read_point(value, context))
    _check_keys(value, HANDLE_KEYS, "the `$(ORIGIN_KEY):` of $(context)", "key")
    handle = get(value, HANDLE_KEY, nothing)
    at = get(value, AT_KEY, nothing)
    offset = get(value, OFFSET_KEY, nothing)
    return (;
        handle=handle === nothing ? nothing : _read_handle(handle, HANDLE_KEY, context),
        at=at === nothing ? nothing : _read_handle(at, AT_KEY, context),
        of=_read_of(get(value, OF_KEY, nothing), siblings, context),
        offset=offset === nothing ? nothing : _read_point(offset, context),
    )
end

"""
    _read_of(value, siblings, context::AbstractString) -> Union{Nothing,Floorplan.Site}

Return the sibling an `of:` names, or `nothing` where it was left out for the parent.

Throws `ArgumentError` naming the paths available where nothing written earlier in the same
`contains:` list holds that path — a site further down the document has no position yet, and
one in another subtree is in another frame.
"""
function _read_of(value, siblings::Vector{Floorplan.Site}, context::AbstractString)
    value === nothing && return nothing
    wanted = Floorplan.NodePath(_as_scalar_string(value, OF_KEY))
    for site in siblings
        site.path == wanted && return site
    end
    written = [string(site.path) for site in siblings if site.path !== nothing]
    return throw(
        ArgumentError(
            "the `$(OF_KEY): $(string(wanted))` of $(context) names nothing placed beside " *
            "it; a handle is read on the parent or on a site written earlier in the same " *
            "`$(CONTAINS_KEY):`, and those are " *
            (isempty(written) ? "none" : join(("`$(held)`" for held in written), ", ")),
        ),
    )
end

"""
    _read_path(value, context::AbstractString) -> Union{Nothing,NodePath}

Return a `path:` as a `NodePath`, or `nothing` where it was left out.
"""
function _read_path(value, context::AbstractString)
    value === nothing && return nothing
    return Floorplan.NodePath(_as_scalar_string(value, PATH_KEY))
end

"""
    _read_orientation(value, context::AbstractString) -> Floorplan.Orientation

Return an `orientation:` as a value, `R0` where it was left out.
"""
function _read_orientation(value, context::AbstractString)
    value === nothing && return Floorplan.R0
    return Floorplan.Orientation(_as_scalar_string(value, ORIENTATION_KEY))
end

"""
    _read_handle(value, key::AbstractString, context::AbstractString) -> Floorplan.Handle

Return one of the handle form's two handles, `key` naming which for the error.
"""
function _read_handle(value, key::AbstractString, context::AbstractString)
    return Floorplan.Handle(_as_scalar_string(value, "the `$(key):` of $(context)"))
end

"""
    _read_subdivision(value, context::AbstractString) -> Union{Nothing,Subdivision}

Return a `subdivision:` as the named scheme, or `nothing` where it was left out.
"""
function _read_subdivision(value, context::AbstractString)
    value === nothing && return nothing
    return Subdivision(
        Symbol(_as_scalar_string(value, "the `$(SUBDIVISION_KEY):` of $(context)"))
    )
end

"""
    _read_number(value, key::AbstractString, context::AbstractString) -> Real

Return a scalar the document wrote, `key` naming which field for the error.

Throws `ArgumentError` for anything but a real number — a `Bool` in particular, which YAML
resolves `true` and `yes` to and which would otherwise arrive as a coordinate of one.
"""
function _read_number(value, key::AbstractString, context::AbstractString)
    # Before the `Real` test, which `Bool` satisfies: YAML resolves `true` and `yes` in any
    # capitalisation to one value, and `true` reaching a coordinate as a 1 is a number the
    # document never wrote.
    value isa Bool && throw(
        ArgumentError(
            "the `$(key):` of $(context) is the boolean `$(value)`, not a number"
        ),
    )
    value isa Real && return value
    return throw(
        ArgumentError(
            "the `$(key):` of $(context) must be a number, got a $(typeof(value))"
        ),
    )
end

"""
    _read_point(value, context::AbstractString) -> Floorplan.Point

Return a point written as the pair `[x, y]`, the origin where it was left out.
"""
function _read_point(value, context::AbstractString)
    value === nothing && return Floorplan.Point(0, 0)
    (value isa AbstractVector && length(value) == 2) || throw(
        ArgumentError(
            "a point of $(context) is written as the two numbers `[x, y]`, got " *
            _describe_value(value),
        ),
    )
    return Floorplan.Point(
        _read_number(value[1], ORIGIN_KEY, context),
        _read_number(value[2], ORIGIN_KEY, context),
    )
end

"""
    _read_region(value, key::AbstractString, context::AbstractString) -> Union{Nothing,Footprint}

Return a region written as its rectangles, or `nothing` where the field was left out.

One rectangle is the four numbers `[west, south, east, north]` and several are a list of
those, which is the one place the two spellings have to be told apart: a list whose first
element is a number is one rectangle, and a list of lists is a region of several.
"""
function _read_region(value, key::AbstractString, context::AbstractString)
    value === nothing && return nothing
    value isa AbstractVector || throw(
        ArgumentError(
            "the `$(key):` of $(context) is written as four numbers, or as a list of them, " *
            "got " *
            _describe_value(value),
        ),
    )
    isempty(value) && return Floorplan.Footprint()
    first(value) isa AbstractVector ||
        return Floorplan.Footprint(_read_rect(value, key, context))
    return Floorplan.Footprint(
        Floorplan.AARect[_read_rect(part, key, context) for part in value]
    )
end

"""
    _read_rect(value, key::AbstractString, context::AbstractString) -> Floorplan.AARect

Return one rectangle written as `[west, south, east, north]`.

Throws `ArgumentError` for any other number of entries, and `AARect`'s own for edges given
the wrong way round.
"""
function _read_rect(value, key::AbstractString, context::AbstractString)
    (value isa AbstractVector && length(value) == 4) || throw(
        ArgumentError(
            "a rectangle of the `$(key):` of $(context) is written as the four numbers " *
            "`[west, south, east, north]`, got " *
            _describe_value(value),
        ),
    )
    return Floorplan.AARect(
        _read_number(value[1], key, context),
        _read_number(value[2], key, context),
        _read_number(value[3], key, context),
        _read_number(value[4], key, context),
    )
end

"""
    _describe_value(value) -> String

Return a short phrase naming what was written where something else was expected.

A list is described by its length, because its type says nothing a reader of the document
would recognise.
"""
function _describe_value(value)
    value isa AbstractVector && return "a list of $(length(value))"
    return "a $(typeof(value))"
end

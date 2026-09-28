# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Mutable because that is the shape the logical tree already has for the same job: a node is
# edited in place. Immutability belongs to geometry, where equality means the region; an
# authored site is the thing an edit rewrites, so it mirrors the tree rather than the region.
"""
    Site(; path=nothing, name=nothing, origin=Point(0, 0), orientation=R0, footprint=nothing,
         extent=nothing, subdivision=nothing, vertical_coupling=nothing, from=nothing)

One entry of a floorplan: what it says about one node of the logical tree, or a frame that
positions what it holds.

- **`path`** names the node. A relative path is read from the node named by the nearest site
  above that has a path, or from the root where none has, so a site with path `CORE_0` names a
  different core under each parent. A site with no path is *unbound*: it names no node, and
  the paths of the sites it holds are read through it, from the site above.
- **`origin`** and **`orientation`** place the site's frame in its parent's: a point `p` of
  the site is `origin + transform(p, orientation)` in the parent. Every region of the site and
  every site it holds is read in that frame, so one region value is different silicon under a
  different parent.
- **`footprint`** is the region the node occupies. Only a leaf's site carries one.
- **`extent`** is the region the site claims, as declared: a region, or `:boundingbox` for the
  box around what the site holds. [`extent`](@ref) returns the claim, declared or not.
- **`name`** makes the site a template, which other sites place with `from`.
- **`from`** makes the site a *placement* of that template: its footprint, extent and the
  sites it holds are the template's, read in this site's frame.
- **`subdivision`** overrides how the footprint is split into tiles; on a layer's root, it
  cuts the layer's outline instead (see [`ChipFloorplan`](@ref)). **`vertical_coupling`**
  multiplies vertical conduction through the site, `1` where not given.

A rectangle is accepted wherever a region is, and every region is held as an `AARegion`. A
site may hold and state nothing while it is built; `push!` adds the sites it holds.

# Errors

Throws `ArgumentError` for:

- the empty path, since leaving `path` out is how a site names no node;
- an `extent` that is a `Symbol` other than `:boundingbox`;
- a `footprint`, `extent`, `subdivision` or `vertical_coupling` beside `from`, since a
  placement takes all four from its template;
- a negative `vertical_coupling`.

Note that a site is mutable and is never copied when it is added: `push!` inserts the site
itself, so an edit to it after adding it is an edit to the floorplan.

# Examples
```jldoctest
julia> core = Site(; name=:core, footprint=AARect(0, 0, 3, 5));

julia> placed = Site(; from=core, path="CORE_1", origin=(4, 0), orientation=R90);

julia> footprint(placed)
AARegion(AARect(0.0, 0.0, 3.0, 5.0))

julia> haspath(core), haspath(placed)
(false, true)
```

See also [`ChipFloorplan`](@ref), [`bind!`](@ref) and [`extent`](@ref).
"""
mutable struct Site
    "The path naming this site's node, or `nothing` for a site that names none."
    path::Union{Nothing,NodePath}
    "The template name this site is placed by, or `nothing` for a site that is no template."
    name::Union{Nothing,Symbol}
    "The point of the parent's frame where this site's frame has its origin."
    origin::Point
    "This site's frame orientation, against its parent's."
    orientation::Orientation
    "The declared extent: a region in this site's frame, `:boundingbox`, or `nothing`."
    extent::Union{Nothing,AARegion,Symbol}
    "The region this site's node occupies, in this site's frame, or `nothing`."
    footprint::Union{Nothing,AARegion}
    "The sites this one holds, in the order they were added."
    const contains::Vector{Site}
    "The subdivision splitting the footprint, or a layer's outline, into tiles, or `nothing`."
    subdivision::Union{Nothing,Subdivision}
    "The multiplier on vertical conduction through this site."
    vertical_coupling::Coordinate
    "The template this site is a placement of, or `nothing` where it carries its own geometry."
    from::Union{Nothing,Site}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function Site(
        path::Union{Nothing,NodePath},
        name::Union{Nothing,Symbol},
        origin::Point,
        orientation::Orientation,
        extent::Union{Nothing,AARegion,Symbol},
        footprint::Union{Nothing,AARegion},
        contains::Vector{Site},
        subdivision::Union{Nothing,Subdivision},
        vertical_coupling::Coordinate,
        from::Union{Nothing,Site},
    )
        return new(
            path,
            name,
            origin,
            orientation,
            extent,
            footprint,
            contains,
            subdivision,
            vertical_coupling,
            from,
        )
    end
end

function Site(;
    path::Union{Nothing,NodePath,AbstractString,Symbol}=nothing,
    name::Union{Nothing,Symbol,AbstractString}=nothing,
    origin::Union{Point,Tuple{Real,Real}}=Point(0, 0),
    orientation::Orientation=R0,
    footprint=nothing,
    extent=nothing,
    subdivision::Union{Nothing,Subdivision}=nothing,
    vertical_coupling::Union{Nothing,Real}=nothing,
    from::Union{Nothing,Site}=nothing,
)
    if from !== nothing
        stated = [
            field for (field, value) in (
                :footprint => footprint,
                :extent => extent,
                :subdivision => subdivision,
                :vertical_coupling => vertical_coupling,
            ) if value !== nothing
        ]
        isempty(stated) || throw(
            ArgumentError(
                "a placement takes its geometry from its template, so it cannot also carry " *
                join(("`$(field)`" for field in stated), ", "),
            ),
        )
    end
    coupling = vertical_coupling === nothing ? 1 : vertical_coupling
    coupling < 0 && throw(
        ArgumentError(
            "`vertical_coupling` multiplies a conductance, so it cannot be negative; " *
            "got $(coupling)",
        ),
    )
    return Site(
        _site_path(path),
        name === nothing ? nothing : Symbol(name),
        convert(Point, origin),
        orientation,
        _site_extent(extent),
        _site_region(footprint, "footprint"),
        Site[],
        subdivision,
        Coordinate(coupling),
        from,
    )
end

"""
    _site_path(path) -> Union{Nothing,NodePath}

Return `path` as a [`NodePath`](@ref), passing `nothing` through unchanged.

Throws `ArgumentError` for the empty path, which names no node: a site that names none has no
path at all.
"""
_site_path(::Nothing) = nothing
_site_path(path::AbstractString) = _site_path(NodePath(path))
_site_path(path::Symbol) = _site_path(NodePath(String(path)))
function _site_path(path::NodePath)
    (path.absolute || !isempty(path)) || throw(
        ArgumentError(
            "the empty path names no node; leave the path out, or give `nothing`, for a " *
            "site that names none",
        ),
    )
    return path
end

"""
    _site_region(region, field::AbstractString) -> Union{Nothing,AARegion}

Return `region`, a rectangle or a region, as an `AARegion`, passing `nothing` through.

`field` names the keyword in the error, so a value the site cannot hold is reported against
the keyword the caller wrote.
"""
_site_region(::Nothing, ::AbstractString) = nothing
_site_region(region::Union{AARect,AARegion}, ::AbstractString) = AARegion(region)
function _site_region(region, field::AbstractString)
    return throw(
        ArgumentError("`$(field)` takes a rectangle or a region, got $(typeof(region))")
    )
end

"""
    _site_extent(extent) -> Union{Nothing,AARegion,Symbol}

Return a declared extent as a [`Site`](@ref) holds it: a region, `:boundingbox`, or
`nothing`.

Throws `ArgumentError` for any other `Symbol`.
"""
function _site_extent(extent::Symbol)
    extent === :boundingbox || throw(
        ArgumentError(
            "`extent` takes a region or `:boundingbox`, the one word it knows; got " *
            ":$(extent)",
        ),
    )
    return extent
end
_site_extent(extent) = _site_region(extent, "extent")

"""
    template(site::Site) -> Union{Nothing,Site}

Return the template `site` is a placement of, or `nothing` if `site` carries its own
geometry.

The result may itself be a placement of another template; [`geometry`](@ref) follows the
chain to the site that holds the geometry.
"""
template(site::Site) = site.from

"""
    geometry(site::Site) -> Site

Return the site that holds the geometry `site` shows.

That is `site` itself when it carries its own geometry. For a placement it is the template at
the end of its chain of references, whose footprint, extent and held sites are drawn in
`site`'s frame, not in the template's.
"""
function geometry(site::Site)
    source = site.from
    return source === nothing ? site : geometry(source)
end

"""
    footprint(site::Site) -> Union{Nothing,AARegion}

Return the region `site`'s node occupies, in `site`'s own frame, following a template
reference, or `nothing` where it has none.
"""
footprint(site::Site) = geometry(site).footprint

"""
    _declared_extent(site::Site) -> Union{Nothing,AARegion,Symbol}

Return the extent `site` declares, following a template reference: a region, `:boundingbox`,
or `nothing`.

Unlike [`extent`](@ref), this does not change as sites are added below `site`.
"""
_declared_extent(site::Site) = geometry(site).extent

"""
    extent(site::Site) -> AARegion

Return the region `site` claims, in its own frame.

- **Declared as a region**, it is that region, whatever the site holds.
- **Declared as `:boundingbox`**, it is the bounding box of what the site holds.
- **Not declared**, it is what the site holds and nothing around it: the empty region for a
  site that holds nothing.

What a site holds is its own footprint and the extent of each site it contains, carried into
its frame by that site's origin and orientation. A placement holds what its template holds.
The result is computed on each call, so it follows every edit made below `site`.

# Examples
```jldoctest
julia> group = Site(; origin=(10, 0));

julia> push!(group, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5)));

julia> push!(group, Site(; path="CORE_1", footprint=AARect(0, 0, 3, 5), origin=(4, 0)));

julia> extent(group)
AARegion(AARect(0.0, 0.0, 3.0, 5.0), AARect(4.0, 0.0, 7.0, 5.0))
```
"""
function extent(site::Site)
    declared = _declared_extent(site)
    declared isa AARegion && return declared
    held = _contents(geometry(site))
    (declared === :boundingbox && !isempty(held)) || return held
    return AARegion(boundingbox(held))
end

"""
    _contents(site::Site) -> AARegion

Return the union of `site`'s own footprint and the extents of the sites it holds, in `site`'s
frame, without following a template reference.
"""
function _contents(site::Site)
    own = site.footprint
    held = own === nothing ? AARegion() : own
    for child in site.contains
        held = held ∪ _to_parent(extent(child), child)
    end
    return held
end

"""
    _to_parent(region, site::Site)

Return `region`, written in `site`'s frame, as it is in the frame of `site`'s parent: turned
by `site`'s orientation about `site`'s own origin, then moved to that origin.
"""
function _to_parent(region, site::Site)
    return translate(transform(region, site.orientation), site.origin)
end

"""
    haspath(site::Site) -> Bool

Return whether `site` names a node, through a path given by `Site(; path)` or
[`bind!`](@ref).

A relative path names a node only through the sites above it, so `true` does not say which
node. A site without a path is unbound: it positions what it holds and names nothing.
"""
haspath(site::Site) = site.path !== nothing

"""
    _describe(site::Site) -> String

Return a short name for `site`, for an error message that has to say which one.
"""
function _describe(site::Site)
    named = site.name
    named === nothing || return "template `$(named)`"
    bound = site.path
    bound === nothing || return "the site at `$(string(bound))`"
    return "an unbound site"
end

function Base.show(io::IO, site::Site)
    print(io, "Site(")
    bound = site.path
    bound === nothing || print(io, "path=", repr(string(bound)), ", ")
    named = site.name
    named === nothing || print(io, "name=", repr(named), ", ")
    print(io, "origin=", site.origin)
    site.orientation === R0 || print(io, ", orientation=", Symbol(site.orientation))
    source = site.from
    source === nothing || print(io, ", from=", _describe(source))
    isempty(site.contains) || print(io, ", ", length(site.contains), " contained")
    return print(io, ")")
end

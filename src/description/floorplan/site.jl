# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Mutable, and holding an immutable layer above it, because that is the shape the logical tree
# already has for the same job: a node is edited in place and the tree that owns it is not.
# Immutability belongs to geometry, where equality means the region; an authored node is the
# thing an edit rewrites, so it mirrors the tree rather than the footprint.
"""
    Site(; path=nothing, name=nothing, origin=Point(0, 0), orientation=R0, extent=nothing,
         footprint=nothing, subdivision=nothing, vertical_coupling=1)

One node of a floorplan: what the floorplan says about one node of a logical tree.

`path` is **relative** — it names a tree node counting from the parent site's node, so a site
holding `CORE_0` names a different node under each parent it is placed beneath. A site whose
path is `nothing` is *unbound*: it carries geometry and names nothing, which is enough to draw
and not enough to compile. Binding is complete once a site's path is absolute, whether it was
given one or every ancestor supplied a segment of it.

`origin` and `orientation` fix this site's frame against its parent's, and `footprint` and
`extent` are read in that frame — so the same footprint value is different silicon under a
different parent.

Both regions are [`Footprint`](@ref)s. A rectangle is how one is drawn, so a single-rectangle
region is written `Footprint(AARect(0, 0, 3, 5))`.

- **A footprint is what the node occupies**, and requires the path to reach a tree leaf.
- **An extent is what a node claims**, may take in area no descendant occupies, and any node
  may carry one.
- **`name`** is what a reusable unit is called where it is written out, and is not a path. A
  named site is written as a template and every use of it as a reference to that template.

Throws `ArgumentError` if none of `footprint`, `extent` and a child is given: a site that
states nothing is a mistake rather than a default.

Note that a site is mutable and is not copied when it is placed, so two names for one site
are one site. [`push!`](@ref) returns the site it added, which is the thing an edit then
changes.

# Examples
```jldoctest
julia> core = Site(; path="CORE_0", footprint=Footprint(AARect(0, 0, 3, 5)));

julia> core.origin
Point(0.0, 0.0)
```

See also [`push!`](@ref), [`bind!`](@ref), [`Layer`](@ref) and [`Footprint`](@ref).
"""
mutable struct Site
    "Relative to the parent site's node; `nothing` until bound."
    path::Union{Nothing,NodePath}
    "What this unit is called where it is written out; `nothing` unless it is reused."
    name::Union{Nothing,Symbol}
    "Where this site's frame sits in its parent's."
    origin::Point
    "This site's frame orientation, against its parent's."
    orientation::Orientation
    "The region this site claims, in its own frame."
    extent::Union{Nothing,Footprint}
    "The region this site occupies, in its own frame."
    footprint::Union{Nothing,Footprint}
    "Child sites, in authored order."
    const contains::Vector{Site}
    "Overrides how this footprint splits into tiles."
    subdivision::Union{Nothing,Subdivision}
    "The local correction to vertical conduction."
    vertical_coupling::Coordinate
    "The site this one is a use of, or `nothing` where it carries its own geometry."
    from::Union{Nothing,Site}

    # Takes its fields on trust: it exists so the type has one construction point, and every
    # caller here comes through the keyword constructor below, which is where the checks are.
    function Site(
        path::Union{Nothing,NodePath},
        name::Union{Nothing,Symbol},
        origin::Point,
        orientation::Orientation,
        extent::Union{Nothing,Footprint},
        footprint::Union{Nothing,Footprint},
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
    path=nothing,
    name=nothing,
    origin=Point(0, 0),
    orientation::Orientation=R0,
    extent=nothing,
    footprint=nothing,
    subdivision=nothing,
    vertical_coupling::Real=1,
)
    stated = _site_path(path)
    given_extent = _site_region(extent, "extent")
    given_footprint = _site_region(footprint, "footprint")
    given_extent === nothing &&
        given_footprint === nothing &&
        throw(
            ArgumentError(
                "a site states nothing: give it a `footprint`, an `extent`, or children"
            ),
        )
    return Site(
        stated,
        name === nothing ? nothing : Symbol(name),
        Point(origin),
        orientation,
        given_extent,
        given_footprint,
        Site[],
        subdivision,
        _canonical(vertical_coupling),
        nothing,
    )
end

"""
    _site_path(path) -> Union{Nothing,NodePath}

Return `path` as a [`NodePath`](@ref), passing `nothing` through unchanged.
"""
_site_path(::Nothing) = nothing
_site_path(path::NodePath) = path
_site_path(path::AbstractString) = NodePath(path)
_site_path(path::Symbol) = NodePath(String(path))

"""
    _site_region(region, field::AbstractString) -> Union{Nothing,Footprint}

Return `region` as a [`Footprint`](@ref), passing `nothing` through unchanged.

`field` names the keyword in the error, so a rectangle handed to `extent` is reported against
`extent` rather than against a type the caller did not write.
"""
_site_region(::Nothing, ::AbstractString) = nothing
_site_region(region::Footprint, ::AbstractString) = region
_site_region(region::AbstractFootprint, ::AbstractString) = Footprint(region)
function _site_region(region, field::AbstractString)
    return throw(
        ArgumentError(
            "`$(field)` takes a region, got $(typeof(region)); a rectangle becomes one with " *
            "`Footprint(rect)`",
        ),
    )
end

"""
    Layer(name::Symbol; extent=nothing)

One layer of the stack, and the root of everything the floorplan puts on it.

A layer is one material, one thickness, at one elevation, over a region — what it is made of
and where it sits vertically are the stack's business and not the floorplan's, so only its
name reaches here. Several layers may share an elevation side by side.

`extent` is the region the layer covers, and is what a placement against the layer itself
reads its handles on — *against this end of the interposer* needs the layer to have ends.

A layer is immutable and the sites under it are not, which is the same split the logical tree
makes: what is edited is a node, not the thing that owns it.

# Examples
```jldoctest
julia> plane = Layer(:DIE_PLANE_0; extent=Footprint(AARect(0, 0, 50, 30)));

julia> plane.name
:DIE_PLANE_0
```

See also [`Site`](@ref) and [`push!`](@ref).
"""
struct Layer
    "Names the stack layer this floorplan is laid on."
    name::Symbol
    "The region the layer covers, in the global frame."
    extent::Union{Nothing,Footprint}
    "Root sites, in authored order."
    contains::Vector{Site}

    # Takes its fields on trust, for the reason `Site`'s inner constructor does.
    function Layer(name::Symbol, extent::Union{Nothing,Footprint}, contains::Vector{Site})
        return new(name, extent, contains)
    end
end

function Layer(name; extent=nothing)
    return Layer(Symbol(name), _site_region(extent, "extent"), Site[])
end

"""
    template(site::Site) -> Union{Nothing,Site}

Return the site `site` is a use of, or `nothing` where it carries its own geometry.

A placement records the reference rather than a copy, so editing the frame it sits in — its
origin, its orientation, its path — leaves it a use of that template. Editing anything inside
it takes a copy first and the reference is gone.
"""
template(site::Site) = site.from

"""
    geometry(site::Site) -> Site

Return the site whose geometry `site` shows, following a template reference.

A placement carries a frame and a path and no geometry of its own, so its extent, footprint
and children are the template's, read in the placement's frame.
"""
function geometry(site::Site)
    source = site.from
    return source === nothing ? site : geometry(source)
end

"""
    extent(site::Site) -> Union{Nothing,Footprint}
    extent(layer::Layer) -> Union{Nothing,Footprint}

Return the region claimed, in the site's own frame, following a template reference.
"""
extent(site::Site) = geometry(site).extent
extent(layer::Layer) = layer.extent

"""
    footprint(site::Site) -> Union{Nothing,Footprint}

Return the region occupied, in the site's own frame, following a template reference.
"""
footprint(site::Site) = geometry(site).footprint

"""
    isbound(site::Site) -> Bool

Return whether `site` names a tree node outright.

Binding is complete when a path is absolute. A site whose path is relative names a node only
once every ancestor has supplied its segment, and a site with no path names nothing at all —
which is legitimate geometry, and enough to draw.
"""
function isbound(site::Site)
    bound = site.path
    return bound !== nothing && bound.absolute
end

# The two are read the same way -- a layer's frame is the frame its root sites live in, and a
# site's frame is the frame its children live in -- so the handle rule needs one accessor and
# not a branch at every call site.
"""
    _frame_extent(parent) -> AARect

Return the rectangle a handle on `parent` is read on, in the frame `parent`'s children sit in.

Throws `ArgumentError` where nothing states the size: a site with children and no extent has
a size that depends on where its children are, and reading a handle on their bounding box
would silently differ from the extent by however much area the site claims and nobody
occupies.
"""
function _frame_extent(layer::Layer)
    layer.extent === nothing && throw(
        ArgumentError(
            "$(_describe(layer)) has no extent, so it has no handles; give it an `extent`",
        ),
    )
    return bounds(layer.extent)
end

function _frame_extent(site::Site)
    claimed = extent(site)
    region = claimed === nothing ? footprint(site) : claimed
    region === nothing && throw(
        ArgumentError(
            "$(_describe(site)) has no extent, so it has no handles; give it an `extent`",
        ),
    )
    return bounds(region)
end

"""
    _placed_extent(site::Site) -> AARect

Return the rectangle a handle on `site` is read on, in the frame `site`'s **parent** sits in.

The site's own orientation is applied and then its origin, which is what makes a handle mean
the same thing whichever way the site is turned.
"""
function _placed_extent(site::Site)
    turned = transform(site.orientation, _frame_extent(site))
    return translate(turned, site.origin.x, site.origin.y)
end

"""
    _describe(parent) -> String

Return a short name for `parent`, for an error message that has to say which one.
"""
_describe(layer::Layer) = "layer `$(layer.name)`"
function _describe(site::Site)
    named = site.name
    named === nothing || return "site `$(named)`"
    bound = site.path
    bound === nothing || return "the site at `$(bound)`"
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

function Base.show(io::IO, layer::Layer)
    print(io, "Layer(", repr(layer.name))
    isempty(layer.contains) || print(io, ", ", length(layer.contains), " contained")
    return print(io, ")")
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _placement_origin(parent, extent, footprint, orientation, origin, handle, of, at,
                      offset, gap)

Return where a site's frame goes, from whichever of the two placement forms was written.

`extent` and `footprint` are the placed site's own regions, in its own frame and before
`orientation`. They are read only by the handle form — the turn is applied here, so a handle
means the same thing whichever way the site faces — so a site with neither is placed by
`origin` without that being an error.

Throws `ArgumentError` if both forms are given, if only half of the handle form is, or if a
target is named without one.
"""
function _placement_origin(
    parent::Union{Layer,Site},
    extent::Union{Nothing,Footprint},
    footprint::Union{Nothing,Footprint},
    orientation::Orientation,
    origin,
    handle,
    of,
    at,
    offset,
    gap,
)
    handled = handle !== nothing || at !== nothing
    if origin !== nothing
        handled && throw(
            ArgumentError(
                "a placement is written one way: `origin`, or `handle` and `at`, not both",
            ),
        )
        of === nothing || throw(
            ArgumentError("`of` names what a handle is placed against, so it needs `at`"),
        )
        return Point(origin)
    end
    if !handled
        of === nothing || throw(
            ArgumentError("`of` names what a handle is placed against, so it needs `at`"),
        )
        return Point(offset === nothing ? (0, 0) : offset)
    end
    handle === nothing &&
        throw(ArgumentError("`at` names their handle, so it needs `handle` for mine"))
    at === nothing &&
        throw(ArgumentError("`handle` names my handle, so it needs `at` for theirs"))
    target = of === nothing ? parent : of
    return handle_origin(
        transform(orientation, _own_extent(extent, footprint)),
        handle,
        _target_extent(parent, target),
        at;
        offset=offset === nothing ? Point(0, 0) : Point(offset),
        gap=gap,
    )
end

"""
    _target_extent(parent, target) -> AARect

Return the rectangle `target`'s handles are read on, in the frame `parent`'s children sit in.

A sibling is read where it sits, so its own frame is applied; the parent is read in its own
frame, which is already the frame in question.
"""
function _target_extent(parent::Union{Layer,Site}, target::Site)
    return target === parent ? _frame_extent(parent) : _placed_extent(target)
end
_target_extent(parent::Union{Layer,Site}, target::Layer) = _frame_extent(target)

"""
    _own_extent(region, footprint) -> AARect

Return the rectangle a site being placed reads its own handle on.

Throws `ArgumentError` where it has neither, which is a site whose size is not known before
its children are placed — and placing it by handle would then depend on its own contents.
"""
function _own_extent(region::Union{Nothing,Footprint}, region_footprint)
    region === nothing || return bounds(region)
    region_footprint === nothing && throw(
        ArgumentError(
            "a site placed by handle needs an `extent` or a footprint, so that its size is " *
            "known before it is positioned",
        ),
    )
    return bounds(region_footprint)
end

"""
    push!(parent, footprint::Footprint; path=nothing, <where>, kwargs...) -> Site
    push!(parent, site::Site; path=nothing, <where>, kwargs...) -> Site

Add geometry to `parent` and return the site that holds it.

`parent` is a [`Layer`](@ref) or another [`Site`](@ref). Passing a **site** rather than a
footprint places that site's contents under `parent`: the result records a reference to it, so
one authored unit can be used in several places and each use is edited on its own.

Where it goes is written one of two ways, and only one:

- **`origin`** — a point in `parent`'s frame;
- **`handle`, `at`** — put *my* handle on *theirs*, with `of` naming whose and defaulting to
  `parent`. `gap` then separates the two along the direction those handles name, and `offset`
  displaces the result in `parent`'s axes. The two compose, and `gap` defaults to zero.

`path` may be omitted, and then the result is geometry with no name — enough to draw, and
bound later with [`bind!`](@ref). A `path` given here is relative to `parent`'s node, so a
site pushed onto a layer with a full path is bound outright and one pushed into a reusable
unit is bound when that unit is placed.

The other keywords are the site's own fields: `name`, `orientation`, `extent`, `subdivision`
and `vertical_coupling`.

Note that the returned site is the one `parent` now holds, not a copy: editing it edits the
floorplan. Note also that pushing onto a site that is a *use* of another copies that site's
contents first, so the child lands on this use alone and not on every one.

# Errors

- `ArgumentError` if both placement forms are given, or only half of the handle form.
- `ArgumentError` if `gap` is non-zero between two handles that name no single direction.
- `ArgumentError` if a site placed by handle has neither an extent nor a footprint.

# Examples
```jldoctest
julia> plane = Layer(:DIE_PLANE_0; extent=Footprint(AARect(0, 0, 50, 30)));

julia> hbm = push!(plane, Footprint(AARect(0, 0, 4, 22)); handle=WEST, at=WEST,
                   offset=(1, 0));

julia> hbm.origin
Point(1.0, 4.0)
```

See also [`bind!`](@ref), [`Site`](@ref) and [`Handle`](@ref).
"""
function Base.push!(
    parent::Union{Layer,Site},
    footprint::Footprint;
    path=nothing,
    name=nothing,
    origin=nothing,
    handle=nothing,
    of=nothing,
    at=nothing,
    offset=nothing,
    gap::Real=0,
    orientation::Orientation=R0,
    extent=nothing,
    subdivision=nothing,
    vertical_coupling::Real=1,
)
    region = _site_region(extent, "extent")
    placement = _placement_origin(
        parent, region, footprint, orientation, origin, handle, of, at, offset, gap
    )
    site = Site(
        _site_path(path),
        name === nothing ? nothing : Symbol(name),
        placement,
        orientation,
        region,
        footprint,
        Site[],
        subdivision,
        _canonical(vertical_coupling),
        nothing,
    )
    return _adopt!(parent, site)
end

function Base.push!(
    parent::Union{Layer,Site},
    site::Site;
    path=nothing,
    name=nothing,
    origin=nothing,
    handle=nothing,
    of=nothing,
    at=nothing,
    offset=nothing,
    gap::Real=0,
    orientation::Orientation=R0,
)
    source = geometry(site)
    placement = _placement_origin(
        parent,
        source.extent,
        source.footprint,
        orientation,
        origin,
        handle,
        of,
        at,
        offset,
        gap,
    )
    placed = Site(
        _site_path(path),
        name === nothing ? nothing : Symbol(name),
        placement,
        orientation,
        nothing,
        nothing,
        Site[],
        nothing,
        _canonical(1),
        site,
    )
    return _adopt!(parent, placed)
end

# The reader's way in. `push!` builds the site it adds, which suits an author writing one
# call per part; a document hands over every field at once, including the cases `push!` has no
# argument for -- an outline with children and no geometry of its own.
"""
    _place!(parent, site::Site; origin=nothing, handle=nothing, of=nothing, at=nothing,
            offset=nothing) -> Site

Add an already-built `site` to `parent` at the placement the keywords name, and return it.

`site` keeps every field it was built with, its orientation included, and only its origin is
written. Unlike [`push!`](@ref) with a site, this records no template reference: the site is
added as itself.

Throws `ArgumentError` for the placement forms [`push!`](@ref) rejects, and for a site placed
by handle with neither an extent nor a footprint.
"""
function _place!(
    parent::Union{Layer,Site},
    site::Site;
    origin=nothing,
    handle=nothing,
    of=nothing,
    at=nothing,
    offset=nothing,
)
    source = geometry(site)
    site.origin = _placement_origin(
        parent,
        source.extent,
        source.footprint,
        site.orientation,
        origin,
        handle,
        of,
        at,
        offset,
        0,
    )
    return _adopt!(parent, site)
end

"""
    _adopt!(parent, site::Site) -> Site

Add `site` to `parent`'s children and return it.

A parent that is a use of another site is copied first, so the child lands on this use rather
than on the unit every use shares.
"""
_adopt!(layer::Layer, site::Site) = (push!(layer.contains, site); site)
_adopt!(parent::Site, site::Site) = (push!(_materialise!(parent).contains, site); site)

"""
    _materialise!(site::Site) -> Site

Give `site` its own copy of the geometry it was showing, and drop the template reference.

Does nothing to a site that already carries its own. This is the copy in copy-on-write: it
runs before any edit that reaches inside a use, so that editing one use never reaches the
unit the others share.
"""
function _materialise!(site::Site)
    site.from === nothing && return site
    source = geometry(site)
    site.extent = source.extent
    site.footprint = source.footprint
    append!(site.contains, Site[_copy(child) for child in source.contains])
    site.subdivision = source.subdivision
    site.vertical_coupling = source.vertical_coupling
    site.from = nothing
    return site
end

"""
    _copy(site::Site) -> Site

Return a site equal to `site`, sharing nothing mutable with it.

A child that is itself a use of some unit stays one: the reference is part of what the site
is, and copying the site does not copy the unit.
"""
function _copy(site::Site)
    return Site(
        site.path,
        site.name,
        site.origin,
        site.orientation,
        site.extent,
        site.footprint,
        Site[_copy(child) for child in site.contains],
        site.subdivision,
        site.vertical_coupling,
        site.from,
    )
end

"""
    bind!(site::Site, path) -> Site

Give `site` the path that says which tree node it describes, and return it.

A path is relative to the parent site's node, and binding is complete once it is absolute —
which happens either because an absolute path was given or because every ancestor supplied a
segment. Rebinding an already-bound site replaces its path.

A path belongs to the placement rather than to whatever unit it is a use of, so binding a use
leaves it a use.

# Examples
```jldoctest
julia> plane = Layer(:DIE_PLANE_0; extent=Footprint(AARect(0, 0, 50, 30)));

julia> hbm = push!(plane, Footprint(AARect(0, 0, 4, 22)); handle=WEST, at=WEST);

julia> isbound(bind!(hbm, "/SOCKET_0/HBM_0"))
true
```

See also [`push!`](@ref) and [`isbound`](@ref).
"""
bind!(site::Site, path) = (site.path=_site_path(path); site)

"""
    translate!(site::Site, east::Real, north::Real) -> Site

Move `site` within its parent's frame and return it.

This rewrites the site's own origin and nothing else. A use of a unit stays a use, which is
what makes a drag survive a round trip: moving a placed unit must change where it sits, never
the coordinates inside it.
"""
function translate!(site::Site, east::Real, north::Real)
    return (site.origin=translate(site.origin, east, north); site)
end

"""
    orient!(site::Site, orientation::Orientation) -> Site

Set which way `site` faces and return it.

The orientation is **replaced**, not composed with what was there, because it is a field of
the authored form rather than an instruction — so setting it twice leaves what was set last.

Note that a site keeps where it sits: its origin is untouched, and a site placed by handle
does not re-resolve. Turning a part after placing it is therefore not the same as placing it
turned.
"""
orient!(site::Site, orientation::Orientation) = (site.orientation=orientation; site)

# Uniform only, and deliberately. A per-axis scale does not commute with a quarter turn, so
# applying one to a subtree would have to transpose the factors for every site turned by an
# odd number of quarter turns -- and getting that wrong is silent, because every shape is
# still a rectangle of a plausible size.
"""
    scale!(site::Site, factor::Real; about=CENTRE) -> Site

Resize `site` and everything under it by `factor`, holding one point still, and return it.

`about` names the point that does not move, in `site`'s **own** frame — a [`Handle`](@ref)
read on its extent, or a [`Point`](@ref). The site's own origin is therefore untouched: what
moves is what is inside it.

Children's origins scale along with their geometry, so parts that abutted still abut and a
gap of one becomes a gap of `factor`.

🔴 **This is an edit that reaches inside**, so a site that was a use of some unit stops being
one, here and at every depth below it. That is not a loss: a unit resized by `factor` is no
longer the unit the other uses share, and continuing to call it one would make every other
use change too.

Throws `ArgumentError` unless `factor` is strictly positive, and if the site has no extent and
no footprint to read `about` on.

!!! note "No per-axis form"
    Unlike [`scale`](@ref) on a region, this takes one factor. Two would have to be
    transposed for every site turned by a quarter turn, which is a correction that is
    invisible when it is missing.

# Examples
```jldoctest
julia> unit = Site(; extent=Footprint(AARect(0, 0, 10, 10)));

julia> core = push!(unit, Footprint(AARect(0, 0, 2, 2)); origin=(4, 4));

julia> scale!(unit, 2; about=SOUTH_WEST); core.origin
Point(8.0, 8.0)
```

See also [`scale`](@ref) and [`translate!`](@ref).
"""
function scale!(site::Site, factor::Real; about::Union{Handle,Point}=CENTRE)
    _check_scale(factor, factor)
    _materialise!(site)
    _scale_about!(site, factor, _fixed_point(_frame_extent(site), about))
    return site
end

"""
    _scale_about!(site::Site, factor::Real, fixed::Point) -> Site

Scale `site`'s own regions and its children's frames by `factor` about `fixed`, in place.

`fixed` is in the frame `site`'s regions are written in. A child's own subtree then scales
about that child's frame origin, which is where the composition works out: scaling a frame's
origin about `fixed` and its contents about zero is the same map as scaling every point of
the result about `fixed`.
"""
function _scale_about!(site::Site, factor::Real, fixed::Point)
    _materialise!(site)
    claimed = site.extent
    claimed === nothing || (site.extent = scale(claimed, factor; about=fixed))
    occupied = site.footprint
    occupied === nothing || (site.footprint = scale(occupied, factor; about=fixed))
    for child in site.contains
        child.origin = fixed + (child.origin - fixed) * factor
        _scale_about!(child, factor, Point(0, 0))
    end
    return site
end

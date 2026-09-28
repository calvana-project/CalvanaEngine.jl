# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    push!(parent::Site, site::Site; handle, of, at, offset) -> parent

Add `site` itself to the sites `parent` holds, and return `parent`.

Without keywords `site` keeps its own origin. With the handle form its origin is computed and
written when it is added, and is not recomputed later:

- **`handle`** names a handle of `site`, read on its declared extent or else its footprint,
  after its orientation;
- **`at`** names a handle of **`of`**, which is `parent` or a site `parent` already holds, and
  defaults to `parent`;
- **`offset`** moves `site` from where the two handles meet: a pair or a `Point` in
  `parent`'s axes, or a number, a clearance along the one direction the two handles name,
  negative to overlap.

A layer's root is a site too, so a site is added to a layer by pushing it onto the root.

Note that pushing onto a placement first gives it its own copy of its template's geometry, so
the new site lands on this placement alone and it stops being a placement.

# Errors

Throws `ArgumentError`:

- if only one of `handle` and `at` is given, or `of` or `offset` without them;
- if `of` is neither `parent` nor a site `parent` holds;
- if `site` or `of` has no handle box: neither a declared extent region nor a footprint;
- for a number `offset` between two handles that name no single direction, such as
  `CENTRE` on `CENTRE`.

# Examples
```jldoctest
julia> die = Site(; extent=AARect(0, 0, 50, 30));

julia> hbm = Site(; path="/S0/HBM_0", footprint=AARect(0, 0, 4, 22));

julia> push!(die, hbm; handle=WEST, at=WEST, offset=(1, 0));

julia> hbm.origin
Point(1.0, 4.0)

julia> io = Site(; path="/S0/IO", footprint=AARect(0, 0, 6, 6));

julia> push!(die, io; handle=SOUTH_WEST, of=hbm, at=SOUTH_EAST, offset=0.5);

julia> io.origin
Point(5.5, 4.0)
```

See also [`Site`](@ref) and [`bind!`](@ref).
"""
function Base.push!(
    parent::Site,
    site::Site;
    handle::Union{Nothing,Handle}=nothing,
    of::Union{Nothing,Site}=nothing,
    at::Union{Nothing,Handle}=nothing,
    offset::Union{Nothing,Point,Tuple{Real,Real},Real}=nothing,
)
    site.origin = _handle_placement(parent, site, handle, of, at, offset)
    push!(_materialise!(parent).contains, site)
    return parent
end

"""
    _materialise!(site::Site) -> Site

Give `site` its own copy of the geometry it was showing, drop its template reference, and
return it.

Does nothing to a site that already carries its own. It runs before any edit that reaches
inside a placement, so that editing one placement never reaches the template the others
share.
"""
function _materialise!(site::Site)
    site.from === nothing && return site
    source = geometry(site)
    site.extent = source.extent
    site.footprint = source.footprint
    append!(site.contains, Site[_copy_subtree(child) for child in source.contains])
    site.subdivision = source.subdivision
    site.vertical_coupling = source.vertical_coupling
    site.from = nothing
    return site
end

# Neither of Base's copies fits. `copy` is shallow by convention, and `deepcopy` would copy the
# template a placement refers to as well, turning every placement in the copy into a template
# of its own.
"""
    _copy_subtree(site::Site) -> Site

Return a copy of `site` and every site below it, sharing no site with the original.

The regions are shared, being immutable values. A placement's template reference is shared
too: a placement in the subtree stays a placement of the same template.
"""
function _copy_subtree(site::Site)
    return Site(
        site.path,
        site.name,
        site.origin,
        site.orientation,
        site.extent,
        site.footprint,
        Site[_copy_subtree(child) for child in site.contains],
        site.subdivision,
        site.vertical_coupling,
        site.from,
    )
end

"""
    bind!(site::Site, path) -> Site

Give `site` the path naming its node, replacing any it had, and return it.

`path` is a string, a `Symbol` or a `NodePath`, relative or absolute as for [`Site`](@ref),
or `nothing` to unbind the site, so that it names no node. A placement stays a placement: its
path belongs to it, not to its template.

Throws `ArgumentError` for the empty path.

# Examples
```jldoctest
julia> hbm = Site(; footprint=AARect(0, 0, 4, 22));

julia> haspath(bind!(hbm, "/S0/HBM_0"))
true

julia> haspath(bind!(hbm, nothing))
false
```

See also [`haspath`](@ref).
"""
function bind!(site::Site, path::Union{Nothing,NodePath,AbstractString,Symbol})
    site.path = _site_path(path)
    return site
end

"""
    translate!(site::Site, offset::Point) -> Site
    translate!(site::Site, offset::Tuple{Real,Real}) -> Site

Move `site` by `offset` within its parent's frame, and return it.

Only the site's origin changes, so a placement stays a placement: moving it changes where it
sits and never the geometry inside it.
"""
function translate!(site::Site, offset::Point)
    site.origin = translate(site.origin, offset)
    return site
end
translate!(site::Site, offset::Tuple{Real,Real}) = translate!(site, Point(offset))

"""
    orient!(site::Site, orientation::Orientation) -> Site

Set which way `site` faces, replacing its orientation, and return it.

Setting it twice leaves what was set last; [`transform!`](@ref) composes instead. The site's
origin is untouched, so it turns about that origin.

Note that a site placed by handle does not re-resolve: turning a part after placing it is not
the same as placing it turned.
"""
function orient!(site::Site, orientation::Orientation)
    site.orientation = orientation
    return site
end

"""
    transform!(site::Site, orientation::Orientation; about=site.origin) -> Site

Place `site` under `orientation` on top of the orientation it already has, turned or
reflected about the point `about` of its parent's frame, and return it.

The new orientation is `orientation * site.orientation`, the existing one applied first.
`about` is a `Point` in the parent's frame or a `Handle` read on the site as it sits there;
about the default, the site's own origin, only the orientation changes. The sites it holds
turn with it, since they are drawn in its frame.

Throws `ArgumentError` for a `Handle` on a site with neither a declared extent region nor a
footprint.

# Examples
```jldoctest
julia> core = Site(; footprint=AARect(0, 0, 4, 2), origin=(10, 10));

julia> transform!(core, R90; about=CENTRE); core.origin
Point(13.0, 9.0)

julia> transform!(core, R90; about=CENTRE); core.orientation
R180
```

See also [`orient!`](@ref), which replaces the orientation.
"""
function transform!(
    site::Site, orientation::Orientation; about::Union{Handle,Point}=site.origin
)
    fixed = about isa Handle ? handle_point(_placed_handle_box(site), about) : about
    site.origin = transform(site.origin, orientation; about=fixed)
    site.orientation = orientation * site.orientation
    return site
end

# One factor, and positive, on purpose. Two factors would have to be swapped for every site
# turned by a quarter turn, which is a correction that is invisible when it is missing; and a
# negative factor would mirror a site without changing its orientation, which is what its
# handles are read through.
"""
    scale!(site::Site, factor::Real; about=CENTRE) -> Site

Resize everything `site` holds by `factor`, holding the point `about` still, and return it.

`about` is a point of `site`'s **own** frame, a `Point` or a `Handle` read on its declared
extent or else its footprint. The site's origin is therefore untouched: what moves is what is
inside it. Its regions scale, and the origins of the sites it holds scale with them, so parts
that abutted still abut and a clearance of one becomes one of `factor`.

!!! warning "A placement stops being a placement"
    Scaling reaches inside, so `site`, and every placement below it, first takes its own copy
    of its template's geometry. The template, and every other placement of it, are
    untouched.

# Errors

Throws `ArgumentError`:

- unless `factor` is positive;
- for a `Handle` on a site with neither a declared extent region nor a footprint.

# Examples
```jldoctest
julia> unit = Site(; extent=AARect(0, 0, 10, 10));

julia> core = Site(; footprint=AARect(0, 0, 2, 2), origin=(4, 4));

julia> push!(unit, core);

julia> scale!(unit, 2; about=SOUTH_WEST); core.origin, footprint(core)
(Point(8.0, 8.0), AARegion(AARect(0.0, 0.0, 4.0, 4.0)))
```

See also `scale`, which returns a resized region.
"""
function scale!(site::Site, factor::Real; about::Union{Handle,Point}=CENTRE)
    factor > 0 || throw(
        ArgumentError(
            "a site scales by a positive factor, got $(factor); turn or mirror it with its " *
            "orientation instead",
        ),
    )
    fixed = about isa Handle ? handle_point(_handle_box(site), about) : about
    return _scale_about!(site, factor, fixed)
end

"""
    _scale_about!(site::Site, factor::Real, fixed::Point) -> Site

Scale `site`'s own regions and the frames of the sites it holds by `factor` about `fixed`, in
place, `fixed` being in `site`'s own frame.

A held site's subtree then scales about that site's own origin, which composes: scaling a
frame's origin about `fixed` and its contents about zero is the same map as scaling every
point of the result about `fixed`.
"""
function _scale_about!(site::Site, factor::Real, fixed::Point)
    _materialise!(site)
    claimed = site.extent
    claimed isa AARegion && (site.extent = scale(claimed, factor; about=fixed))
    occupied = site.footprint
    occupied === nothing || (site.footprint = scale(occupied, factor; about=fixed))
    for child in site.contains
        child.origin = fixed + (child.origin - fixed) * factor
        _scale_about!(child, factor, Point(0, 0))
    end
    return site
end

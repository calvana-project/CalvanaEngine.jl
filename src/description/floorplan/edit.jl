# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    push!(parent::Site, site::Site; handle, of, at, offset) -> parent

Add `site` itself to the *Sites* `parent` holds, and return `parent`.

Without keywords `site` keeps its own origin. With the *Handle* form its origin is computed
and written when it is added, and is not recomputed later:

- **`handle`** names a *Handle* of `site`, read on its declared *Extent* or else its
  *Footprint*, after its *Orientation*;
- **`at`** names a *Handle* of **`of`**, which is `parent` or a *Site* `parent` already
  holds, and defaults to `parent`;
- **`offset`** moves `site` from where the two *Handles* meet: a pair or a `Point` in
  `parent`'s axes, or a number, a clearance along the one direction the two *Handles* name,
  negative to overlap. Left out, it is `Point(0, 0)`.

A *Layer*'s root is a *Site* too, so a *Site* is added to a *Layer* by pushing it onto the
root.

Note that pushing onto a *Placement* first gives it its own copy of its *Template*'s
geometry, so the new *Site* lands on this *Placement* alone and it stops being a
*Placement*.

# Errors

Throws `ArgumentError`:

- if only one of `handle` and `at` is given, or `of` or `offset` without them;
- if `of` is neither `parent` nor a *Site* `parent` holds;
- if `site` or `of` has no *Handle* box: neither a declared *Extent* *Region* nor a
  *Footprint*;
- for a number `offset` other than `0` between two *Handles* that name no single direction,
  such as `CENTRE` on `CENTRE`.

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

Give `site` its own copy of the geometry it was showing, drop its *Template* reference, and
return it.

Does nothing to a *Site* that already carries its own. It runs before any edit that reaches
inside a *Placement*, so that editing one *Placement* never reaches the *Template* the
others share.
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

Return a copy of `site` and every *Site* below it, sharing no *Site* with the original.

The *Regions* are shared, being immutable values. A *Placement*'s *Template* reference is
shared too: a *Placement* in the subtree stays a *Placement* of the same *Template*.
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

Give `site` the *Path* naming its *Node*, replacing any it had, and return it.

`path` is a string, a `Symbol` or a `NodePath`, relative or absolute as for [`Site`](@ref),
or `nothing` to unbind the *Site*, so that it names no *Node*. A *Placement* stays a
*Placement*: its *Path* belongs to it, not to its *Template*.

Throws `ArgumentError` for the empty *Path*.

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

Move `site` by `offset` within its parent's *Frame*, and return it.

Only the *Site*'s origin changes, so a *Placement* stays a *Placement*: moving it changes
where it sits and never the geometry inside it.
"""
function translate!(site::Site, offset::Point)
    site.origin = translate(site.origin, offset)
    return site
end
translate!(site::Site, offset::Tuple{Real,Real}) = translate!(site, Point(offset))

"""
    orient!(site::Site, orientation::Orientation) -> Site

Set which way `site` faces, replacing its *Orientation*, and return it.

Setting it twice leaves what was set last; [`transform!`](@ref) composes instead. The
*Site*'s origin is untouched, so it turns about that origin.

Note that a *Site* placed by *Handle* does not re-resolve: turning a part after placing it
is not the same as placing it turned.
"""
function orient!(site::Site, orientation::Orientation)
    site.orientation = orientation
    return site
end

"""
    transform!(site::Site, orientation::Orientation; about=site.origin) -> Site

Place `site` under `orientation` on top of the *Orientation* it already has, turned or
reflected about the point `about` of its parent's *Frame*, and return it.

The new *Orientation* is `orientation * site.orientation`, the existing one applied first.
`about` is a `Point` in the parent's *Frame* or a `Handle` read on the *Site* as it sits
there; about the default, the *Site*'s own origin, only the *Orientation* changes. The
*Sites* it holds turn with it, since they are drawn in its *Frame*.

Throws `ArgumentError` for a `Handle` on a *Site* with neither a declared *Extent* *Region*
nor a *Footprint*.

# Examples
```jldoctest
julia> core = Site(; footprint=AARect(0, 0, 4, 2), origin=(10, 10));

julia> transform!(core, R90; about=CENTRE); core.origin
Point(13.0, 9.0)

julia> transform!(core, R90; about=CENTRE); core.orientation
R180
```

See also [`orient!`](@ref), which replaces the *Orientation*.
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

`about` is a point of `site`'s **own** *Frame*, a `Point` or a `Handle` read on its declared
*Extent* or else its *Footprint*. The *Site*'s origin is therefore untouched: what moves is
what is inside it. Its *Regions* scale, and the origins of the *Sites* it holds scale with
them, so parts that abutted still abut and a clearance of one becomes one of `factor`.

!!! warning "A placement stops being a placement"
    Scaling reaches inside, so `site`, and every *Placement* below it, first takes its own
    copy of its *Template*'s geometry. The *Template*, and every other *Placement* of it,
    are untouched.

# Errors

Throws `ArgumentError`:

- unless `factor` is positive;
- for a `Handle` on a *Site* with neither a declared *Extent* *Region* nor a *Footprint*.

# Examples
```jldoctest
julia> unit = Site(; extent=AARect(0, 0, 10, 10));

julia> core = Site(; footprint=AARect(0, 0, 2, 2), origin=(4, 4));

julia> push!(unit, core);

julia> scale!(unit, 2; about=SOUTH_WEST); core.origin, footprint(core)
(Point(8.0, 8.0), AARegion(AARect(0.0, 0.0, 4.0, 4.0)))
```

See also `scale`, which returns a resized *Region*.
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

Scale `site`'s own *Regions* and the *Frames* of the *Sites* it holds by `factor` about
`fixed`, in place, `fixed` being in `site`'s own *Frame*.

A held *Site*'s subtree then scales about that *Site*'s own origin, which composes: scaling
a *Frame*'s origin about `fixed` and its contents about zero is the same map as scaling
every point of the result about `fixed`.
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

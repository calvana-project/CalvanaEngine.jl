# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Handles are read on what a site declares, never on what it holds. A placement is resolved
# when `push!` runs, so a box grown from the children would depend on how many had been pushed
# so far, and the same calls in another order would give another floorplan. A child placed
# against its parent's handle would also move the box it was placed against.
"""
    _handle_box(site::Site) -> AARect

Return the box that *Handles* on `site` are read on, in `site`'s own *Frame*: the *Bounding
box* of its declared *Extent*, or of its *Footprint* where it declares no *Extent* *Region*.
A *Placement*'s is its *Template*'s.

An *Extent* declared as `:boundingbox` counts as none here, since it is computed from the
*Sites* `site` holds.

Throws `ArgumentError` for a *Site* with neither, whose size would depend on where the
*Sites* it holds are.
"""
function _handle_box(site::Site)
    declared = _declared_extent(site)
    declared isa AARegion && return boundingbox(declared)
    occupied = footprint(site)
    occupied === nothing || return boundingbox(occupied)
    return throw(
        ArgumentError(
            "$(_describe(site)) has no handles: they are read on a declared extent region " *
            "or a footprint, and it has neither",
        ),
    )
end

"""
    _placed_handle_box(site::Site) -> AARect

Return [`_handle_box`](@ref) of `site` as it sits in its parent's *Frame*, turned by its own
*Orientation* and then moved to its origin.
"""
_placed_handle_box(site::Site) = _to_parent(_handle_box(site), site)

"""
    _handle_placement(parent::Site, site::Site, handle, of, at, offset) -> Point

Return the origin that puts `site`'s `handle` on the `at` *Handle* of `of`, moved by
`offset`, in `parent`'s *Frame*. `of` is `parent` itself or a *Site* `parent` already holds.

`site`'s own *Handle* is read after its *Orientation*, so a *Handle* names the same side of
it whichever way it faces.

# Errors

Throws `ArgumentError`:

- if only one of `handle` and `at` is given, or `of` or `offset` without them;
- if `of` is neither `parent` nor a *Site* `parent` holds;
- if `site` or the target has no *Handle* box;
- for a number `offset` between two *Handles* that name no single direction.
"""
function _handle_placement(
    parent::Site,
    site::Site,
    handle::Union{Nothing,Handle},
    of::Union{Nothing,Site},
    at::Union{Nothing,Handle},
    offset,
)
    if handle === nothing && at === nothing
        (of === nothing && offset === nothing) || throw(
            ArgumentError(
                "`of` and `offset` belong to a placement by handle, so they need `handle` " *
                "and `at`; a site placed by its own `origin` takes neither",
            ),
        )
        return site.origin
    end
    handle === nothing &&
        throw(ArgumentError("`at` names their handle, so it needs `handle` for mine"))
    at === nothing &&
        throw(ArgumentError("`handle` names my handle, so it needs `at` for theirs"))
    target = of === nothing ? parent : of
    against = if target === parent
        _handle_box(parent)
    elseif any(held -> held === target, geometry(parent).contains)
        _placed_handle_box(target)
    else
        throw(
            ArgumentError(
                "`of` is $(_describe(target)), which $(_describe(parent)) does not hold; a " *
                "site is placed against its parent or a sibling already added",
            ),
        )
    end
    own = transform(_handle_box(site), site.orientation)
    return handle_origin(
        own, handle, against, at; offset=offset === nothing ? Point(0, 0) : offset
    )
end

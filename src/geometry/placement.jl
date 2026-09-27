# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Both extents are read in the frame the result is expressed in, which means the caller has
# already applied the placed thing's own orientation. Reading a handle before the orientation
# instead would make `handle_origin` return a different point for the same two handles under
# a mirror, so turning something would move it as well -- and the two handles would then be
# read under two different rules inside one call.
"""
    handle_origin(extent::AARect, handle::Handle, target::AARect, at::Handle;
                  offset=Point(0, 0), gap=0) -> Point

Return where a frame's origin goes so that `handle` on `extent` lands on `at` on `target`.

Both rectangles are read in the frame the result is expressed in: `extent` is what is being
placed, already turned under whatever orientation it carries, and `target` is what it is
placed against, as that sits. The result is the point to translate by, so the same two handles
give the same sentence whichever orientation the placed thing has.

- **`gap`** separates the two along the direction the handles name — *my west side against
  your east side* is eastward — so it never carries a sign. Only some pairs name a single
  direction: a centre on a centre names none and two diagonally opposite corners name two.
- **`offset`** displaces the result in the frame's own axes, and does carry a sign. It is a
  [`Point`](@ref), or the pair `(x, y)` an author is likelier to write.

The two compose, so `gap = 1, offset = (0, 2)` is *one clear and two up*.

Throws `ArgumentError` if a non-zero `gap` is given between two handles that name no single
direction. A `gap` of zero is never rejected, because nothing was asked for.

# Examples
```jldoctest
julia> part = AARect(0.0, 0.0, 4.0, 2.0); against = AARect(0.0, 0.0, 10.0, 10.0);

julia> handle_origin(part, SOUTH_WEST, against, SOUTH_EAST; gap = 1)
Point(11.0, 0.0)

julia> handle_origin(part, CENTRE, against, CENTRE)
Point(3.0, 4.0)
```

See also [`handle_point`](@ref) and [`Handle`](@ref).
"""
function handle_origin(
    extent::AARect,
    handle::Handle,
    target::AARect,
    at::Handle;
    offset=Point(0, 0),
    gap::Real=0,
)
    landing = handle_point(target, at) + Point(offset)
    if !iszero(gap)
        landing = landing + _separation(handle, at) * gap
    end
    return landing - handle_point(extent, handle)
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The one list of the subdivisions the engine can cut by, and what each means. A new scheme
# is a row here; a name missing from it cannot be built, so nothing downstream checks it.
"""
    _SUBDIVISIONS

Each *Subdivision* the engine can cut by, mapped to its grid: the number of columns, then of
rows, the bounding box of a *Footprint* or an *Outline* is cut into.
"""
const _SUBDIVISIONS = (grid_2x2=(2, 2), grid_3x3=(3, 3))

"""
    Subdivision(name::Symbol)

The scheme a *Footprint*, or the *Outline* of a *Layer* whose *Tiles* come from no *Node*, is
cut into *Tiles* by, named by `name`.

The engine defines the schemes; a document names one. `grid_2x2` cuts the bounding box into
2 × 2 equal cells, and `grid_3x3` into 3 × 3.

# Errors

Throws `ArgumentError` for a `name` the engine cannot cut by, naming those it can.

# Examples
```jldoctest
julia> Subdivision(:grid_2x2)
Subdivision(:grid_2x2)

julia> Subdivision(:grid_2x3)
ERROR: ArgumentError: the engine cannot cut by the subdivision `:grid_2x3`; it can cut by `:grid_2x2`, `:grid_3x3`
[...]
```
"""
struct Subdivision
    "The name of the scheme."
    name::Symbol

    # Validated in the inner constructor: the one field is the argument, and an outer
    # constructor would leave the generated one free to build a name that cuts nothing.
    function Subdivision(name::Symbol)
        haskey(_SUBDIVISIONS, name) || throw(
            ArgumentError(
                "the engine cannot cut by the subdivision `:$(name)`; it can cut by " *
                join(("`:$(known)`" for known in keys(_SUBDIVISIONS)), ", "),
            ),
        )
        return new(name)
    end
end

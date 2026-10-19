# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The one list of the subdivisions the engine can cut by, and what each means: a primitive
# from `Geometry` and the parameters it is called with. A new scheme is a row here, and a new
# primitive where no existing one fits; a name missing from it cannot be built, so nothing
# downstream checks it.
"""
    _SUBDIVISIONS

Each *Subdivision* the engine can cut by, mapped to the `Geometry` function that cuts a
*Region* by it and the parameters after the *Region*: `grid_2x2` is `grid(region, 2, 2)`.
"""
const _SUBDIVISIONS = (grid_2x2=(grid, (2, 2)), grid_3x3=(grid, (3, 3)))

"""
    Subdivision(name::Symbol)

The scheme a *Footprint*, or the *Outline* of a *Layer* without *Footprints*, is cut into
*Tiles* by, named by `name`.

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

"""
    cut(subdivision::Subdivision, region) -> Vector{AARegion}

Return the cells `subdivision` cuts `region` into, each the shape of one *Tile*: for `grid_2x2`,
the four quarters of the [`boundingbox`](@ref CalvanaEngine.Geometry.boundingbox) of
`region`, each intersected with it, those left empty dropped, row by row from the
south-west (see [`grid`](@ref CalvanaEngine.Geometry.grid)).

# Examples
```jldoctest
julia> cut(Subdivision(:grid_2x2), AARect(0, 0, 4, 2))
4-element Vector{AARegion}:
 AARegion(AARect(0.0, 0.0, 2.0, 1.0))
 AARegion(AARect(2.0, 0.0, 4.0, 1.0))
 AARegion(AARect(0.0, 1.0, 2.0, 2.0))
 AARegion(AARect(2.0, 1.0, 4.0, 2.0))
```
"""
function cut(subdivision::Subdivision, region)
    primitive, parameters = _SUBDIVISIONS[subdivision.name]
    return primitive(region, parameters...)
end

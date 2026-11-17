# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TileSets{T<:AbstractTypedSymbol}

Every *Tile*'s values of one kind of name a *Tile* may hold several of, such as the
*Activities* its *Leaf* runs, as an incidence of *Tiles* and names.

- **`map`** is `true` at `(t, k)` where *Tile* `t` has the `k`th name of `names`: one row
  per *Tile*, by number, one column per name. A *Tile* with no *Leaf* has an empty row.
- **`names`** holds every name the tree's *Vocabulary* declares as `T`, sorted, whether or
  not a *Tile* has it.
"""
struct TileSets{T<:AbstractTypedSymbol}
    "Whether each *Tile*, by row, has each name of `names`, by column."
    map::SparseMatrixCSC{Bool,Int}
    "Every name the *Vocabulary* declares as `T`, sorted."
    names::Vector{T}
end

"""
    _warn_unplaced(activities::TileSets{ActivityName}) -> Nothing

Log a warning naming every *Activity* declared that no *Tile* runs.
"""
function _warn_unplaced(activities::TileSets{ActivityName})
    (; names) = activities
    unplaced = [
        names[k].name for k in eachindex(names) if isempty(nzrange(activities.map, k))
    ]
    isempty(unplaced) || @warn "the Activities " *
        join(("`:$(name)`" for name in unplaced), ", ") *
        " are declared and run on no leaf: no tile draws power from them, and values " *
        "given for them reach no power model"
    return nothing
end

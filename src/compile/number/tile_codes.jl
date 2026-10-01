# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TileCodes{T<:AbstractTypedSymbol}

Every *Tile*'s value of one kind of name, such as its voltage domain, as an integer code
into a table of the names of that kind.

- **`codes`** holds each *Tile*'s code, by *Tile* number: the position of its value in
  `names`, or `0` where it has none, as for a *Tile* of a *Layer* without *Footprints*.
- **`names`** holds every name the tree's *Vocabulary* declares as `T`, sorted, whether or
  not a *Tile* has it.
"""
struct TileCodes{T<:AbstractTypedSymbol}
    "Each *Tile*'s code, by *Tile* number: its value's position in `names`, or `0` for none."
    codes::Vector{Int32}
    "Every name the *Vocabulary* declares as `T`, sorted."
    names::Vector{T}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function TileCodes(
        codes::Vector{Int32}, names::Vector{T}
    ) where {T<:AbstractTypedSymbol}
        return new{T}(codes, names)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ChipDescription(vocabulary::ChipVocabulary, tree::ChipTree, stack::ChipStack)
    ChipDescription(tree::ChipTree, stack::ChipStack=ChipStack())

A *Chip document* as read: the names it declares, its logical tree and its *Stack*.

`tree` must be built against `vocabulary`, the very object and not an equal copy: a
*Vocabulary* that is not strict declares a name where it is first used, and a document has
one `vocabulary:` section to write the names back to. The second form takes the tree's
*Vocabulary*.

Two descriptions are equal when their vocabularies, trees and *Stacks* are.

Throws `ArgumentError` for a tree built against another *Vocabulary* object.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
       stack:
         - layer: DIE
           material: silicon
           thickness: 0.7
           datum: true
       tree:
         - socket: S0
       \"\"\");

julia> collect(keys(description.stack.layers))
1-element Vector{Symbol}:
 :DIE

julia> ChipDescription(ChipVocabulary(), description.tree, description.stack)
ERROR: ArgumentError: the tree is built against another vocabulary object; build it against this one, or leave the vocabulary out to take the tree's
[...]
```
"""
struct ChipDescription
    "The names the document declares; the tree is built against this object."
    vocabulary::ChipVocabulary
    "The logical tree."
    tree::ChipTree
    "The *Stack*: *Materials* and *Layers*."
    stack::ChipStack

    # Validates: the arguments are the fields, so a check in an outer constructor would leave
    # the generated one as a way around it.
    function ChipDescription(vocabulary::ChipVocabulary, tree::ChipTree, stack::ChipStack)
        tree.vocabulary === vocabulary || throw(
            ArgumentError(
                "the tree is built against another vocabulary object; build it against " *
                "this one, or leave the vocabulary out to take the tree's",
            ),
        )
        return new(vocabulary, tree, stack)
    end
end

function ChipDescription(tree::ChipTree, stack::ChipStack=ChipStack())
    return ChipDescription(tree.vocabulary, tree, stack)
end

function Base.:(==)(a::ChipDescription, b::ChipDescription)
    return a.vocabulary == b.vocabulary && a.tree == b.tree && a.stack == b.stack
end

function Base.hash(description::ChipDescription, h::UInt)
    h = hash(:ChipDescription, h)
    h = hash(description.vocabulary, h)
    h = hash(description.tree, h)
    return hash(description.stack, h)
end

# The names a Stack declares, and a description's by kind: methods of the vocabulary's
# `declared_symbols`, here rather than in `Stack`, which depends on no other module.
declared_symbols(stack::ChipStack, ::Type{Layer}) = sort!(collect(keys(stack.layers)))
declared_symbols(stack::ChipStack, ::Type{Material}) = sort!(collect(keys(stack.materials)))
function declared_symbols(
    description::ChipDescription, ::Type{T}
) where {T<:AbstractTypedSymbol}
    return declared_symbols(description.vocabulary, T)
end
function declared_symbols(
    description::ChipDescription, ::Type{T}
) where {T<:Union{Layer,Material}}
    return declared_symbols(description.stack, T)
end

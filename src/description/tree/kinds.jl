# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NodeKind(name::Symbol)

The *Kind* of a *Node*: the named level of the tree it belongs to, such as `:socket`,
`:chiplet` or `:block`.

A [`KindTable`](@ref) declares the *Kinds* a description may use and gives each one its
level, which decides what may nest inside what. A `NodeKind` holds only the name;
[`can_contain`](@ref) and the table's other queries answer questions about it by reading it
against a table.

The constructor accepts any name. [`resolve_kind`](@ref) is what rejects a name that the
table does not declare.

A *Kind* says where a *Node* sits, not what it is. What a *Node* is (`:core`, `:cache`,
`:phy`) is its `class` *Attribute*.
"""
struct NodeKind
    "The *Kind*'s name, as written before the colon on a *Node*: `socket` in `socket: S0`."
    name::Symbol
end

Base.show(io::IO, kind::NodeKind) = print(io, "NodeKind(:", kind.name, ")")

"""
    ROOT_KIND

The *Kind* of the implicit *Root*, at level 0.

Every other *Kind* may nest inside it and it may nest inside none. [`haskind`](@ref) returns
`false` for `:root`, which no description can write.
"""
const ROOT_KIND = NodeKind(Grammar.ROOT)

"""
    DEFAULT_KINDS

The *Kinds* a [`KindTable`](@ref) declares when given none, in level order.
"""
const DEFAULT_KINDS = Symbol[:socket, :chiplet, :cluster, :component, :block]

"""
    KindTable(kinds::AbstractVector)
    KindTable(; kinds=DEFAULT_KINDS)

The *Kinds* a description declares, in level order.

A *Kind*'s position in `kinds` is its level, counting from 1, and a child's level must be
strictly greater than its parent's: a level may be skipped, never repeated or reversed. The
elements may be anything `Symbol` accepts, strings included.

# Errors

Throws `ArgumentError`, listing every problem at once, if a name is:

- listed twice;
- a word the *Chip document* reserves for structure;
- also an *Attribute* key.

# Examples
```jldoctest
julia> table = CalvanaEngine.Tree.KindTable([:socket, :die, :block]);

julia> CalvanaEngine.Tree.can_contain(table, NodeKind(:socket), NodeKind(:block))
true

julia> CalvanaEngine.Tree.can_contain(table, NodeKind(:block), NodeKind(:die))
false
```
"""
struct KindTable
    "The declared *Kinds* in level order, so that a *Kind*'s index is its level."
    kinds::Vector{Symbol}

    # Validates: a table may not hold a name that clashes with another kind, with a reserved
    # word or with an attribute key, and without an inner constructor the generated one would
    # build such a table from a `Vector{Symbol}` unchecked.
    function KindTable(kinds::AbstractVector)
        names = Symbol[Symbol(k) for k in kinds]
        _check_kinds(names)
        return new(names)
    end
end

KindTable(; kinds::AbstractVector=DEFAULT_KINDS) = KindTable(kinds)

Base.:(==)(a::KindTable, b::KindTable) = a.kinds == b.kinds
Base.hash(table::KindTable, h::UInt) = hash(table.kinds, hash(:KindTable, h))

function Base.show(io::IO, table::KindTable)
    print(io, "KindTable([", join((":" * String(k) for k in table.kinds), ", "), "])")
    return nothing
end

# Every problem is collected before throwing, so a list with three clashes is fixed in one
# pass rather than three.
"""
    _check_kinds(kinds::Vector{Symbol})

Validate that `kinds` can be declared as a *Kind* table.

*Kinds*, *Attribute* keys and reserved words all appear as bare words on a *Node*, so the
three namespaces must be pairwise disjoint, and a *Kind* listed twice would have two levels.

The message lists every problem at once, one per line, in the order the names appear, and
each name once however many times it is listed.

# Errors

Throws `ArgumentError` for:

- a name listed twice;
- a name the *Chip document* reserves for structure;
- a name that is also an *Attribute* key.
"""
function _check_kinds(kinds::Vector{Symbol})
    problems = String[]
    seen = Set{Symbol}()
    reported = Set{Symbol}()
    for name in kinds
        if name in seen
            # Reported against the name, not the occurrence: a name listed three times
            # would otherwise print the same sentence twice.
            name in reported || push!(problems, "`$(name)` is listed twice")
            push!(reported, name)
            continue
        end
        push!(seen, name)
        if Grammar.isreserved(name)
            push!(
                problems,
                "`$(name)` is a reserved structural word; it already means something as a" *
                " section, a setting or a key",
            )
        end
        if Vocabulary.isattribute(name)
            push!(
                problems,
                "`$(name)` is also an attribute; on a node both are written" *
                " `$(name): <value>`, so they cannot be told apart",
            )
        end
    end
    isempty(problems) && return nothing
    return throw(
        ArgumentError("the kinds are not consistent:\n  - " * join(problems, "\n  - "))
    )
end

"""
    DEFAULT_KIND_TABLE

The [`KindTable`](@ref) over [`DEFAULT_KINDS`](@ref), which is what a [`ChipTree`](@ref)
uses when given no `kinds`.
"""
const DEFAULT_KIND_TABLE = KindTable()

"""
    kind_names(table::KindTable) -> Vector{Symbol}

Return the *Kinds* `table` declares, in level order, as a fresh vector.
"""
kind_names(table::KindTable) = copy(table.kinds)

"""
    haskind(table::KindTable, name::Symbol) -> Bool

Return whether `table` declares a *Kind* called `name`.

Note that `haskind` returns `false` for `:root`: that is the implicit *Root*'s *Kind*, and
no *Node* can be written with it.
"""
haskind(table::KindTable, name::Symbol) = name in table.kinds

"""
    resolve_kind(table::KindTable, name::Symbol) -> NodeKind

Return `NodeKind(name)` after checking `name` against `table`.

Throws `ArgumentError` listing every *Kind* `table` declares if `name` is not one of them.
"""
function resolve_kind(table::KindTable, name::Symbol)
    haskind(table, name) && return NodeKind(name)
    return throw(
        ArgumentError(
            "unknown node kind `:$(name)`; this description declares " *
            join(("`:$(k)`" for k in table.kinds), ", ") *
            ". A class such as `:core` is not a kind: write it as the `class` attribute," *
            " or add the kind to `$(Grammar.DOCUMENT.vocabulary): $(Grammar.VOCABULARY.kinds):`.",
        ),
    )
end

"""
    kind_level(table::KindTable, kind::NodeKind) -> Int

Return `kind`'s level in `table`: its position in the *Kinds*, counting from 1, or 0 for the
*Root*.

This is the *Kind*'s level, not the *Node*'s depth: levels may be skipped, so a `block`
directly under a `socket` is at depth 2 and level 5 under the default *Kinds*.

Throws `ArgumentError` naming the declared *Kinds* if `table` does not declare `kind`.
"""
function kind_level(table::KindTable, kind::NodeKind)
    kind == ROOT_KIND && return 0
    position = findfirst(==(kind.name), table.kinds)
    position === nothing && throw(
        ArgumentError(
            "kind `$(kind.name)` is not declared; this table declares " *
            join(("`$(k)`" for k in table.kinds), ", "),
        ),
    )
    return position
end

"""
    can_contain(table::KindTable, parent::NodeKind, child::NodeKind) -> Bool

Return whether a *Node* of *Kind* `child` may be nested directly inside one of *Kind*
`parent`.

True when `child`'s level is strictly greater than `parent`'s, so a level may be skipped,
never repeated or reversed.

Throws `ArgumentError` naming the declared *Kinds* if either *Kind* is undeclared.
"""
function can_contain(table::KindTable, parent::NodeKind, child::NodeKind)
    return kind_level(table, child) > kind_level(table, parent)
end

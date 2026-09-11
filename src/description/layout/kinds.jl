# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NodeKind(name::Symbol)

Where a node sits in the tree. The type of a [`Node`](@ref)'s `kind` field.

A `NodeKind` says nothing on its own: [`level`](@ref), [`isclosed`](@ref) and
[`can_contain`](@ref) read it against a [`KindTable`](@ref). This constructor checks nothing,
so a name that no table declares builds happily — [`resolve_kind`](@ref) is what rejects one.

What a node *is* — `:core`, `:cache`, `:phy` — is not a kind but the `class` attribute.
"""
struct NodeKind
    name::Symbol

    NodeKind(name::Symbol) = new(name)
end

Base.show(io::IO, kind::NodeKind) = print(io, "NodeKind(:", kind.name, ")")

"""
    ROOT_KIND

The kind of the implicit root node, at level 0.

Every other kind may nest inside it and it may nest inside none. [`haskind`](@ref) returns
`false` for `:root`, which no description can author.
"""
const ROOT_KIND = NodeKind(Grammar.ROOT)

"""
    DEFAULT_TREE_KINDS

The tree kinds a [`KindTable`](@ref) declares when given no `tree_kinds`, in level order.
"""
const DEFAULT_TREE_KINDS = Symbol[:socket, :chiplet, :cluster, :component, :block]

"""
    DEFAULT_PACKAGE_KINDS

The package kinds a [`KindTable`](@ref) declares when given no `package_kinds`, in stack
order, top to bottom.
"""
const DEFAULT_PACKAGE_KINDS = Symbol[:heatsink, :tim, :lid, :substrate]

"""
    KindTable(tree_kinds::AbstractVector, package_kinds::AbstractVector)
    KindTable(; tree_kinds=DEFAULT_TREE_KINDS, package_kinds=DEFAULT_PACKAGE_KINDS)

The kinds a description declares: the tree order, and the package kinds.

Position in `tree_kinds` is the level, counting from 1, and a child's level must be strictly
greater than its parent's — so a level may be skipped, never repeated or reversed. Every
package kind sits at level 1 and is closed, so nothing nests inside one. Elements of either
list may be anything `Symbol` accepts, strings included.

# Errors

Throws `ArgumentError`, listing every collision at once, if a name is:

- repeated within a list;
- listed in both lists;
- a reserved structural word;
- also an attribute key.

# Examples
```jldoctest
julia> table = CalvanaEngine.Layout.KindTable();

julia> CalvanaEngine.Layout.level(table, NodeKind(:block))
5

julia> CalvanaEngine.Layout.isclosed(table, NodeKind(:substrate))
true
```
"""
struct KindTable
    "In level order; the index of a kind is its level."
    tree_kinds::Vector{Symbol}
    "In stack order, top to bottom."
    package_kinds::Vector{Symbol}
    "Level of every declared kind, plus `:root` at 0."
    levels::Dict{Symbol,Int}

    # Validates nothing and takes `levels` as given, while `levels` is derived from the two
    # lists and has to stay consistent with them. Build tables through the two-argument
    # method below, which does both.
    function KindTable(
        tree_kinds::Vector{Symbol}, package_kinds::Vector{Symbol}, levels::Dict{Symbol,Int}
    )
        return new(tree_kinds, package_kinds, levels)
    end
end

function KindTable(tree_kinds::AbstractVector, package_kinds::AbstractVector)
    trees = Symbol[Symbol(k) for k in tree_kinds]
    packages = Symbol[Symbol(k) for k in package_kinds]
    _check_kind_vocabulary(trees, packages)
    levels = Dict{Symbol,Int}(Grammar.ROOT => 0)
    for (index, name) in enumerate(trees)
        levels[name] = index
    end
    for name in packages
        levels[name] = 1
    end
    return KindTable(trees, packages, levels)
end

function KindTable(;
    tree_kinds::AbstractVector=DEFAULT_TREE_KINDS,
    package_kinds::AbstractVector=DEFAULT_PACKAGE_KINDS,
)
    return KindTable(tree_kinds, package_kinds)
end

function Base.:(==)(a::KindTable, b::KindTable)
    return a.tree_kinds == b.tree_kinds && a.package_kinds == b.package_kinds
end

# `levels` is derived from the two lists, so hashing them covers it.
function Base.hash(table::KindTable, h::UInt)
    return hash(table.package_kinds, hash(table.tree_kinds, hash(:KindTable, h)))
end

function Base.show(io::IO, table::KindTable)
    print(
        io,
        "KindTable(tree_kinds=[",
        join(table.tree_kinds, ", "),
        "], package_kinds=[",
        join(table.package_kinds, ", "),
        "])",
    )
    return nothing
end

# Every collision is collected before throwing, so a list with three clashes is fixed in one
# pass rather than three.
"""
    _check_kind_vocabulary(tree_kinds::Vector{Symbol}, package_kinds::Vector{Symbol})

Validate that `tree_kinds` and `package_kinds` can be declared together.

Kinds, attribute keys and reserved words all appear as bare words on a node, so the three
namespaces must be pairwise disjoint.

The message lists every problem at once, one per line, in the order the names appear — tree
kinds before package kinds.

# Errors

Throws `ArgumentError` for:

- a name repeated within a list;
- a name listed in both lists;
- a name the format reserves for structure;
- a name that is also an attribute key.
"""
function _check_kind_vocabulary(tree_kinds::Vector{Symbol}, package_kinds::Vector{Symbol})
    problems = String[]
    seen = Dict{Symbol,String}()
    reported = Set{Symbol}()
    for (name, section) in Iterators.flatten((
        ((k, "tree_kinds") for k in tree_kinds),
        ((k, "package_kinds") for k in package_kinds),
    ))
        previous = get(seen, name, nothing)
        if previous === nothing
            seen[name] = section
        elseif name in reported
            # Reported against the name, not the occurrence: a name listed three times
            # would otherwise print the same sentence twice.
        elseif previous == section
            push!(reported, name)
            push!(problems, "`$(name)` is listed twice in `$(section)`")
        else
            push!(reported, name)
            push!(problems, "`$(name)` is listed in both `$(previous)` and `$(section)`")
        end
        # Report the reserved-word and attribute clashes against the *name*, not against each
        # occurrence of it: a name listed twice would otherwise print the same sentence twice.
        previous === nothing || continue
        if Grammar.isreserved(name)
            push!(
                problems,
                "kind `$(name)` (in `$(section)`) is a reserved structural word — " *
                "it already means something as a section, a setting or a key",
            )
        end
        if Vocabulary.isattribute(name)
            push!(
                problems,
                "kind `$(name)` (in `$(section)`) is also the attribute `$(name)`" *
                " — on a node both are written `$(name): <value>`, so they cannot be told apart",
            )
        end
    end
    isempty(problems) && return nothing
    return throw(
        ArgumentError(
            "the kind vocabulary is not consistent:\n  - " * join(problems, "\n  - ")
        ),
    )
end

"""
    DEFAULT_KIND_TABLE

The [`KindTable`](@ref) over [`DEFAULT_TREE_KINDS`](@ref) and [`DEFAULT_PACKAGE_KINDS`](@ref),
which is what a [`ChipTree`](@ref) uses when given no `kinds`.
"""
const DEFAULT_KIND_TABLE = KindTable()

"""
    kind_names(table::KindTable) -> Vector{Symbol}

Return every kind `table` declares — tree kinds in level order, then package kinds.
"""
kind_names(table::KindTable) = vcat(table.tree_kinds, table.package_kinds)

"""
    haskind(table::KindTable, name::Symbol) -> Bool

Return whether `table` declares a kind called `name`.

Note that `haskind` returns `false` for `:root` — that is the implicit root's kind, and no
node can be authored with it.
"""
function haskind(table::KindTable, name::Symbol)
    return name !== Grammar.ROOT && haskey(table.levels, name)
end

"""
    haspackagekind(table::KindTable, name::Symbol) -> Bool

Return whether `name` is one of `table`'s package kinds — the closed kinds, all at level 1.
"""
haspackagekind(table::KindTable, name::Symbol) = name in table.package_kinds

"""
    resolve_kind(table::KindTable, name::Symbol) -> NodeKind

Return `NodeKind(name)` after checking `name` against `table`.

Throws `ArgumentError` listing every kind `table` declares if `name` is not one of them.
"""
function resolve_kind(table::KindTable, name::Symbol)
    haskind(table, name) && return NodeKind(name)
    return throw(
        ArgumentError(
            "unknown node kind `:$(name)`; this description declares " *
            join(("`:$(k)`" for k in kind_names(table)), ", ") *
            ". A class such as `:core` is not a kind — write it as the `class` attribute," *
            " or add the kind to `vocabulary.tree_kinds`.",
        ),
    )
end

"""
    level(table::KindTable, kind::NodeKind) -> Int

Return `kind`'s position in `table`'s tree order, counting from 1. Package kinds are at 1,
the root at 0.

Throws `ArgumentError` naming the declared kinds if `table` does not declare `kind`.
"""
function level(table::KindTable, kind::NodeKind)
    position = get(table.levels, kind.name, nothing)
    position === nothing && throw(
        ArgumentError(
            "kind `$(kind.name)` is not declared; this table declares " *
            join(("`" * String(k) * "`" for k in kind_names(table)), ", "),
        ),
    )
    return position
end

"""
    isclosed(table::KindTable, kind::NodeKind) -> Bool

Return whether `kind` is a *closed* kind — one forbidden from having children.

In this schema, package kinds are closed.

This is a property of the kind, not of a node: a node of an open kind that happens to have no
children is a leaf, and `isclosed` still returns `false` for its kind.
"""
isclosed(table::KindTable, kind::NodeKind) = haspackagekind(table, kind.name)

"""
    can_contain(table::KindTable, parent::NodeKind, child::NodeKind) -> Bool

Return whether a node of kind `child` may be nested directly inside one of kind `parent`.

True when `parent` is open and `child`'s level is strictly greater — so a level may be
skipped, never repeated or reversed.

Note that a closed `parent` returns `false` without `child` being checked at all. Otherwise
throws `ArgumentError` naming the declared kinds if either kind is undeclared.
"""
function can_contain(table::KindTable, parent::NodeKind, child::NodeKind)
    isclosed(table, parent) && return false
    return level(table, child) > level(table, parent)
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    DOMAIN_ATTRIBUTES

The attribute key that carries each domain type: `VoltageDomain => :voltage_domain`,
`ClockDomain => :clock_domain`.

Keyed by the type itself, so look one up as `DOMAIN_ATTRIBUTES[VoltageDomain]`. Setting that
attribute on a node is what overrides membership — see [`domain_of`](@ref).
"""
const DOMAIN_ATTRIBUTES = Dict{Type,Symbol}(
    VoltageDomain => :voltage_domain, ClockDomain => :clock_domain
)

# Adding a domain type means a method here, an entry in `DOMAIN_ATTRIBUTES`, and a field on
# `ChipTree`.
"""
    _domain_table(tree::ChipTree, ::Type{T}) -> Dict{Symbol,DomainDefinition}

Return `tree`'s table of definitions for domain type `T`, keyed by domain name.

The table is the tree's own, so writing to it defines or replaces a domain. Throws
`ArgumentError` naming `VoltageDomain` and `ClockDomain` for any other `T`.
"""
_domain_table(tree::ChipTree, ::Type{VoltageDomain}) = tree.voltage_domains
_domain_table(tree::ChipTree, ::Type{ClockDomain}) = tree.clock_domains

function _domain_table(::ChipTree, ::Type{T}) where {T<:AbstractTypedSymbol}
    return throw(
        ArgumentError(
            "`$(T)` is not a domain type; membership is defined for `VoltageDomain` and" *
            " `ClockDomain` only",
        ),
    )
end

"""
    define_domain!(tree, T, name::Symbol, selection; allow_empty=false) -> DomainDefinition

Define the members of the domain `name` of type `T` as the nodes `selection` matches.

`T` is [`VoltageDomain`](@ref) or [`ClockDomain`](@ref), and `selection` is an
[`AbstractSelection`](@ref) or a pattern string. The definition is stored on `tree`,
replacing any definition of the same name and type. With `allow_empty=true` the selection is
allowed to match no node; otherwise [`domain_members`](@ref) and [`validate_tree`](@ref)
throw for it.

`name` is resolved against the tree's vocabulary here rather than at first use: a strict
vocabulary throws `ArgumentError` for an undeclared domain at this call, and a non-strict
one declares it here and warns. Throws `ArgumentError` naming the two domain types if `T` is
neither of them. Nothing is stored when either check fails.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, VoltageDomain, :VC2);

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket);

julia> add_node!(tree, socket, :CORE_0, :block);

julia> define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block));

julia> voltage_domain(tree, resolve_node(tree, "SOCKET_1/CORE_0"))
VoltageDomain(:VC2)
```
"""
function define_domain!(
    tree::ChipTree,
    ::Type{T},
    name::Symbol,
    selection::AbstractSelection;
    allow_empty::Bool=false,
) where {T<:AbstractTypedSymbol}
    # Look the table up before resolving: `resolve` declares the name on a non-strict
    # vocabulary, so resolving first would leave it declared by a call that then failed.
    table = _domain_table(tree, T)
    Vocabulary.resolve(tree.vocabulary, T, name)
    definition = DomainDefinition(selection, allow_empty)
    table[name] = definition
    return definition
end

function define_domain!(
    tree::ChipTree, ::Type{T}, name::Symbol, pattern::AbstractString; kwargs...
) where {T<:AbstractTypedSymbol}
    return define_domain!(tree, T, name, Selection(pattern); kwargs...)
end

"""
    domain_members(tree, T, name::Symbol) -> Vector{Node}

Return the nodes selected by the domain `name` of type `T`, in tree pre-order.

Note that this is membership only — a node whose own domain attribute resolves to a
different domain still appears here, because the selection did match it.
[`domain_of`](@ref) is what applies the precedence.

# Errors

Throws `ArgumentError`:

- naming the two domain types if `T` is neither of them;
- naming the defined domains if `name` is not one of them;
- naming `name` if the selection matches nothing and the definition did not set
  `allow_empty`.
"""
function domain_members(
    tree::ChipTree, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    table = _domain_table(tree, T)
    definition = get(table, name, nothing)
    if definition === nothing
        throw(
            ArgumentError(
                "no $(_symbol_tag(T)) named `:$(name)` is defined on this tree; defined are " *
                (
                    if isempty(table)
                        "none"
                    else
                        join(("`:$(k)`" for k in sort!(collect(keys(table)))), ", ")
                    end
                ),
            ),
        )
    end
    try
        return select(tree, definition.selection; allow_empty=definition.allow_empty)
    catch exception
        exception isa ArgumentError || rethrow()
        throw(ArgumentError("defining $(_symbol_tag(T)) `:$(name)`: " * exception.msg))
    end
end

"""
    domain_of(tree, T, node) -> Union{T,Nothing}

Return the domain of type `T` that `node` belongs to, or `nothing`.

`T` is [`VoltageDomain`](@ref) or [`ClockDomain`](@ref), and `node` is a [`Node`](@ref), a
[`NodePath`](@ref) or a path string.

- **The attribute wins.** The node's resolved `voltage_domain` / `clock_domain` attribute
  decides, whether set on the node or inherited from an ancestor. Only when no such
  attribute is in force do the domain definitions matching the node decide: membership fills
  in what the attribute did not say and never overrules it.
- **A disagreement warns.** When both are present and name different domains, a warning
  gives the attribute value, whether it was set on `node` or inherited and from where, and
  the domains membership selects. It is emitted once per node and domain type; every later
  call for that node on the same tree is silent.
- **`warn_conflicts=false` silences it.** Construct the tree's [`ChipVocabulary`](@ref) that
  way and a node carrying the attribute returns it without membership being evaluated.

# Errors

Throws `ArgumentError`:

- naming `node` and the domains when two definitions match it and no attribute settles the
  question;
- naming the attribute, the value and `node` when the attribute holds something that is not
  a `T`;
- naming the two domain types when `T` is neither of them.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary(; warn_conflicts=false);

julia> declare!(vocabulary, VoltageDomain, :VC2);

julia> declare!(vocabulary, VoltageDomain, :VC3);

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket);

julia> core = add_node!(tree, socket, :CORE_0, :block);

julia> define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block));

julia> voltage_domain(tree, core)
VoltageDomain(:VC2)

julia> CalvanaEngine.set_attribute!(tree, core, :voltage_domain, VoltageDomain(:VC3));

julia> voltage_domain(tree, core)
VoltageDomain(:VC3)
```
"""
function domain_of(tree::ChipTree, ::Type{T}, node::Node) where {T<:AbstractTypedSymbol}
    # Rejects a non-domain `T` here, so the failure names the two domain types rather than
    # surfacing as a `KeyError` from the attribute table below.
    _domain_table(tree, T)
    key = DOMAIN_ATTRIBUTES[T]
    from_tree = nothing
    if hasattribute(node, key)
        value = resolved_attribute(node, key)
        # An assertion here would report a bare `TypeError`; the attribute name and the node
        # are what make the message actionable.
        value isa T || throw(
            ArgumentError(
                "attribute `$(key)` on `$(_display(node))` holds `$(repr(value))` of type" *
                " `$(typeof(value))`, but a $(T) was expected",
            ),
        )
        from_tree = value
    end
    # The tree layer already decided, and nobody asked to be told about disagreement.
    from_tree !== nothing && !tree.vocabulary.warn_conflicts && return from_tree
    found = _matching_domains(tree, T, node)
    if from_tree !== nothing
        _warn_domain_conflict(tree, T, node, from_tree, found)
        return from_tree
    end
    isempty(found) && return nothing
    if length(found) > 1
        throw(
            ArgumentError(
                "`$(_display(node))` is claimed by $(length(found)) $(_symbol_tag(T)) selections " *
                "(" *
                join(("`:$(n)`" for n in found), ", ") *
                "); a node belongs to at most one. " *
                "Narrow a selection, or set the `$(key)` attribute on the node to override.",
            ),
        )
    end
    return T(only(found))
end

function domain_of(
    tree::ChipTree, ::Type{T}, path::Union{AbstractString,NodePath}
) where {T<:AbstractTypedSymbol}
    return domain_of(tree, T, resolve_node(tree, path))
end

"""
    _matching_domains(tree, T, node) -> Vector{Symbol}

Return the names of every domain of type `T` whose selection matches `node`, sorted.
"""
function _matching_domains(
    tree::ChipTree, ::Type{T}, node::Node
) where {T<:AbstractTypedSymbol}
    found = Symbol[]
    for (name, definition) in _domain_table(tree, T)
        matches(definition.selection, node) && push!(found, name)
    end
    return sort!(found)
end

"""
    _attribute_owner(node::Node, key::Symbol) -> Union{Node,Nothing}

Return the node that actually carries `key` — `node` itself when set directly, an ancestor
when inherited, `nothing` when nothing between `node` and the root sets it.
"""
function _attribute_owner(node::Node, key::Symbol)
    current::Union{Nothing,Node} = node
    while current !== nothing
        haskey(current.attributes, key) && return current
        current = current.parent
    end
    return nothing
end

"""
    _warn_domain_conflict(tree, ::Type{T}, node, from_tree::T, found::Vector{Symbol})

Warn that `node`'s `T` attribute and its `T` membership name different domains.

Silent when `found` is empty or names exactly `from_tree`. The first warning for a node and
domain type records the pair in `tree.warned` and every later call for it is silent, so
warning again about the same node needs a fresh tree. The message says whether the attribute
was set on `node` or inherited and from where, that the attribute wins, and how to silence
it.
"""
function _warn_domain_conflict(
    tree::ChipTree, ::Type{T}, node::Node, from_tree::T, found::Vector{Symbol}
) where {T<:AbstractTypedSymbol}
    isempty(found) && return nothing
    found == [from_tree.name] && return nothing
    display = _display(node)
    ticket = (_symbol_tag(T), display)
    ticket in tree.warned && return nothing
    push!(tree.warned, ticket)
    key = DOMAIN_ATTRIBUTES[T]
    # Reached only after `domain_of` established `hasattribute(node, key)`, so the walk
    # cannot come back empty. Asserted rather than branched on: a `nothing` branch here is
    # unreachable, and leaving one in reads as if an attribute set nowhere were expected.
    owner = _attribute_owner(node, key)::Node
    source = if owner === node
        "set here"
    else
        "inherited from `$(_display(owner))`"
    end
    @warn "`$(display)`: the `$(key)` attribute says `:$(from_tree.name)` ($(source)), but " *
        "$(_symbol_tag(T)) membership selects " *
        join(("`:$(n)`" for n in found), ", ") *
        ". The attribute wins — the tree outranks membership. " *
        "Silence with `warn_conflicts: false` in the document, or" *
        " `warn_conflicts=false` when loading it."
    return nothing
end

"""
    voltage_domain(tree, node) -> Union{VoltageDomain,Nothing}

Return `node`'s voltage domain, or `nothing`.

Equivalent to `domain_of(tree, VoltageDomain, node)`. Note that the resolved
`voltage_domain` attribute wins over domain membership, and a disagreement between the two
only warns, unless the tree's vocabulary was built with `warn_conflicts=false`. See
[`domain_of`](@ref) for the errors and the full rules.
"""
voltage_domain(tree::ChipTree, node) = domain_of(tree, VoltageDomain, node)

"""
    clock_domain(tree, node) -> Union{ClockDomain,Nothing}

Return `node`'s clock domain, or `nothing`.

Equivalent to `domain_of(tree, ClockDomain, node)`. Note that the resolved `clock_domain`
attribute wins over domain membership, and a disagreement between the two only warns, unless
the tree's vocabulary was built with `warn_conflicts=false`. See [`domain_of`](@ref) for
the errors and the full rules.
"""
clock_domain(tree::ChipTree, node) = domain_of(tree, ClockDomain, node)

"""
    validate_tree(tree::ChipTree) -> ChipTree

Check every domain definition and every node of `tree`, and return `tree`.

Throws `ArgumentError` on the first problem: a definition whose selection matches no node
and did not set `allow_empty`, or a node claimed by two definitions of the same domain type
with no attribute to settle it. Voltage domains are checked before clock domains and
definitions in name order within each, so the same tree always fails on the same problem.

Visiting every node is also what emits the whole tree's conflict warnings, so calling this
is how they are all seen at once. Each is emitted once per tree, which leaves a second call
on the same tree quiet.
"""
function validate_tree(tree::ChipTree)
    for T in (VoltageDomain, ClockDomain)
        for name in sort!(collect(keys(_domain_table(tree, T))))
            domain_members(tree, T, name)
        end
        for node in nodes(tree)
            domain_of(tree, T, node)
        end
    end
    return tree
end

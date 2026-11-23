# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    DOMAIN_ATTRIBUTES

The *Attribute* key that carries each *Domain* type: `VoltageDomain => :voltage_domain`,
`ClockDomain => :clock_domain`, `PowerModelType => :power_model`.

Keyed by the type itself, so look one up as `DOMAIN_ATTRIBUTES[VoltageDomain]`. Setting that
*Attribute* on a *Node* is what overrides membership; see [`domain_of`](@ref).
"""
const DOMAIN_ATTRIBUTES = Dict{Type,Symbol}(
    VoltageDomain => :voltage_domain,
    ClockDomain => :clock_domain,
    PowerModelType => :power_model,
)

"""
    DOMAIN_TYPES

The *Domain* types, in the order every *Domain* is checked: `VoltageDomain`, `ClockDomain`,
`PowerModelType`. A *Leaf* compiled into a chip has a value of each.
"""
const DOMAIN_TYPES = (VoltageDomain, ClockDomain, PowerModelType)

# Adding a domain type means a method here and of `_property_table`, an entry in
# `DOMAIN_ATTRIBUTES` and in `DOMAIN_TYPES`, and two fields on `ChipTree`.
"""
    _domain_table(tree::ChipTree, ::Type{T}) -> Dict{Symbol,DomainDefinition}

Return `tree`'s table of definitions for *Domain* type `T`, keyed by *Domain* name.

The table is the tree's own, so writing to it defines or replaces a *Domain*. Throws
`ArgumentError` naming the *Domain* types for any other `T`.
"""
_domain_table(tree::ChipTree, ::Type{VoltageDomain}) = tree.voltage_domains
_domain_table(tree::ChipTree, ::Type{ClockDomain}) = tree.clock_domains
_domain_table(tree::ChipTree, ::Type{PowerModelType}) = tree.power_models

function _domain_table(::ChipTree, ::Type{T}) where {T<:AbstractTypedSymbol}
    return throw(
        ArgumentError(
            "`$(_as_written(T))` is not a domain type; membership is defined for " *
            "`VoltageDomain`, `ClockDomain` and `PowerModelType` only",
        ),
    )
end

"""
    define_domain!(tree, T, name::Symbol, selection; allow_empty=false) -> DomainDefinition

Define the members of the *Domain* `name` of type `T` as the *Nodes* `selection` matches.

`T` is [`VoltageDomain`](@ref), [`ClockDomain`](@ref) or [`PowerModelType`](@ref), and
`selection` is an [`AbstractSelection`](@ref) or a pattern string. The definition is stored
on `tree`, replacing any definition of the same name and type. With `allow_empty=true` the
*Selection* is allowed to match no *Node*; otherwise [`domain_members`](@ref) and
[`validate_tree`](@ref) throw for it.

`name` is resolved against the tree's *Vocabulary* here rather than at first use: a strict
*Vocabulary* throws `ArgumentError` for an undeclared *Domain* at this call, and a
non-strict one declares it here and warns. Throws `ArgumentError` naming the *Domain* types
if `T` is none of them. Nothing is stored when either check fails.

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
    # Look the table up before resolving: `resolve!` declares the name on a non-strict
    # vocabulary, so resolving first would leave it declared by a call that then failed.
    table = _domain_table(tree, T)
    resolve!(tree.vocabulary, T, name)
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

Return the *Nodes* selected by the *Domain* `name` of type `T`, in tree pre-order.

Note that this is membership only: a *Node* whose own *Domain* *Attribute* resolves to a
different *Domain* still appears here, because the *Selection* did match it.
[`domain_of`](@ref) is what applies the precedence.

# Errors

Throws `ArgumentError`:

- naming the *Domain* types if `T` is none of them;
- naming the defined *Domains* if `name` is not one of them;
- naming `name` if the *Selection* matches nothing and the definition did not set
  `allow_empty`.
"""
function domain_members(
    tree::ChipTree, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    return _rule_members(tree, _domain_table(tree, T), T, name, :define_domain!)
end

"""
    _rule_members(tree, table, T, name::Symbol, definer::Symbol) -> Vector{Node}

Return the *Nodes* the membership rule `name` in `table`, of type `T`, selects, in tree
pre-order. Throws `ArgumentError` naming the rules defined where `name` is none, and naming
`name` where it selects nothing and did not set `allow_empty`, pointing to `definer`.
"""
function _rule_members(
    tree::ChipTree, table::AbstractDict, ::Type{T}, name::Symbol, definer::Symbol
) where {T}
    definition = get(table, name, nothing)
    if definition === nothing
        throw(
            ArgumentError(
                "no $(nameof(T)) named `:$(name)` is defined on this tree; defined are " *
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
    members = select(tree, definition.selection; allow_empty=true)
    isempty(members) &&
        !definition.allow_empty &&
        throw(
            ArgumentError(
                "the $(nameof(T)) `:$(name)` selects no node with" *
                " `$(_describe(definition.selection))`; if that is intended, write" *
                " `$(Grammar.DOMAIN.allow_empty): true` in its definition, or pass" *
                " `allow_empty=true` to `$(definer)`",
            ),
        )
    return members
end

"""
    domain_of(tree, T, node) -> Union{T,Nothing}

Return the *Domain* of type `T` that `node` belongs to, or `nothing`.

`T` is [`VoltageDomain`](@ref), [`ClockDomain`](@ref) or [`PowerModelType`](@ref), and
`node` is a [`Node`](@ref), a [`NodePath`](@ref) or a *Path* string.

The *Node*'s resolved `voltage_domain`, `clock_domain` or `power_model` *Attribute*
decides, whether set on the *Node* or inherited from an ancestor. Only when no such
*Attribute* is in force do the *Domain* definitions matching the *Node* decide: membership
fills in what the *Attribute* did not say and never overrules it. A disagreement between the
two is not reported here; [`validate_tree`](@ref) reports it.

# Errors

Throws `ArgumentError`:

- naming `node` and the *Domains* when two definitions match it and no *Attribute* settles
  the question;
- naming the *Attribute*, the value and `node` when the *Attribute* holds something that is
  not a `T`;
- naming the *Domain* types when `T` is none of them.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, VoltageDomain, :VC2);

julia> declare!(vocabulary, VoltageDomain, :VC3);

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket);

julia> core = add_node!(tree, socket, :CORE_0, :block);

julia> define_domain!(tree, VoltageDomain, :VC2, Selection("SOCKET_1/**"; kind=:block));

julia> voltage_domain(tree, core)
VoltageDomain(:VC2)

julia> set_attribute!(tree, core, :voltage_domain, VoltageDomain(:VC3));

julia> voltage_domain(tree, core)
VoltageDomain(:VC3)
```
"""
function domain_of(tree::ChipTree, ::Type{T}, node::Node) where {T<:AbstractTypedSymbol}
    # Rejects a non-domain `T` here, so the failure names the two domain types rather than
    # surfacing as a `KeyError` from the attribute table below.
    _domain_table(tree, T)
    key = DOMAIN_ATTRIBUTES[T]
    owner = _attribute_owner(node, key)
    if owner !== nothing
        value = owner.attributes[key]
        # An assertion here would report a bare `TypeError`; the attribute name and the node
        # are what make the message actionable.
        value isa T || throw(
            ArgumentError(
                "attribute `$(key)` on `$(_display(node))` holds `$(_as_written(value))` of" *
                " type `$(_as_written(typeof(value)))`, but a $(_as_written(T)) was expected",
            ),
        )
        # No warning here: a query runs on every REPL call and once per tile at compile, so a
        # warning would repeat, and remembering which were given would make a query change the
        # tree. `validate_tree` reports conflicts instead, once per node each time it runs.
        return value
    end
    found = _matching_domains(tree, T, node)
    isempty(found) && return nothing
    length(found) == 1 || throw(
        ArgumentError(
            "`$(_display(node))` is claimed by $(length(found)) $(nameof(T)) selections (" *
            join(
                (
                    "`:$(n)` by `$(_describe(_domain_table(tree, T)[n].selection))`" for
                    n in found
                ),
                ", ",
            ) *
            "); a node belongs to at most one. Narrow a selection, or set the `$(key)`" *
            " attribute on the node to override.",
        ),
    )
    return T(only(found))
end

function domain_of(
    tree::ChipTree, ::Type{T}, path::Union{AbstractString,NodePath}
) where {T<:AbstractTypedSymbol}
    return domain_of(tree, T, resolve_node(tree, path))
end

"""
    _matching_domains(tree, T, node) -> Vector{Symbol}

Return the names of every *Domain* of type `T` whose *Selection* matches `node`, sorted.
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
    _warn_domain_conflict(tree, ::Type{T}, node::Node)

Warn when `node`'s `T` *Attribute* and its `T` membership name different *Domains*.

Silent when no `T` *Attribute* is in force at `node`, when no definition selects it, or when
the definitions select exactly the *Attribute*'s *Domain*. The message says whether the
*Attribute* was set on `node` or inherited and from where, that the *Attribute* wins, and
how to silence it.
"""
function _warn_domain_conflict(
    tree::ChipTree, ::Type{T}, node::Node
) where {T<:AbstractTypedSymbol}
    key = DOMAIN_ATTRIBUTES[T]
    owner = _attribute_owner(node, key)
    owner === nothing && return nothing
    # `validate_tree` calls `domain_of` on the node first, which refuses a value of any other
    # type, so the assertion cannot fail.
    value = owner.attributes[key]::T
    found = _matching_domains(tree, T, node)
    (isempty(found) || found == [value.name]) && return nothing
    source = owner === node ? "set here" : "inherited from `$(_display(owner))`"
    @warn "`$(_display(node))`: the `$(key)` attribute says `:$(value.name)` ($(source)), but " *
        "$(nameof(T)) membership selects " *
        join(("`:$(n)`" for n in found), ", ") *
        ". The attribute wins, since the tree outranks membership. " *
        "Silence with `$(Grammar.VOCABULARY.warn_conflicts): false` in the document, or" *
        " `warn_conflicts=false` when loading it."
    return nothing
end

"""
    voltage_domain(tree, node) -> Union{VoltageDomain,Nothing}

Return `node`'s voltage *Domain*, or `nothing`.

Equivalent to `domain_of(tree, VoltageDomain, node)`. Note that the resolved
`voltage_domain` *Attribute* wins over *Domain* membership. See [`domain_of`](@ref) for the
errors and the full rules.
"""
voltage_domain(tree::ChipTree, node) = domain_of(tree, VoltageDomain, node)

"""
    clock_domain(tree, node) -> Union{ClockDomain,Nothing}

Return `node`'s clock *Domain*, or `nothing`.

Equivalent to `domain_of(tree, ClockDomain, node)`. Note that the resolved `clock_domain`
*Attribute* wins over *Domain* membership. See [`domain_of`](@ref) for the errors and the
full rules.
"""
clock_domain(tree::ChipTree, node) = domain_of(tree, ClockDomain, node)

# --- properties -------------------------------------------------------------------------

"""
    _property_table(tree::ChipTree, T) -> Dict{Symbol,<:NamedTuple}

Return `tree`'s table of properties for *Domain* type `T`, keyed by name, each a
`NamedTuple` of the properties a name of that type carries.
"""
_property_table(tree::ChipTree, ::Type{VoltageDomain}) = tree.voltage_properties
_property_table(tree::ChipTree, ::Type{ClockDomain}) = tree.clock_properties
_property_table(tree::ChipTree, ::Type{PowerModelType}) = tree.power_model_properties

function _property_table(::ChipTree, ::Type{T}) where {T<:AbstractTypedSymbol}
    return throw(
        ArgumentError(
            "`$(_as_written(T))` is not a domain type; properties are kept for " *
            "`VoltageDomain`, `ClockDomain` and `PowerModelType` only",
        ),
    )
end

"""
    domain_properties(T) -> Tuple{Vararg{Symbol}}

Return the properties a name of *Domain* type `T` carries: `(:nominal,)` for
[`VoltageDomain`](@ref), its nominal voltage in V, and for [`ClockDomain`](@ref), its
nominal frequency in Hz; `(:file,)` for [`PowerModelType`](@ref), the file its parameters
are read from, a path as written.

Throws `ArgumentError` naming the *Domain* types for any other `T`.
"""
domain_properties(::Type{VoltageDomain}) = (:nominal,)
domain_properties(::Type{ClockDomain}) = (:nominal,)
domain_properties(::Type{PowerModelType}) = (:file,)
function domain_properties(::Type{T}) where {T<:AbstractTypedSymbol}
    return throw(
        ArgumentError(
            "`$(_as_written(T))` is not a domain type; properties are kept for " *
            "`VoltageDomain`, `ClockDomain` and `PowerModelType` only",
        ),
    )
end

"""
    set_domain_property!(tree, T, name::Symbol; properties...) -> NamedTuple

Give the *Domain* `name` of type `T` its properties, replacing any it had, and return them.
A name's properties are kept apart from its membership: a *Domain* given to its *Nodes* by
*Attribute* alone, with no membership rule, carries them too.

`properties` are those [`domain_properties`](@ref)`(T)` names, every one of them:
`nominal`, a finite number above `0`, for a voltage or a clock *Domain*; `file`, a path that
is not empty, for a power model. A *Domain* given none has no properties, and its nominal
value is unknown.

`name` is resolved against the tree's *Vocabulary*, as [`define_domain!`](@ref) resolves
it: a strict *Vocabulary* throws `ArgumentError` for an undeclared name, and a non-strict
one declares it and warns.

# Errors

Throws `ArgumentError`, storing nothing:

- naming the *Domain* types if `T` is none of them;
- naming the properties of `T` where one is missing or another is given;
- naming the *Domain* and the value where a `nominal` is not finite and above `0`;
- naming the *Domain* where a `file` is empty;
- for an undeclared `name` under a strict *Vocabulary*.

# Examples
```jldoctest
julia> using CalvanaEngine.Tree: domain_property, set_domain_property!

julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, ClockDomain, :CLK_CORE);

julia> tree = ChipTree(vocabulary);

julia> set_domain_property!(tree, ClockDomain, :CLK_CORE; nominal=2e9)
(nominal = 2.0e9,)

julia> domain_property(tree, ClockDomain, :CLK_CORE, :nominal)
2.0e9

julia> set_domain_property!(tree, ClockDomain, :CLK_CORE; file="clk.yaml")
ERROR: ArgumentError: a ClockDomain carries the properties `nominal`; got `file`
[...]
```
"""
function set_domain_property!(
    tree::ChipTree, ::Type{T}, name::Symbol; properties...
) where {T<:AbstractTypedSymbol}
    table = _property_table(tree, T)
    expected = domain_properties(T)
    given = Tuple(keys(properties))
    Set(given) == Set(expected) || throw(
        ArgumentError(
            "a $(nameof(T)) carries the properties " *
            join(("`$(k)`" for k in expected), ", ") *
            "; got " *
            (isempty(given) ? "none" : join(("`$(k)`" for k in given), ", ")),
        ),
    )
    # Built field by field in the declared order, converted and checked before the name is
    # resolved, so that a value refused leaves a non-strict vocabulary as it was.
    value = valtype(table)(map(key -> properties[key], expected))
    for key in expected
        _check_property(Val(key), T, name, value[key])
    end
    resolve!(tree.vocabulary, T, name)
    table[name] = value
    return value
end

"""
    _check_property(::Val{key}, T, name::Symbol, value) -> Nothing

Throw `ArgumentError` where `value` cannot be the property `key` of the *Domain* `name` of
type `T`, naming both. Each property has a method of its own.
"""
function _check_property(::Val{:nominal}, ::Type{T}, name::Symbol, value) where {T}
    isfinite(value) && value > 0 && return nothing
    unit = T === VoltageDomain ? "V" : "Hz"
    return throw(
        ArgumentError(
            "the nominal value of the $(nameof(T)) `:$(name)` is $(value); give a finite " *
            "number above 0, in $(unit), or none where it is unknown",
        ),
    )
end

# A parameter file is checked where it is read, which is where a missing or unreadable file
# can be told apart; an empty path is the one thing wrong with the path alone.
function _check_property(::Val{:file}, ::Type{T}, name::Symbol, value) where {T}
    isempty(value) || return nothing
    return throw(
        ArgumentError(
            "the file of the $(nameof(T)) `:$(name)` is an empty path; give the path of " *
            "its power model document",
        ),
    )
end

"""
    domain_property(tree, T, name::Symbol, key::Symbol)

Return the property `key` of the *Domain* `name` of type `T`, or `nothing` where `name`
was given no properties.

Throws `ArgumentError` naming the *Domain* types if `T` is none of them, and naming the
properties of `T` if `key` is not one of them.
"""
function domain_property(
    tree::ChipTree, ::Type{T}, name::Symbol, key::Symbol
) where {T<:AbstractTypedSymbol}
    table = _property_table(tree, T)
    key in domain_properties(T) || throw(
        ArgumentError(
            "a $(nameof(T)) carries the properties " *
            join(("`$(k)`" for k in domain_properties(T)), ", ") *
            "; `$(key)` is not one",
        ),
    )
    properties = get(table, name, nothing)
    return properties === nothing ? nothing : properties[key]
end

"""
    power_model(tree, node) -> Union{PowerModelType,Nothing}

Return `node`'s power model, or `nothing`.

Equivalent to `domain_of(tree, PowerModelType, node)`. Note that the resolved `power_model`
*Attribute* wins over *Domain* membership. See [`domain_of`](@ref) for the errors and the
full rules.
"""
power_model(tree::ChipTree, node) = domain_of(tree, PowerModelType, node)

"""
    validate_tree(tree::ChipTree) -> ChipTree

Check every *Domain* definition and every *Node* of `tree`, and return `tree`.

Throws `ArgumentError` on the first problem: a definition whose *Selection* matches no
*Node* and did not set `allow_empty`, or a *Node* claimed by two definitions of the same
*Domain* type with no *Attribute* to settle it. Voltage *Domains* are checked first, then
clock *Domains*, then power models, then the *Activities*' rules, and definitions in name
order within each, so the same tree always fails on the same problem.

It also warns about every *Node* whose *Domain* *Attribute* disagrees with the *Domains* its
membership selects, once per *Node* and *Domain* type on every call, unless the tree's
*Vocabulary* was built with `warn_conflicts=false`. The *Attribute* wins such a
disagreement, so without the warning it would pass unseen: an *Attribute* on a chiplet
overrides every membership rule for the whole subtree below it.
"""
function validate_tree(tree::ChipTree)
    for T in DOMAIN_TYPES
        for name in sort!(collect(keys(_domain_table(tree, T))))
            domain_members(tree, T, name)
        end
        for node in descendants(tree)
            domain_of(tree, T, node)
            tree.vocabulary.warn_conflicts && _warn_domain_conflict(tree, T, node)
        end
    end
    for name in sort!(collect(keys(tree.activities)))
        activity_members(tree, name)
    end
    return tree
end

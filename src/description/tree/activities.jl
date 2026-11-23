# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The Activities a Node runs: an `activity` attribute, which replaces or adds to what the
# Node inherits, and membership rules, which only add. They are a set, unlike a Domain, so
# no rule of "at most one" applies, and they are kept apart from the Domains' tables for
# that reason.

"""
    define_activity!(tree, name::Symbol, selection; allow_empty=false) -> DomainDefinition

Make the *Nodes* `selection` matches run the *Activity* `name`, in addition to those their
`activity` *Attribute* gives them.

Membership only adds an *Activity*: it never removes one the *Attribute* gives, and a *Node*
two rules select runs both. `selection` is an [`AbstractSelection`](@ref) or a pattern
string. The rule is stored on `tree`, replacing any rule of the same name. With
`allow_empty=true` it may select no *Node*; otherwise [`activity_members`](@ref) and
[`validate_tree`](@ref) throw for it.

`name` is resolved against the tree's *Vocabulary* here: a strict *Vocabulary* throws
`ArgumentError` for an undeclared [`ActivityName`](@ref), and a non-strict one declares it
and warns.
"""
function define_activity!(
    tree::ChipTree, name::Symbol, selection::AbstractSelection; allow_empty::Bool=false
)
    resolve!(tree.vocabulary, ActivityName, name)
    definition = DomainDefinition(selection, allow_empty)
    tree.activities[name] = definition
    return definition
end

function define_activity!(tree::ChipTree, name::Symbol, pattern::AbstractString; kwargs...)
    return define_activity!(tree, name, Selection(pattern); kwargs...)
end

"""
    activity_members(tree, name::Symbol) -> Vector{Node}

Return the *Nodes* the membership rule of the *Activity* `name` selects, in tree pre-order.

Note that this is membership only: a *Node* given the *Activity* by its `activity`
*Attribute* alone is not listed. [`activities`](@ref) gives what a *Node* runs.

Throws `ArgumentError` naming the *Activities* defined where `name` is none of them, and
naming `name` where its rule selects nothing and did not set `allow_empty`.
"""
function activity_members(tree::ChipTree, name::Symbol)
    return _rule_members(tree, tree.activities, ActivityName, name, :define_activity!)
end

"""
    activities(tree, node) -> Vector{ActivityName}

Return the *Activities* `node` runs, sorted, each once.

`node` is a [`Node`](@ref), a [`NodePath`](@ref) or a *Path* string. Two sources give them,
and the *Node* runs every *Activity* either gives:

- **its `activity` *Attribute***, an [`ActivityList`](@ref). A list replaces what the *Node*
  inherits from its ancestors; a list with `add` adds to it. A *Node* that sets none runs
  what it inherits.
- **membership**: every *Activity* whose rule selects the *Node*. Membership only adds.

# Examples
```jldoctest
julia> using CalvanaEngine.Tree: activities, define_activity!, set_attribute!

julia> using CalvanaEngine.Vocabulary: ActivityList, ActivityName

julia> vocabulary = ChipVocabulary();

julia> foreach(name -> declare!(vocabulary, ActivityName, name), (:COMPUTE, :IO, :MEMORY));

julia> tree = ChipTree(vocabulary);

julia> cluster = add_node!(tree, "", :CLUSTER, :cluster);

julia> set_attribute!(tree, cluster, :activity, ActivityList([:COMPUTE]));

julia> core_1 = add_node!(tree, cluster, :CORE_1, :block);

julia> set_attribute!(tree, core_1, :activity, ActivityList([:IO]; add=true));

julia> define_activity!(tree, :MEMORY, "CLUSTER/CORE_1");

julia> [activity.name for activity in activities(tree, core_1)]
3-element Vector{Symbol}:
 :COMPUTE
 :IO
 :MEMORY
```
"""
function activities(tree::ChipTree, node::Node)
    found = Set(_attribute_activities(node))
    for (name, definition) in tree.activities
        matches(definition.selection, node) && push!(found, ActivityName(name))
    end
    return sort!(collect(found); by=activity -> activity.name)
end

function activities(tree::ChipTree, node::Union{AbstractString,NodePath})
    return activities(tree, resolve_node(tree, node))
end

"""
    _attribute_activities(node::Node) -> Vector{ActivityName}

Return the *Activities* `node`'s `activity` *Attribute* gives it, with what it inherits:
the nearest list that replaces, and every list that adds below it.
"""
function _attribute_activities(node::Node)
    own = get(node.attributes, :activity, nothing)
    parent = node.parent
    inherited = parent === nothing ? ActivityName[] : _attribute_activities(parent)
    own === nothing && return inherited
    own.add || return copy(own.names)
    return sort!(union(inherited, own.names); by=activity -> activity.name)
end

# A condition on `activity` holds where the Node runs the Activity by its attribute: the
# list is a set, so the condition means "contains". It reads the attribute only, as every
# condition does, never membership, which may itself be defined by a selection.
function matches(predicate::HasAttribute{ActivityName}, node::Node)
    return predicate.value in _attribute_activities(node)
end

function _describe(predicate::HasAttribute{ActivityName})
    return "$(predicate.key) contains $(_as_written(predicate.value))"
end

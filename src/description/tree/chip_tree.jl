# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# No id field, and adding one breaks two things: `==` compares nodes structurally, so an id
# makes two identical subtrees unequal, and a path stops being the only address a node has.

"""
    Node(name::Symbol, kind::NodeKind)

A node of the tree: a name, a [`NodeKind`](@ref), attributes, and children.

This constructor builds a detached node, with no parent and no children. [`add_node!`](@ref)
is what puts a node into a tree.

Note that a node is mutable and hashes over its whole subtree, so its hash changes as the
tree is built or edited. Key a `Dict` on the node's [`NodePath`](@ref) rather than on a `Node`.
"""
mutable struct Node
    "The node's name, unique among its siblings."
    const name::Symbol
    "The node's kind, which a [`KindTable`](@ref) reads to decide what may nest inside it."
    const kind::NodeKind
    "The node's parent, or `nothing` for the tree's root and for a node not yet added."
    parent::Union{Nothing,Node}
    "The node's children, in the order they were added."
    const children::Vector{Node}
    "The attributes set on this node itself; [`resolved_attribute`](@ref) gives the inherited value."
    const attributes::Dict{Symbol,Any}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function Node(
        name::Symbol,
        kind::NodeKind,
        parent::Union{Nothing,Node},
        children::Vector{Node},
        attributes::Dict{Symbol,Any},
    )
        return new(name, kind, parent, children, attributes)
    end
end

function Node(name::Symbol, kind::NodeKind)
    return Node(name, kind, nothing, Node[], Dict{Symbol,Any}())
end

Base.show(io::IO, node::Node) = print(io, "Node(:", node.name, ", ", node.kind, ")")

"""
    isroot(node::Node) -> Bool

Return whether `node` is a tree's root: the implicit node every path is resolved from, which
no description writes.

Note that a node built with [`Node`](@ref) and not yet added to a tree has no parent either,
but is not a root.
"""
isroot(node::Node) = node.kind == ROOT_KIND

"""
    isleaf(node::Node) -> Bool

Return whether `node` has no children.

This is a property of the node, not of its kind: a node of any kind is a leaf while it
contains nothing.
"""
isleaf(node::Node) = isempty(node.children)

"""
    path_segments(node::Node) -> Vector{Symbol}

Return `node`'s names from the root downwards, excluding the root itself.

`node`'s own name is the last segment, and the root gives an empty vector. The result is a
fresh vector each call.
"""
function path_segments(node::Node)
    segments = Symbol[]
    current = node
    while current !== nothing && !isroot(current)
        push!(segments, current.name)
        current = current.parent
    end
    return reverse!(segments)
end

"""
    NodePath(node::Node)

Return `node`'s absolute path. The root's path is `/`, carrying no segments.

# Examples
```jldoctest
julia> tree = ChipTree(ChipVocabulary());

julia> socket = add_node!(tree, "", :SOCKET_1, :socket);

julia> NodePath(socket)
NodePath("/SOCKET_1")
```
"""
Paths.NodePath(node::Node) = NodePath(path_segments(node), true)

"""
    ChipTree(vocabulary::ChipVocabulary; kinds=DEFAULT_KIND_TABLE)

A tree of [`Node`](@ref)s validated against `vocabulary`, together with its domain
definitions.

`kinds` decides which kind may nest inside which; see [`KindTable`](@ref). The root node is
created here, and nodes are added to it with [`add_node!`](@ref).

The struct is immutable, the nodes and tables it holds are not. Note that a tree hashes
over every node, so its hash changes whenever a node, an attribute or a domain definition
changes; key a `Dict` on a finished tree only.
"""
struct ChipTree
    "The vocabulary the tree's attribute values are declared in."
    vocabulary::ChipVocabulary
    "The kind table deciding which kind may nest inside which."
    kinds::KindTable
    "The tree's root, the `/` node: always present, and never among its own [`descendants`](@ref)."
    root::Node
    "The voltage domains' membership rules, keyed by domain name."
    voltage_domains::Dict{Symbol,DomainDefinition}
    "The clock domains' membership rules, keyed by domain name."
    clock_domains::Dict{Symbol,DomainDefinition}
end

function ChipTree(vocabulary::ChipVocabulary; kinds::KindTable=DEFAULT_KIND_TABLE)
    return ChipTree(
        vocabulary,
        kinds,
        Node(Grammar.ROOT, ROOT_KIND),
        Dict{Symbol,DomainDefinition}(),
        Dict{Symbol,DomainDefinition}(),
    )
end

function Base.show(io::IO, tree::ChipTree)
    print(
        io,
        "ChipTree(",
        length(descendants(tree)),
        " nodes, ",
        length(tree.voltage_domains),
        " voltage domains, ",
        length(tree.clock_domains),
        " clock domains)",
    )
    return nothing
end

# --- resolution ---------------------------------------------------------------------

"""
    resolve_node(tree::ChipTree, path) -> Node
    resolve_node(node::Node, path) -> Node

Find the node that `path` leads to, and return it.

`path` is a [`NodePath`](@ref) or a string. An absolute path is followed from the root. A
relative path is followed from `node`, or from the root when a tree is given. An empty path
leads to the starting point itself, so `""` names the root of a tree.

The node returned is the tree's own, not a copy: changing it changes the tree.

Throws `ArgumentError` if `path` leads to no node. The message says how far the path did
resolve and which children exist at that point.
"""
function resolve_node(tree::ChipTree, path::Union{AbstractString,NodePath})
    return resolve_node(tree.root, path)
end
resolve_node(node::Node, path::AbstractString) = resolve_node(node, NodePath(path))

function resolve_node(node::Node, path::NodePath)
    current::Node = path.absolute ? _top_of(node) : node
    for (index, segment) in enumerate(path.segments)
        child = _child_named(current, segment)
        if child === nothing
            reached = NodePath(path.segments[1:(index - 1)], path.absolute)
            available = [String(c.name) for c in current.children]
            throw(
                ArgumentError(
                    "no node `$(segment)` under `$(_display(current))` while resolving " *
                    "`$(string(path))` (resolved as far as `$(string(reached))`); available " *
                    "children are " *
                    (isempty(available) ? "none" : join(("`" .* available .* "`"), ", ")),
                ),
            )
        end
        current = child
    end
    return current
end

"""
    tryresolve_node(tree::ChipTree, path) -> Union{Node,Nothing}
    tryresolve_node(node::Node, path) -> Union{Node,Nothing}

Return the node at `path`, or `nothing` if there is none.

[`resolve_node`](@ref) resolves `path` the same way; the only difference is that a missing
node comes back as `nothing` instead of throwing.
"""
function tryresolve_node(tree::ChipTree, path::Union{AbstractString,NodePath})
    return tryresolve_node(tree.root, path)
end
tryresolve_node(node::Node, path::AbstractString) = tryresolve_node(node, NodePath(path))

function tryresolve_node(node::Node, path::NodePath)
    current::Node = path.absolute ? _top_of(node) : node
    for segment in path.segments
        child = _child_named(current, segment)
        child === nothing && return nothing
        current = child
    end
    return current
end

"""
    _top_of(node::Node) -> Node

Return `node`'s topmost ancestor, or `node` itself when it has no parent. That is the tree's
root only when `node` is in a tree.
"""
function _top_of(node::Node)
    current::Node = node
    while true
        parent = current.parent
        parent === nothing && return current
        current = parent
    end
end

# Linear scan rather than an index: sibling counts are small and the authored order is what
# emission has to preserve.
"""
    _child_named(node::Node, name::Symbol) -> Union{Node,Nothing}

Return the child of `node` called `name`, or `nothing` when it has no such child.
"""
function _child_named(node::Node, name::Symbol)
    for child in node.children
        child.name === name && return child
    end
    return nothing
end

"""
    _display(node::Node) -> String

Return `node`'s absolute path as a string, for naming it in an error message.
"""
_display(node::Node) = string(NodePath(node))

# `/` separates path segments, so a name containing one renders as a path that resolves
# elsewhere or not at all; the glob characters would be read as a pattern by `Selection`
# rather than matched literally.
"""
    _ILLEGAL_NAME_CHARS

The characters a node name may not contain, because a path could not carry them.
"""
const _ILLEGAL_NAME_CHARS = ('/', '*', '?', '[', ']')

"""
    _check_name(name::Symbol)

Validate that `name` is a legal node name.

Throws `ArgumentError` if `name` is empty or contains any of `/`, `*`, `?`, `[`, `]`.
"""
function _check_name(name::Symbol)
    text = String(name)
    isempty(text) && throw(
        ArgumentError("a node name cannot be empty; a path segment must name something")
    )
    for char in _ILLEGAL_NAME_CHARS
        occursin(char, text) && throw(
            ArgumentError(
                "node name `$(text)` contains `$(char)`, which a path cannot carry;" *
                " names may not contain any of " *
                join(("`" * string(c) * "`" for c in _ILLEGAL_NAME_CHARS), ", "),
            ),
        )
    end
    return nothing
end

# --- construction -------------------------------------------------------------------

"""
    add_node!(tree::ChipTree, parent, name::Symbol, kind; attributes=Dict()) -> Node

Create a node called `name` under `parent` and return it.

- **Arguments**: `parent` is a [`Node`](@ref), a [`NodePath`](@ref) or a path string, `""`
  being the root; `kind` is a [`NodeKind`](@ref) or the `Symbol` naming one.
- **Mutation**: the new node is appended after `parent`'s existing children and takes
  `parent` as its parent. Nothing else in the tree is touched.
- **Order**: children stay in the order they were added, which is the order emission and
  [`descendants`](@ref) preserve.
- **Attributes**: each key of `attributes` is passed through `Symbol` and set with
  [`set_attribute!`](@ref), so each is validated against the tree's vocabulary and lands on
  the new node alone. They are applied in sorted key order.

# Errors

Throws `ArgumentError` if:

- `parent` is a path naming no node, or a node of another tree;
- `name` is empty or contains any of `/`, `*`, `?`, `[`, `]`;
- `kind` is not one the tree's [`KindTable`](@ref) declares;
- `kind` may not nest inside the parent's kind;
- `parent` already has a child called `name`;
- an attribute key or value is rejected by the tree's vocabulary.

Nothing is left behind by a failed call: the node is added only once every check passes.

# Examples
```jldoctest
julia> tree = ChipTree(ChipVocabulary());

julia> add_node!(tree, "", :SOCKET_1, :socket);

julia> add_node!(tree, "SOCKET_1", :COMPUTE, :chiplet)
Node(:COMPUTE, NodeKind(:chiplet))
```
"""
function add_node!(
    tree::ChipTree,
    parent::Node,
    name::Symbol,
    kind::NodeKind;
    attributes::AbstractDict=Dict{Symbol,Any}(),
)
    _check_name(name)
    _top_of(parent) === tree.root || throw(
        ArgumentError(
            "`$(_display(parent))` is not a node of `tree`; a parent from another tree would" *
            " be validated against the wrong vocabulary and the node would land in that tree",
        ),
    )
    kind = resolve_kind(tree.kinds, kind.name)
    can_contain(tree.kinds, parent.kind, kind) || throw(
        ArgumentError(
            "cannot add `$(name)` of kind `$(kind.name)` under `$(_display(parent))`:" *
            " `$(kind.name)` (level $(kind_level(tree.kinds, kind))) must be deeper than" *
            " `$(parent.kind.name)` (level $(kind_level(tree.kinds, parent.kind)))",
        ),
    )
    if _child_named(parent, name) !== nothing
        throw(
            ArgumentError(
                "`$(_display(parent))` already has a child named `$(name)`; sibling " *
                "names must be unique",
            ),
        )
    end
    node = Node(name, kind, parent, Node[], Dict{Symbol,Any}())
    # Attributes are set before the node joins `parent`, so a rejected one throws with the
    # tree unchanged rather than leaving the node behind. `_display` works either way: the
    # node takes `parent` at construction.
    for key in sort!(collect(keys(attributes)))
        set_attribute!(tree, node, Symbol(key), attributes[key])
    end
    push!(parent.children, node)
    return node
end

function add_node!(
    tree::ChipTree,
    parent::Union{Node,AbstractString,NodePath},
    name::Symbol,
    kind::Symbol;
    kwargs...,
)
    return add_node!(tree, parent, name, NodeKind(kind); kwargs...)
end

function add_node!(
    tree::ChipTree,
    parent::Union{AbstractString,NodePath},
    name::Symbol,
    kind::NodeKind;
    kwargs...,
)
    return add_node!(tree, resolve_node(tree, parent), name, kind; kwargs...)
end

"""
    set_attribute!(tree::ChipTree, node, key::Symbol, value) -> value

Set attribute `key` on `node` itself and return `value`.

`node` is a [`Node`](@ref), a [`NodePath`](@ref) or a path string. A key set here replaces
any value already set on `node`, and overrides whatever `node` would otherwise inherit, for
`node` and everything below it. `value` is stored as given, not copied.

Throws `ArgumentError`, opening with the node's path, if `key` is not an attribute key or
`value` is not a legal value for it. The value is validated first, so a rejected one leaves
the node unchanged. On a non-strict vocabulary an undeclared value is declared instead, and
warned about.
"""
function set_attribute!(tree::ChipTree, node::Node, key::Symbol, value)
    validate_attribute!(tree.vocabulary, key, value; context="at `$(_display(node))`")
    node.attributes[key] = value
    return value
end

function set_attribute!(
    tree::ChipTree, node::Union{AbstractString,NodePath}, key::Symbol, value
)
    return set_attribute!(tree, resolve_node(tree, node), key, value)
end

# --- attributes ---------------------------------------------------------------------

"""
    resolved_attribute(node::Node, key::Symbol) -> Any
    resolved_attribute(node::Node, key::Symbol, default) -> Any

Return the value of attribute `key` at `node`, inherited from the nearest ancestor that
sets it.

A value on `node` itself wins over an inherited one; otherwise the search walks up to the
root and stops at the first ancestor that sets `key`. Without a `default`, an attribute set
nowhere between `node` and the root throws `ArgumentError` naming the node's path; with one,
`default` is returned instead and nothing is thrown.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, PowerModel, :cmos);

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket; attributes=Dict(:power_model => PowerModel(:cmos)));

julia> block = add_node!(tree, socket, :CORE_0, :block);

julia> resolved_attribute(block, :power_model)
PowerModel(:cmos)
```

See also [`own_attributes`](@ref).
"""
function resolved_attribute(node::Node, key::Symbol)
    owner = _attribute_owner(node, key)
    owner === nothing && throw(
        ArgumentError(
            "no attribute `$(key)` at `$(_display(node))` or any ancestor; set it on this" *
            " node or above it",
        ),
    )
    return owner.attributes[key]
end

function resolved_attribute(node::Node, key::Symbol, default)
    owner = _attribute_owner(node, key)
    return owner === nothing ? default : owner.attributes[key]
end

"""
    hasattribute(node::Node, key::Symbol) -> Bool

Return whether `key` resolves at `node`, by inheritance or directly.
"""
hasattribute(node::Node, key::Symbol) = _attribute_owner(node, key) !== nothing

"""
    _attribute_owner(node::Node, key::Symbol) -> Union{Node,Nothing}

Return the node that carries `key` for `node`: `node` itself when set directly, an ancestor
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
    own_attributes(node::Node) -> Dict{Symbol,Any}

Return a copy of the attributes set on `node` itself, not those it inherits.

Writing to the returned dictionary does not change the node; use [`set_attribute!`](@ref),
which validates the key and the value.
"""
own_attributes(node::Node) = copy(node.attributes)

# --- traversal and selection ---------------------------------------------------------

"""
    descendants(tree::ChipTree) -> Vector{Node}
    descendants(node::Node) -> Vector{Node}

Return every node below `node`, or below the tree's root, in pre-order, siblings in the order
they were added.

`node` itself is not included, so a leaf gives an empty vector, and neither is the root of a
tree. The vector is fresh, but the nodes in it are the tree's own: changing one changes the
tree.
"""
descendants(tree::ChipTree) = descendants(tree.root)

function descendants(node::Node)
    result = Node[]
    for child in node.children
        push!(result, child)
        append!(result, descendants(child))
    end
    return result
end

"""
    matches(predicate::AbstractPredicate, node::Node) -> Bool
    matches(selection::AbstractSelection, node::Node) -> Bool

Return whether `node` satisfies `predicate`, or matches `selection`.

An attribute predicate is tested against the resolved value, so an inherited one counts. A
[`Selection`](@ref) matches when its pattern matches `node`'s path from the root and every
one of its predicates holds; a [`SelectionUnion`](@ref) matches when any part does.
"""
function matches end

matches(predicate::HasKind, node::Node) = node.kind == predicate.kind

function matches(predicate::HasAttribute, node::Node)
    hasattribute(node, predicate.key) || return false
    return resolved_attribute(node, predicate.key) == predicate.value
end

function matches(selection::Selection, node::Node)
    matches(selection.pattern, path_segments(node)) || return false
    return all(predicate -> matches(predicate, node), selection.predicates)
end

function matches(selection::SelectionUnion, node::Node)
    return any(part -> matches(part, node), selection.parts)
end

# Public, and deliberately never exported. DataFrames exports a `select` of its own, and when
# two packages both export a name, a module using both can call neither without qualifying it.
"""
    select(tree::ChipTree, selection; allow_empty=false) -> Vector{Node}

Return the nodes matching `selection`, in tree pre-order.

`selection` is an [`AbstractSelection`](@ref) or a pattern string, a string being read as a
[`Selection`](@ref) with no predicates. The root is never a candidate, and an attribute
predicate is tested against the resolved value, so an inherited one counts.

Throws `ArgumentError` describing the selection, predicates included, if it matches no node,
unless `allow_empty=true`, in which case an empty vector comes back instead.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket);

julia> add_node!(tree, socket, :CORE_0, :block);

julia> only(select(tree, Selection("SOCKET_1/*"; kind=:block)))
Node(:CORE_0, NodeKind(:block))
```
"""
function select(tree::ChipTree, selection::AbstractSelection; allow_empty::Bool=false)
    result = filter(node -> matches(selection, node), descendants(tree))
    if isempty(result) && !allow_empty
        throw(
            ArgumentError(
                "selection `$(_describe(selection))` matched no nodes; if that is " *
                "intended pass `allow_empty=true`",
            ),
        )
    end
    return result
end

function select(tree::ChipTree, pattern::AbstractString; kwargs...)
    return select(tree, Selection(pattern); kwargs...)
end

# Keep the predicates in it, not just the path: either half can be why nothing matched.
"""
    _describe(selection::AbstractSelection) -> String
    _describe(predicate::AbstractPredicate) -> String

Render a selection or a predicate as prose, for the message when nothing matched.
"""
function _describe(selection::Selection)
    return if isempty(selection.predicates)
        string(selection.pattern)
    else
        string(selection.pattern) *
        " where " *
        join((_describe(predicate) for predicate in selection.predicates), " and ")
    end
end

function _describe(selection::SelectionUnion)
    return join((_describe(part) for part in selection.parts), " + ")
end
_describe(predicate::HasKind) = "kind == $(predicate.kind.name)"
_describe(predicate::HasAttribute) = "$(predicate.key) == $(repr(predicate.value))"

# --- equality -------------------------------------------------------------------------

"""
    Base.:(==)(a::Node, b::Node) -> Bool

Compare `a` and `b` structurally: name, kind, own attributes, and children in order.

The parent link is not compared, so two subtrees are equal wherever they hang.
"""
function Base.:(==)(a::Node, b::Node)
    a.name == b.name || return false
    a.kind == b.kind || return false
    a.attributes == b.attributes || return false
    length(a.children) == length(b.children) || return false
    return all(pair -> pair[1] == pair[2], zip(a.children, b.children))
end

"""
    Base.hash(node::Node, h::UInt) -> UInt

Hash `node` over the same fields [`==`](@ref) compares: name, kind, own attributes and
children.

Equal nodes hash equally wherever they hang, since the parent link is in neither.

!!! warning "The hash changes when the node or any descendant is mutated"
    A `Node` used as a `Dict` key and then modified becomes unfindable. Hash a finished
    tree, or key on the node's [`NodePath`](@ref) instead.
"""
function Base.hash(node::Node, h::UInt)
    h = hash(:Node, h)
    h = hash(node.name, h)
    h = hash(node.kind, h)
    h = hash(node.attributes, h)
    for child in node.children
        h = hash(child, h)
    end
    return h
end

"""
    Base.:(==)(a::ChipTree, b::ChipTree) -> Bool

Compare `a` and `b` by kind table, root subtree and domain definitions.

The vocabulary is not compared: two trees holding the same nodes are equal even when they
were built against different vocabularies.
"""
function Base.:(==)(a::ChipTree, b::ChipTree)
    a.kinds == b.kinds || return false
    a.root == b.root || return false
    a.voltage_domains == b.voltage_domains || return false
    return a.clock_domains == b.clock_domains
end

"""
    Base.hash(tree::ChipTree, h::UInt) -> UInt

Hash `tree` over the same fields [`==`](@ref) compares: kind table, root subtree and domain
definitions. The vocabulary is not among them.

!!! warning "The hash changes when any node, attribute or domain is edited"
    A `ChipTree` used as a `Dict` key and then modified becomes unfindable. Hash a finished
    tree.
"""
function Base.hash(tree::ChipTree, h::UInt)
    h = hash(:ChipTree, h)
    h = hash(tree.kinds, h)
    h = hash(tree.root, h)
    h = hash(tree.voltage_domains, h)
    return hash(tree.clock_domains, h)
end

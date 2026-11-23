# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# No id field, and adding one breaks two things: `==` compares nodes structurally, so an id
# makes two identical subtrees unequal, and a path stops being the only address a node has.

"""
    Node(name::Symbol, kind::NodeKind)

A *Node* of the tree: a name, a [`NodeKind`](@ref), *Attributes*, and children.

Its fields are read as `node.name`, `node.kind`, `node.parent` (`nothing` for the *Root* and
for a *Node* not yet added) and `node.children` (in the order they were added); its own
*Attributes* are read with [`own_attributes`](@ref). [`add_node!`](@ref) and
[`set_attribute!`](@ref) change them.

This constructor builds a detached *Node*, with no parent and no children.
[`add_node!`](@ref) is what puts a *Node* into a tree.

Note that a *Node* is mutable and hashes over its whole subtree, so its hash changes as the
tree is built or edited. Key a `Dict` on the *Node*'s [`NodePath`](@ref) rather than on a
`Node`.
"""
mutable struct Node
    "The *Node*'s name, unique among its siblings."
    const name::Symbol
    "The *Node*'s *Kind*, which a [`KindTable`](@ref) reads to decide what may nest inside it."
    const kind::NodeKind
    "The *Node*'s parent, or `nothing` for the tree's *Root* and for a *Node* not yet added."
    parent::Union{Nothing,Node}
    "The *Node*'s children, in the order they were added."
    const children::Vector{Node}
    "The *Attributes* set on this *Node* itself; [`resolved_attribute`](@ref) gives the inherited value."
    const attributes::Dict{Symbol,Any}
end

function Node(name::Symbol, kind::NodeKind)
    return Node(name, kind, nothing, Node[], Dict{Symbol,Any}())
end

Base.show(io::IO, node::Node) = print(io, "Node(:", node.name, ", ", node.kind, ")")

"""
    isroot(node::Node) -> Bool

Return whether `node` is a tree's *Root*: the implicit *Node* every *Path* is resolved from,
which no description writes.

Note that a *Node* built with [`Node`](@ref) and not yet added to a tree has no parent
either, but is not a *Root*.
"""
isroot(node::Node) = node.kind == ROOT_KIND

"""
    isleaf(node::Node) -> Bool

Return whether `node` has no children.

This is a property of the *Node*, not of its *Kind*: a *Node* of any *Kind* is a *Leaf*
while it contains nothing.
"""
isleaf(node::Node) = isempty(node.children)

"""
    path_segments(node::Node) -> Vector{Symbol}

Return `node`'s names from the *Root* downwards, excluding the *Root* itself.

`node`'s own name is the last segment, and the *Root* gives an empty vector. The result is a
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

Return `node`'s absolute *Path*. The *Root*'s *Path* is `/`, carrying no segments.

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
    ChipTree(vocabulary::ChipVocabulary; kinds=KindTable())

A tree of [`Node`](@ref)s validated against `vocabulary`, together with its *Domain*
definitions.

`kinds` decides which *Kind* may nest inside which; see [`KindTable`](@ref). The *Root* is
created here, and *Nodes* are added to it with [`add_node!`](@ref).

The struct is immutable, the *Nodes* and tables it holds are not. Note that a tree hashes
over every *Node*, so its hash changes whenever a *Node*, an *Attribute* or a *Domain*
definition changes; key a `Dict` on a finished tree only.
"""
struct ChipTree
    "The *Vocabulary* the tree's *Attribute* values are declared in."
    vocabulary::ChipVocabulary
    "The *Kind* table deciding which *Kind* may nest inside which."
    kinds::KindTable
    "The tree's *Root*, the `/` *Node*: always present, and never among its own [`descendants`](@ref)."
    root::Node
    "The voltage *Domains*' membership rules, keyed by *Domain* name."
    voltage_domains::Dict{Symbol,DomainDefinition}
    "The clock *Domains*' membership rules, keyed by *Domain* name."
    clock_domains::Dict{Symbol,DomainDefinition}
    "The power models' membership rules, keyed by power-model name."
    power_models::Dict{Symbol,DomainDefinition}
    "The *Activities*' membership rules, keyed by *Activity* name."
    activities::Dict{Symbol,DomainDefinition}
    "The voltage *Domains*' properties, keyed by *Domain* name: each one's `nominal`, in V."
    voltage_properties::Dict{Symbol,@NamedTuple{nominal::Float64}}
    "The clock *Domains*' properties, keyed by *Domain* name: each one's `nominal`, in Hz."
    clock_properties::Dict{Symbol,@NamedTuple{nominal::Float64}}
    "The power models' properties, keyed by power-model name: each one's parameter `file`."
    power_model_properties::Dict{Symbol,@NamedTuple{file::String}}
end

function ChipTree(vocabulary::ChipVocabulary; kinds::KindTable=DEFAULT_KIND_TABLE)
    return ChipTree(
        vocabulary,
        kinds,
        Node(Grammar.ROOT, ROOT_KIND),
        Dict{Symbol,DomainDefinition}(),
        Dict{Symbol,DomainDefinition}(),
        Dict{Symbol,DomainDefinition}(),
        Dict{Symbol,DomainDefinition}(),
        Dict{Symbol,@NamedTuple{nominal::Float64}}(),
        Dict{Symbol,@NamedTuple{nominal::Float64}}(),
        Dict{Symbol,@NamedTuple{file::String}}(),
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
        " clock domains, ",
        length(tree.power_models),
        " power models, ",
        length(tree.activities),
        " activities)",
    )
    return nothing
end

# --- resolution ---------------------------------------------------------------------

"""
    resolve_node(tree::ChipTree, path) -> Node
    resolve_node(node::Node, path) -> Node

Find the *Node* that `path` leads to, and return it.

`path` is a [`NodePath`](@ref) or a string. An absolute *Path* is followed from the *Root*.
A relative *Path* is followed from `node`, or from the *Root* when a tree is given. An empty
*Path* leads to the starting point itself, so `""` names the *Root* of a tree.

The *Node* returned is the tree's own, not a copy: changing it changes the tree.

Throws `ArgumentError` if `path` leads to no *Node*. The message says how far the *Path* did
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

Return the *Node* at `path`, or `nothing` if there is none.

[`resolve_node`](@ref) resolves `path` the same way; the only difference is that a missing
*Node* comes back as `nothing` instead of throwing.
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
*Root* only when `node` is in a tree.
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

Return `node`'s absolute *Path* as a string, for naming it in an error message.
"""
_display(node::Node) = string(NodePath(node))

# `/` separates path segments, so a name containing one renders as a path that resolves
# elsewhere or not at all; the glob characters would be read as a pattern by `Selection`
# rather than matched literally.
"""
    _ILLEGAL_NAME_CHARS

The characters a *Node* name may not contain, because a *Path* could not carry them.
"""
const _ILLEGAL_NAME_CHARS = ('/', '*', '?', '[', ']')

"""
    _check_name(name::Symbol)

Validate that `name` is a legal *Node* name.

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

Create a *Node* called `name` under `parent` and return it.

- **Arguments**: `parent` is a [`Node`](@ref), a [`NodePath`](@ref) or a *Path* string, `""`
  being the *Root*; `kind` is a [`NodeKind`](@ref) or the `Symbol` naming one.
- **Mutation**: the new *Node* is appended after `parent`'s existing children and takes
  `parent` as its parent. Nothing else in the tree is touched.
- **Order**: children stay in the order they were added, which is the order emission and
  [`descendants`](@ref) preserve.
- **Attributes**: each key of `attributes` is passed through `Symbol` and set with
  [`set_attribute!`](@ref), so each is validated against the tree's *Vocabulary* and lands
  on the new *Node* alone. They are applied in sorted key order.

# Errors

Throws `ArgumentError` if:

- `parent` is a *Path* naming no *Node*, or a *Node* of another tree;
- `name` is empty or contains any of `/`, `*`, `?`, `[`, `]`;
- `kind` is not one the tree's [`KindTable`](@ref) declares;
- `kind` may not nest inside the parent's *Kind*;
- `parent` already has a child called `name`;
- one *Attribute* key is given twice, as a `Symbol` and as a `String`;
- an *Attribute* key or value is rejected by the tree's *Vocabulary*.

Nothing is left behind by a failed call: the *Node* is added only once every check passes.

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
    # Keys are converted before sorting: a `String` and a `Symbol` do not compare.
    given = Dict{Symbol,Any}()
    for (key, value) in attributes
        symbol = Symbol(key)
        haskey(given, symbol) && throw(
            ArgumentError(
                "attribute `$(symbol)` is given twice, as a `Symbol` and as a `String`"
            ),
        )
        given[symbol] = value
    end
    for key in sort!(collect(keys(given)))
        set_attribute!(tree, node, key, given[key])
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

Set *Attribute* `key` on `node` itself and return `value`.

`node` is a [`Node`](@ref), a [`NodePath`](@ref) or a *Path* string. A key set here replaces
any value already set on `node`, and overrides whatever `node` would otherwise inherit, for
`node` and everything below it. `value` is stored as given, not copied.

Throws `ArgumentError`, opening with the *Node*'s *Path*, if `key` is not an *Attribute* key
or `value` is not a legal value for it. The value is validated first, so a rejected one
leaves the *Node* unchanged. On a non-strict *Vocabulary* an undeclared value is declared
instead, and warned about.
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

Return the value of *Attribute* `key` at `node`, inherited from the nearest ancestor that
sets it.

A value on `node` itself wins over an inherited one; otherwise the search walks up to the
*Root* and stops at the first ancestor that sets `key`. Without a `default`, an *Attribute*
set nowhere between `node` and the root throws `ArgumentError` naming the *Node*'s *Path*;
with one, `default` is returned instead and nothing is thrown.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, PowerModelType, :cmos);

julia> tree = ChipTree(vocabulary);

julia> socket = add_node!(tree, "", :SOCKET_1, :socket; attributes=Dict(:power_model => PowerModelType(:cmos)));

julia> block = add_node!(tree, socket, :CORE_0, :block);

julia> resolved_attribute(block, :power_model)
PowerModelType(:cmos)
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

Return the *Node* that carries `key` for `node`: `node` itself when set directly, an
ancestor when inherited, `nothing` when nothing between `node` and the *Root* sets it.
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

Return a copy of the *Attributes* set on `node` itself, not those it inherits.

Writing to the returned dictionary does not change the *Node*; use [`set_attribute!`](@ref),
which validates the key and the value.
"""
own_attributes(node::Node) = copy(node.attributes)

# --- traversal and selection ---------------------------------------------------------

"""
    descendants(tree::ChipTree) -> Vector{Node}
    descendants(node::Node) -> Vector{Node}

Return every *Node* below `node`, or below the tree's *Root*, in pre-order, siblings in the
order they were added.

`node` itself is not included, so a *Leaf* gives an empty vector, and neither is the *Root*
of a tree. The vector is fresh, but the *Nodes* in it are the tree's own: changing one
changes the tree.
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

An *Attribute* predicate is tested against the resolved value, so an inherited one counts. A
[`Selection`](@ref) matches when its pattern matches `node`'s *Path* from the *Root* and
every one of its predicates holds; a [`SelectionUnion`](@ref) matches when any part does.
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

Return the *Nodes* matching `selection`, in tree pre-order.

`selection` is an [`AbstractSelection`](@ref) or a pattern string, a string being read as a
[`Selection`](@ref) with no predicates. The *Root* is never a candidate, and an *Attribute*
predicate is tested against the resolved value, so an inherited one counts.

Throws `ArgumentError` describing the *Selection*, predicates included, if it matches no
*Node*, unless `allow_empty=true`, in which case an empty vector comes back instead.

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

Render a *Selection* or a predicate as prose, for the message when nothing matched.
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
_describe(predicate::HasAttribute) = "$(predicate.key) == $(_as_written(predicate.value))"

# --- equality -------------------------------------------------------------------------

"""
    Base.:(==)(a::Node, b::Node) -> Bool

Compare `a` and `b` structurally: name, *Kind*, own *Attributes*, and children in order.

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

Hash `node` over the same fields [`==`](@ref) compares: name, *Kind*, own *Attributes* and
children.

Equal *Nodes* hash equally wherever they hang, since the parent link is in neither.

!!! warning "The hash changes when the node or any descendant is mutated"
    A `Node` used as a `Dict` key and then modified becomes unfindable. Hash a finished
    tree, or key on the *Node*'s [`NodePath`](@ref) instead.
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

Compare `a` and `b` by *Kind* table, *Root* subtree and *Domain* definitions.

The *Vocabulary* is not compared: two trees holding the same *Nodes* are equal even when
they were built against different vocabularies.
"""
function Base.:(==)(a::ChipTree, b::ChipTree)
    a.kinds == b.kinds || return false
    a.root == b.root || return false
    a.voltage_domains == b.voltage_domains || return false
    a.clock_domains == b.clock_domains || return false
    a.power_models == b.power_models || return false
    a.activities == b.activities || return false
    a.voltage_properties == b.voltage_properties || return false
    a.clock_properties == b.clock_properties || return false
    return a.power_model_properties == b.power_model_properties
end

"""
    Base.hash(tree::ChipTree, h::UInt) -> UInt

Hash `tree` over the same fields [`==`](@ref) compares: *Kind* table, *Root* subtree and
*Domain* definitions. The *Vocabulary* is not among them.

!!! warning "The hash changes when any node, attribute or domain is edited"
    A `ChipTree` used as a `Dict` key and then modified becomes unfindable. Hash a finished
    tree.
"""
function Base.hash(tree::ChipTree, h::UInt)
    h = hash(:ChipTree, h)
    h = hash(tree.kinds, h)
    h = hash(tree.root, h)
    h = hash(tree.voltage_domains, h)
    h = hash(tree.clock_domains, h)
    h = hash(tree.power_models, h)
    h = hash(tree.activities, h)
    h = hash(tree.voltage_properties, h)
    h = hash(tree.clock_properties, h)
    return hash(tree.power_model_properties, h)
end

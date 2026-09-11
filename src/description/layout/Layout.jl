# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Layout

The logical tree: [`ChipTree`](@ref) and its [`Node`](@ref)s, the [`KindTable`](@ref) saying
which kind may nest inside which, attributes that inherit down the tree, [`NodePath`](@ref)
addressing, [`Selection`](@ref) globs over paths, and domain membership.

Kinds, names and attribute values are checked as each node is added, so a malformed tree
throws from [`add_node!`](@ref) rather than from a later pass. [`validate_tree`](@ref) adds
the checks only a finished tree can make: an empty domain, or a node two domains claim.

`CalvanaEngine` exports [`ChipTree`](@ref); reach the rest by qualifying them as
`CalvanaEngine.Layout.select`, or by importing them by name.
"""
module Layout

using ..Grammar
using ..Vocabulary
using ..Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    Class,
    ClockDomain,
    VoltageDomain,
    _symbol_tag,
    validate_attribute

public AbstractPredicate,
    AbstractSelection,
    AnyDepth,
    AnySegment,
    ChipTree,
    DEFAULT_KIND_TABLE,
    DEFAULT_PACKAGE_KINDS,
    DEFAULT_TREE_KINDS,
    DOMAIN_ATTRIBUTES,
    DomainDefinition,
    HasAttribute,
    HasKind,
    KindTable,
    NamePattern,
    Node,
    NodeKind,
    NodePath,
    PathPattern,
    ROOT_KIND,
    Selection,
    SelectionUnion,
    add_node!,
    can_contain,
    clock_domain,
    define_domain!,
    domain_members,
    domain_of,
    hasattribute,
    haskind,
    haspackagekind,
    isclosed,
    isroot,
    kind_names,
    level,
    matches,
    nodes,
    own_attributes,
    path,
    path_segments,
    resolve_kind,
    resolve_node,
    resolved_attribute,
    select,
    set_attribute!,
    tryresolve_node,
    validate_tree,
    voltage_domain

"""
    AbstractSelection

Supertype of the ways a set of nodes can be named without listing them.
"""
abstract type AbstractSelection end

"""
    AbstractPredicate

Supertype of the conditions a [`Selection`](@ref) can apply to a node it has matched by path.
"""
abstract type AbstractPredicate end

include("kinds.jl")
include("paths.jl")
include("selection.jl")
include("tree.jl")
include("domains.jl")

end # module Layout

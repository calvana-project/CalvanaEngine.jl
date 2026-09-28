# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Tree

The logical tree of a chip: how its parts are named, nested and grouped. It holds no geometry.

A [`ChipTree`](@ref) is made of [`Node`](@ref)s. Each node has a name, unique among its
siblings; a kind, which decides where it may nest; attributes, which its descendants inherit;
and children, kept in the order they were added. Around the tree this module provides:

- [`KindTable`](@ref), the kinds a description declares and which may nest inside which;
- [`resolve_node`](@ref), to follow a [`NodePath`](@ref) to the node it names;
- [`Selection`](@ref), a pattern that names many nodes at once;
- voltage and clock domains, whose members are named by selection.

A malformed tree is rejected while it is built: [`add_node!`](@ref) checks each node's kind,
name and attributes as it adds it. [`validate_tree`](@ref) runs the checks that need the whole
tree, such as a domain that selects no node.

Only [`ChipTree`](@ref) is exported from `CalvanaEngine`. Every other name here is public but
must be qualified, as in `CalvanaEngine.Tree.select(tree, "**")`, or imported by name, as in
`using CalvanaEngine.Tree: select`.
"""
module Tree

using ..Grammar
using ..Paths: Paths, NodePath
using ..Vocabulary
using ..Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    ClockDomain,
    VoltageDomain,
    attribute_type,
    resolve!,
    validate_attribute!

# --- the tree ---------------------------------------------------------------------------
public ChipTree, Node, add_node!, set_attribute!, validate_tree

# --- kinds ------------------------------------------------------------------------------
public NodeKind, KindTable, DEFAULT_KINDS, can_contain, haskind, kind_names, resolve_kind

# --- addressing -------------------------------------------------------------------------
public resolve_node, tryresolve_node

# --- attributes -------------------------------------------------------------------------
public resolved_attribute, own_attributes, hasattribute

# --- traversal and selection ------------------------------------------------------------
public Selection, parts, select, matches, descendants, isroot, isleaf

# --- domains ----------------------------------------------------------------------------
public DomainDefinition,
    define_domain!, domain_of, domain_members, voltage_domain, clock_domain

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
include("selection.jl")
include("chip_tree.jl")
include("domains.jl")

end # module Tree

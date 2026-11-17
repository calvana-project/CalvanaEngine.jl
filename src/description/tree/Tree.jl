# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Tree

The logical tree of a chip: how its parts are named, nested and grouped. It holds no
geometry.

A [`ChipTree`](@ref) is made of [`Node`](@ref)s. Each *Node* has a name, unique among its
siblings; a *Kind*, which decides where it may nest; *Attributes*, which its descendants
inherit; and children, kept in the order they were added. Around the tree this module
provides:

- [`KindTable`](@ref), the *Kinds* a description declares and which may nest inside which;
- [`resolve_node`](@ref), to follow a [`NodePath`](@ref) to the *Node* it names;
- [`Selection`](@ref), a pattern that names many *Nodes* at once;
- voltage and clock *Domains*, whose members are named by *Selection*.

| File | Holds |
|---|---|
| `kinds.jl` | [`KindTable`](@ref) and [`NodeKind`](@ref): the *Kinds*, and which may nest inside which |
| `chip_tree.jl` | [`ChipTree`](@ref) and [`Node`](@ref), building the tree ([`add_node!`](@ref), [`set_attribute!`](@ref)), and reading it ([`resolve_node`](@ref), [`resolved_attribute`](@ref), [`select`](@ref)) |
| `selection.jl` | [`Selection`](@ref), and the patterns and conditions it is made of |
| `domains.jl` | the voltage and clock *Domains*: [`define_domain!`](@ref), [`domain_of`](@ref), [`voltage_domain`](@ref), [`clock_domain`](@ref); and [`validate_tree`](@ref) |

A malformed tree is rejected while it is built: [`add_node!`](@ref) checks each *Node*'s
*Kind*, name and *Attributes* as it adds it. [`validate_tree`](@ref) runs the checks that
need the whole tree, such as a *Domain* that selects no *Node*.

Only [`ChipTree`](@ref) is exported from `CalvanaEngine`. Every other name here is public
but must be qualified, as in `CalvanaEngine.Tree.select(tree, "**")`, or imported by name,
as in `using CalvanaEngine.Tree: select`.
"""
module Tree

using ..Grammar
using ..Paths: Paths, NodePath
using ..Vocabulary
using ..Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    ActivityList,
    ActivityName,
    ClockDomain,
    PowerModelType,
    VoltageDomain,
    attribute_type,
    name_type,
    resolve!,
    validate_attribute!
using ...Utilities: _as_written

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
    DOMAIN_TYPES,
    DOMAIN_ATTRIBUTES,
    define_domain!,
    domain_of,
    domain_members,
    voltage_domain,
    clock_domain,
    power_model

# --- domain properties ------------------------------------------------------------------
public domain_properties, domain_property, set_domain_property!

# --- activities -------------------------------------------------------------------------
public define_activity!, activity_members, activities

"""
    AbstractSelection

Supertype of the ways a set of *Nodes* can be named without listing them.
"""
abstract type AbstractSelection end

"""
    AbstractPredicate

Supertype of the conditions a [`Selection`](@ref) can apply to a *Node* it has matched by
*Path*.
"""
abstract type AbstractPredicate end

include("kinds.jl")
include("selection.jl")
include("chip_tree.jl")
include("domains.jl")
include("activities.jl")

end # module Tree

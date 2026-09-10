# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Written by hand rather than through YAML.jl's writer, which gives none of the three things
# the round-trip rests on: sections in a fixed order, the block style `contains:` uses, and
# quoting by this format's rules rather than the library's — a domain named `NO` must not come
# back as `false`. Reading stays YAML.jl's job; nothing here reimplements it.

"""
    emit_config(tree::ChipTree) -> String

Render `tree` as a canonical YAML document.

The output is fully expanded: every section appears, in a fixed order, with defaults written
out.

- **Sections** are `vocabulary:`, `package:`, `tree:`, `voltage_domains:`, `clock_domains:`,
  always in that order. An empty one is written as `[]` or `{}`, never omitted.
- **Vocabulary** lists both flags and every declared symbol, whether or not the source set them.
- **Root children** are split by kind — package kinds into `package:`, the rest into `tree:`.
- **Attributes** appear only on the node where they were set, sorted by key, so an `overrides:`
  section comes back written onto the nodes it named.
- **Children** keep their authored order within a section; domains are sorted by name.

[`parse_config`](@ref) reads the result back to a tree equal to `tree`, unless the root's own
children interleave package kinds with tree kinds — those come back package-first.

!!! warning "Comments in the source document are not preserved"
    Write the result where losing them is intended, never over a hand-authored file.

# Examples
```jldoctest
julia> tree = parse_config(\"\"\"
       vocabulary:
         power_models: [cmos, sram]
       tree:
         - socket: S0
           power_model: cmos
           contains:
             - block: B0
       overrides:
         /S0/B0: {power_model: sram}
       \"\"\");

julia> print(emit_config(tree))
vocabulary:
  strict: true
  warn_conflicts: true
  tree_kinds: [socket, chiplet, cluster, component, block]
  package_kinds: [heatsink, tim, lid, substrate]
  voltage_domains: []
  clock_domains: []
  classes: []
  power_models: [cmos, sram]
  subdivisions: []
package:
  []
tree:
  - socket: S0
    power_model: cmos
    contains:
      - block: B0
        power_model: sram
voltage_domains:
  {}
clock_domains:
  {}
```
"""
function emit_config(tree::ChipTree)
    io = IOBuffer()
    _emit_vocabulary(io, tree)
    packages = [c for c in tree.root.children if haspackagekind(tree.kinds, c.kind.name)]
    logical = [c for c in tree.root.children if !haspackagekind(tree.kinds, c.kind.name)]
    _emit_section(io, PACKAGE_SECTION, packages)
    _emit_section(io, TREE_SECTION, logical)
    _emit_domains(io, tree, VoltageDomain)
    _emit_domains(io, tree, ClockDomain)
    return String(take!(io))
end

"""
    _emit_section(io::IO, name::AbstractString, children::Vector{Node})

Write section `name` and the subtree under each of `children`, or `[]` when there are none.
"""
function _emit_section(io::IO, name::AbstractString, children::Vector{Node})
    println(io, name, ":")
    if isempty(children)
        println(io, "  []")
    end
    for child in children
        _emit_node(io, child, 1)
    end
    return nothing
end

"""
    _emit_vocabulary(io::IO, tree::ChipTree)

Write `vocabulary:`, with both flags and every declared symbol list spelled out.
"""
function _emit_vocabulary(io::IO, tree::ChipTree)
    vocabulary = tree.vocabulary
    println(io, "vocabulary:")
    println(io, "  strict: ", vocabulary.strict)
    println(io, "  warn_conflicts: ", vocabulary.warn_conflicts)
    println(io, "  tree_kinds: ", _name_list(tree.kinds.tree_kinds))
    println(io, "  package_kinds: ", _name_list(tree.kinds.package_kinds))
    for (key, T) in (
        (_domain_section(VoltageDomain), VoltageDomain),
        (_domain_section(ClockDomain), ClockDomain),
        ("classes", Class),
        ("power_models", PowerModel),
        ("subdivisions", Subdivision),
    )
        println(io, "  ", key, ": ", _name_list(declared_symbols(vocabulary, T)))
    end
    return nothing
end

"""
    _name_list(names) -> String

Return `names` as a YAML flow list, quoting each only where required.
"""
_name_list(names) = "[" * join((_scalar(String(n)) for n in names), ", ") * "]"

"""
    _emit_node(io::IO, node::Node, depth::Int)

Write `node` and its subtree, with the attributes set on `node` itself sorted by key.

`depth` is the number of two-space indents before the `- `; children are written two deeper.
"""
function _emit_node(io::IO, node::Node, depth::Int)
    pad = "  "^depth
    println(
        io, pad, "- ", _scalar(String(node.kind.name)), ": ", _scalar(String(node.name))
    )
    # Own attributes only. Writing an inherited value here would come back in as a value set
    # directly on the child, turning inheritance into repetition on the next parse.
    for key in sort!(collect(keys(own_attributes(node))))
        println(io, pad, "  ", _scalar(String(key)), ": ", _value(node.attributes[key]))
    end
    if !isempty(node.children)
        println(io, pad, "  ", CONTAINS_KEY, ":")
        for child in node.children
            _emit_node(io, child, depth + 2)
        end
    end
    return nothing
end

"""
    _emit_domains(io::IO, tree::ChipTree, ::Type{T})

Write the section for domain type `T`, its names sorted, or `{}` when none are defined.
"""
function _emit_domains(io::IO, tree::ChipTree, ::Type{T}) where {T<:AbstractTypedSymbol}
    table = T === VoltageDomain ? tree.voltage_domains : tree.clock_domains
    println(io, _domain_section(T), ":")
    if isempty(table)
        println(io, "  {}")
    end
    for name in sort!(collect(keys(table)))
        definition = table[name]
        println(io, "  ", _scalar(String(name)), ":")
        println(io, "    allow_empty: ", definition.allow_empty)
        println(io, "    ", MATCHING_KEY, ":")
        for part in _selection_parts(definition.selection)
            _emit_selection(io, part)
        end
    end
    return nothing
end

"""
    _selection_parts(selection::AbstractSelection) -> Vector{AbstractSelection}

Return the parts of `selection` as a flat vector, whether or not it is a union.
"""
_selection_parts(selection::SelectionUnion) = selection.parts
_selection_parts(selection::AbstractSelection) = AbstractSelection[selection]

"""
    _emit_selection(io::IO, selection::Selection)

Write one `matching:` entry: the path, then the kind filter, then the attribute filters
sorted by key.
"""
function _emit_selection(io::IO, selection::Selection)
    println(io, "      - path: ", _scalar(string(selection.pattern)))
    for predicate in selection.predicates
        predicate isa HasKind || continue
        println(io, "        ", KIND_KEY, ": ", _scalar(String(predicate.kind.name)))
    end
    attributes = [p for p in selection.predicates if p isa HasAttribute]
    for predicate in sort(attributes; by=p -> p.key)
        println(
            io, "        ", _scalar(String(predicate.key)), ": ", _value(predicate.value)
        )
    end
    return nothing
end

# One method, because every attribute value is a typed symbol. A new shape of value arrives
# with the feature that introduces it.
"""
    _value(value::AbstractTypedSymbol) -> String

Render an attribute value as a YAML scalar.
"""
_value(value::AbstractTypedSymbol) = _scalar(String(value.name))

const _SAFE_SCALAR = r"^[A-Za-z_][A-Za-z0-9_./*-]*$"

"""
    _scalar(text::AbstractString) -> String

Render `text` as a YAML scalar, in double quotes unless it is unambiguously plain.

Anything YAML would read back as something other than a string is quoted, so `NO`, `true`,
`off` and `~` survive a round trip as names. Embedded `"` and `\\` are escaped.
"""
function _scalar(text::AbstractString)
    lowered = lowercase(text)
    safe =
        occursin(_SAFE_SCALAR, text) &&
        !(lowered in ("true", "false", "null", "yes", "no", "on", "off", "y", "n", "~"))
    safe && return String(text)
    escaped = replace(String(text), "\\" => "\\\\", "\"" => "\\\"")
    return string('"', escaped, '"')
end

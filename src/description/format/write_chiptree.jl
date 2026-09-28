# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The writer for the chip description: it turns a `ChipTree` back into the YAML document that
# `parse_config` reads.
#
# It prints the YAML itself rather than handing a dictionary to YAML.jl's writer. The round
# trip needs three things that writer does not give: sections in a fixed order, block style
# for `contains:`, and this format's quoting rules, under which a domain named `NO` must not
# come back as `false`. Reading stays YAML.jl's job.

"""
    emit_config(tree::ChipTree) -> String

Render `tree` as a canonical chip description.

The output is fully expanded: every section appears, in a fixed order, with defaults written
out.

- **Sections** are `vocabulary:`, `tree:`, `overrides:`, `voltage_domains:` and
  `clock_domains:`, always in that order. An empty one is written as `[]` or `{}`, never
  omitted.
- **Vocabulary** lists both flags, the kinds and every declared symbol, whether or not the
  source set them.
- **Attributes** appear only on the node where they were set, sorted by key, so an
  `overrides:` section comes back written onto the nodes it named, and `overrides:` itself
  is always empty.
- **Children** keep their authored order; domains are sorted by name.

[`parse_config`](@ref) reads the result back to a tree equal to `tree`.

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
  kinds: [socket, chiplet, cluster, component, block]
  voltage_domains: []
  clock_domains: []
  classes: []
  power_models: [cmos, sram]
  subdivisions: []
tree:
  - socket: S0
    power_model: cmos
    contains:
      - block: B0
        power_model: sram
overrides:
  {}
voltage_domains:
  {}
clock_domains:
  {}
```
"""
function emit_config(tree::ChipTree)
    io = IOBuffer()
    for (role, word) in pairs(Grammar.DOCUMENT)
        println(io, word, ":")
        _SECTION_WRITERS[role](io, tree)
    end
    return String(take!(io))
end

"""
    _emit_vocabulary(io::IO, tree::ChipTree)

Write the body of `vocabulary:`: both flags, the kinds and every declared name list, in the
grammar's order.
"""
function _emit_vocabulary(io::IO, tree::ChipTree)
    vocabulary = tree.vocabulary
    for (role, word) in pairs(Grammar.VOCABULARY)
        value = if role === :strict
            vocabulary.strict
        elseif role === :warn_conflicts
            vocabulary.warn_conflicts
        elseif role === :kinds
            kind_names(tree.kinds)
        else
            declared_symbols(vocabulary, _DECLARED[role])
        end
        println(io, "  ", word, ": ", _emit(value))
    end
    return nothing
end

"""
    _emit_tree(io::IO, tree::ChipTree)

Write the body of `tree:`: the root's children and everything below them, or `[]`.
"""
function _emit_tree(io::IO, tree::ChipTree)
    isempty(tree.root.children) && println(io, "  []")
    for child in tree.root.children
        _emit_node(io, child, 1)
    end
    return nothing
end

"""
    _emit_node(io::IO, node::Node, depth::Int)

Write `node` and its subtree, with the attributes set on `node` itself sorted by key.

`depth` is the number of two-space indents before the `- `; children are written two deeper.
"""
function _emit_node(io::IO, node::Node, depth::Int)
    pad = "  "^depth
    println(io, pad, "- ", _emit(node.kind.name), ": ", _emit(node.name))
    # Own attributes only. Writing an inherited value here would come back in as a value set
    # directly on the child, turning inheritance into repetition on the next read.
    own = own_attributes(node)
    for key in sort!(collect(keys(own)))
        println(io, pad, "  ", _emit(key), ": ", _emit(own[key]))
    end
    if !isempty(node.children)
        println(io, pad, "  ", Grammar.NODE.contains, ":")
        for child in node.children
            _emit_node(io, child, depth + 2)
        end
    end
    return nothing
end

"""
    _emit_overrides(io::IO, tree::ChipTree)

Write the body of `overrides:`, which is always empty: an override is written back as an
attribute of the node it named.
"""
_emit_overrides(io::IO, ::ChipTree) = (println(io, "  {}"); nothing)

"""
    _emit_domains(io::IO, definitions::AbstractDict)

Write the body of a domain section: each domain's rule, sorted by name, or `{}` when there
are none.

Each rule writes `allow_empty:` and then `matching:`, one entry per part of the selection:
its path, its kind if any, and its attribute conditions sorted by key.
"""
function _emit_domains(io::IO, definitions::AbstractDict)
    isempty(definitions) && println(io, "  {}")
    rule = Grammar.DOMAIN
    words = Grammar.SELECTION
    for name in sort!(collect(keys(definitions)))
        definition = definitions[name]
        println(io, "  ", _emit(name), ":")
        println(io, "    ", rule.allow_empty, ": ", _emit(definition.allow_empty))
        println(io, "    ", rule.matching, ":")
        for part in parts(definition.selection)
            println(io, "      - ", words.path, ": ", _emit(part.pattern))
            part.kind === nothing ||
                println(io, "        ", words.kind, ": ", _emit(part.kind))
            for key in sort!(collect(keys(part.attributes)))
                println(io, "        ", _emit(key), ": ", _emit(part.attributes[key]))
            end
        end
    end
    return nothing
end

"""
    _SECTION_WRITERS

The writer of each chip description section's body, by the role of the section in
`Grammar.DOCUMENT`.

[`emit_config`](@ref) walks `Grammar.DOCUMENT` and looks each section up here, so the
grammar's order is the order written, and a section with no writer fails every write.
"""
const _SECTION_WRITERS = (
    vocabulary=_emit_vocabulary,
    tree=_emit_tree,
    overrides=_emit_overrides,
    voltage_domains=(io, tree) -> _emit_domains(io, tree.voltage_domains),
    clock_domains=(io, tree) -> _emit_domains(io, tree.clock_domains),
)

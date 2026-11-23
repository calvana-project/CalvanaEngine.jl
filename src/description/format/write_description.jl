# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The writer for the chip description: it turns a `ChipDescription` back into the YAML
# document that `parse_config` reads.
#
# It prints the YAML itself rather than handing a dictionary to YAML.jl's writer. The round
# trip needs three things that writer does not give: sections in a fixed order, block style
# for `contains:`, and this format's quoting rules, under which a domain named `NO` must not
# come back as `false`. Reading stays YAML.jl's job.

"""
    emit_config(description::ChipDescription) -> String

Render `description` as a canonical *Chip document*.

The output is fully expanded: every section appears, in a fixed order, with defaults written
out.

- **Sections** are `vocabulary:`, `materials:`, `stack:`, `voltage_domains:`,
  `clock_domains:`, `power_models:`, `activities:`, `tree:` and `overrides:`, always in that
  order. An empty one is written as `[]` or `{}`, never omitted.
- **Vocabulary** lists both flags, the *Kinds* and every declared symbol, whether or not the
  source set them.
- **Materials** are sorted by name, one line each.
- **Stack entries** are written from the highest *Layer* down, by name where two are at one
  *Elevation*, each with `datum: true` or what it rests on, and its *Interfaces* one line
  each.
- **Attributes** appear only on the *Node* where they were set, sorted by key, so an
  `overrides:` section comes back written onto the *Nodes* it named, and `overrides:` itself
  is always empty.
- **Children** keep their authored order; *Domains* are sorted by name.

[`parse_config`](@ref) reads the result back to a description equal to `description`, and two
equal descriptions are written as the same text, however each was built.

Runs the checks [`parse_config`](@ref) runs, before writing anything:
[`validate_tree`](@ref CalvanaEngine.Description.Tree.validate_tree), which also warns about
a *Domain* conflict, then
[`validate_stack`](@ref CalvanaEngine.Description.Stack.validate_stack). Throws whatever
they throw.

!!! warning "Comments in the source document are not preserved"
    Write the result where losing them is intended, never over a hand-authored file.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         power_models: [cmos, sram]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
       stack:
         - layer: DIE
           material: silicon
           thickness: 0.7
           datum: true
       tree:
         - socket: S0
           power_model: cmos
           contains:
             - block: B0
       overrides:
         /S0/B0: {power_model: sram}
       \"\"\");

julia> print(emit_config(description))
vocabulary:
  strict: true
  warn_conflicts: true
  kinds: [socket, chiplet, cluster, component, block]
  voltage_domains: []
  clock_domains: []
  classes: []
  power_models: [cmos, sram]
  activities: []
materials:
  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
stack:
  - layer: DIE
    material: silicon
    thickness: 0.7
    datum: true
voltage_domains:
  {}
clock_domains:
  {}
power_models:
  {}
activities:
  {}
tree:
  - socket: S0
    power_model: cmos
    contains:
      - block: B0
        power_model: sram
overrides:
  {}
```
"""
function emit_config(description::ChipDescription)
    validate_tree(description.tree)
    validate_stack(description.stack)
    io = IOBuffer()
    for (role, word) in pairs(Grammar.DOCUMENT)
        println(io, word, ":")
        _SECTION_WRITERS[role](io, description)
    end
    return String(take!(io))
end

"""
    _emit_vocabulary(io::IO, description::ChipDescription)

Write the body of `vocabulary:`: both flags, the tree's *Kinds* and every declared name
list, in the grammar's order.
"""
function _emit_vocabulary(io::IO, description::ChipDescription)
    vocabulary = description.vocabulary
    tree = description.tree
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

Write the body of `tree:`: the *Root*'s children and everything below them, or `[]`.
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

Write `node` and its subtree, with the *Attributes* set on `node` itself sorted by key.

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
*Attribute* of the *Node* it named.
"""
_emit_overrides(io::IO, ::ChipTree) = (println(io, "  {}"); nothing)

"""
    _emit_memberships(io::IO, definitions::AbstractDict, properties::AbstractDict)

Write the body of a membership section: each *Domain* or *Activity* named by a membership
rule or given properties, sorted by name, or `{}` when there are none.

Each writes its properties in the order they are declared, then, where it has a rule,
`allow_empty:` and `matching:`, one entry per part of the *Selection*: its *Path*, its
*Kind* if any, and its *Attribute* conditions sorted by key.
"""
function _emit_memberships(io::IO, definitions::AbstractDict, properties::AbstractDict)
    names = sort!(collect(union(keys(definitions), keys(properties))))
    isempty(names) && println(io, "  {}")
    rule = Grammar.DOMAIN
    words = Grammar.SELECTION
    for name in names
        println(io, "  ", _emit(name), ":")
        for (key, value) in pairs(get(properties, name, (;)))
            println(io, "    ", key, ": ", _emit(value))
        end
        definition = get(definitions, name, nothing)
        definition === nothing && continue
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

# --- materials and the stack ------------------------------------------------------------

"""
    _emit_materials(io::IO, materials::AbstractDict{Symbol,Material})

Write the body of `materials:`: each *Material*'s properties on one line, sorted by name, or
`{}`.
"""
function _emit_materials(io::IO, materials::AbstractDict{Symbol,Material})
    isempty(materials) && println(io, "  {}")
    words = Grammar.MATERIAL
    for name in sort!(collect(keys(materials)))
        material = materials[name]
        properties = (
            conductivity=material.conductivity,
            density=material.density,
            specific_heat=material.specific_heat,
        )
        written = join(
            ("$(words[role]): $(_emit(properties[role]))" for role in keys(words)), ", "
        )
        println(io, "  ", _emit(name), ": {", written, "}")
    end
    return nothing
end

"""
    _emit_stack(io::IO, stack::ChipStack)

Write the body of `stack:`: one entry per *Layer*, from the highest down and by name where
two are at one *Elevation*, or `[]`.

Each entry writes the *Layer*'s name, *Material* and thickness, then `datum: true` or the
*Layer* it rests on, then its *Interfaces*, one flow mapping each.
"""
function _emit_stack(io::IO, stack::ChipStack)
    words = Grammar.STACK_LAYER
    isempty(stack.layers) && println(io, "  []")
    placed = [(elevation(stack, name), name) for name in keys(stack.layers)]
    sort!(placed; lt=(a, b) -> a[1] > b[1] || (a[1] == b[1] && a[2] < b[2]))
    for (_, name) in placed
        layer = stack.layers[name]
        println(io, "  - ", words.name, ": ", _emit(name))
        println(io, "    ", words.material, ": ", _emit(layer.material))
        println(io, "    ", words.thickness, ": ", _emit(layer.thickness))
        on = layer.on
        below = layer.below
        if on !== nothing
            println(io, "    ", words.on, ": ", _emit(on))
        elseif below !== nothing
            println(io, "    ", words.below, ": ", _emit(below))
        else
            println(io, "    ", words.datum, ": ", _emit(true))
        end
        isempty(layer.interfaces) && continue
        println(io, "    ", words.interface, ":")
        for interface in layer.interfaces
            println(io, "      - ", _emit_interface(interface))
        end
    end
    return nothing
end

"""
    _emit_interface(interface::Interface) -> String

Return `interface` as a flow mapping: its face, the *Layers* it is for where it names any,
and its *Material* and thickness.
"""
function _emit_interface(interface::Interface)
    words = Grammar.INTERFACE
    fields = ["$(words.face): $(_emit(interface.face))"]
    isempty(interface.with) || push!(fields, "$(words.with): $(_emit(interface.with))")
    push!(fields, "$(words.material): $(_emit(interface.material))")
    push!(fields, "$(words.thickness): $(_emit(interface.thickness))")
    return "{" * join(fields, ", ") * "}"
end

"""
    _SECTION_WRITERS

The writer of each *Chip document* section's body, by the role of the section in
`Grammar.DOCUMENT`.

[`emit_config`](@ref) walks `Grammar.DOCUMENT` and looks each section up here, so the
grammar's order is the order written, and a section with no writer fails every write.
"""
const _SECTION_WRITERS = (
    vocabulary=_emit_vocabulary,
    materials=(io, description) -> _emit_materials(io, description.stack.materials),
    stack=(io, description) -> _emit_stack(io, description.stack),
    voltage_domains=(io, description) -> _emit_memberships(
        io, description.tree.voltage_domains, description.tree.voltage_properties
    ),
    clock_domains=(io, description) -> _emit_memberships(
        io, description.tree.clock_domains, description.tree.clock_properties
    ),
    power_models=(io, description) -> _emit_memberships(
        io, description.tree.power_models, description.tree.power_model_properties
    ),
    activities=(io, description) ->
        _emit_memberships(io, description.tree.activities, Dict{Symbol,NamedTuple}()),
    tree=(io, description) -> _emit_tree(io, description.tree),
    overrides=(io, description) -> _emit_overrides(io, description.tree),
)

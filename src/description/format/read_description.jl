# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The reader builds through the public constructive API, `add_node!`, `set_attribute!`,
# `define_domain!`, `Selection`, `Material`, `Layer` and `push!`, so that a document can say
# nothing a script cannot.

"""
    parse_config(text::AbstractString; warn_conflicts=nothing) -> ChipDescription

Build and validate the *Chip document* in `text`: its *Vocabulary*, its tree and its
*Stack*.

`warn_conflicts`, unless left `nothing`, overrides the document's own
`vocabulary.warn_conflicts`, which decides whether a *Node* whose *Domain* membership
disagrees with its own *Domain* *Attribute* is warned about. Under a *Vocabulary* that is
not `strict`, an undeclared symbol is declared as it is met and warned about instead of
rejected.

*Stack* entries may be written in any order, whatever they rest on.

An empty document is read as a description with no *Nodes*, the default *Kinds*, nothing
declared and an empty *Stack*.

# Errors

Throws `ArgumentError` for:

- a document that is not a mapping of sections;
- an unknown section or key, or a key written twice in one mapping;
- an entry that is not `<kind>: <name>`;
- an override naming no *Node*;
- a symbol undeclared under a strict *Vocabulary*;
- a *Domain* whose *Selection* matches nothing without `allow_empty`;
- a *Material* missing one of its properties, or with one that is not positive;
- a *Stack* entry naming a *Layer* twice, resting on a *Layer* no entry writes, resting on
  others in a cycle, or naming a *Material* `materials:` does not define;
- anything `Layer`, `Interface` or
  [`validate_stack`](@ref CalvanaEngine.Description.Stack.validate_stack) refuses, such as
  an *Interface* on a face that meets no *Layer*.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         classes: [core]
       tree:
         - socket: S0
           contains:
             - block: B0
               class: core
       \"\"\");

julia> resolved_attribute(resolve_node(description.tree, "/S0/B0"), :class)
Class(:core)
```
"""
function parse_config(text::AbstractString; warn_conflicts::Union{Nothing,Bool}=nothing)
    document = _as_document(_parse_yaml(text), "a chip description")
    return _read_description(document, warn_conflicts)
end

"""
    load_config(path::AbstractString; warn_conflicts=nothing) -> ChipDescription

Build and validate the *Chip document* in the file at `path`.

Reads the file and then behaves as [`parse_config`](@ref), `warn_conflicts` included.
Throws `SystemError` if `path` cannot be opened.
"""
function load_config(path::AbstractString; warn_conflicts::Union{Nothing,Bool}=nothing)
    document = _as_document(_load_yaml(path), "a chip description")
    return _read_description(document, warn_conflicts)
end

# The section order is a dependency order, each section referring only back along it: nodes
# need the kinds, overrides need the nodes, domains need both, and layers need the materials.
# It is not the order the writer uses, which follows the document's reading.
"""
    _read_description(document::AbstractDict, warn_conflicts) -> ChipDescription

Build a validated description from a *Chip document* that YAML has already read into a
dictionary.

The sections are read in dependency order: *Vocabulary*, tree, overrides, voltage *Domains*,
clock *Domains*, *Materials*, *Stack*. When a document holds several errors, the one
reported is the first in that order, which need not be the first in the file.

A missing section counts as empty. `warn_conflicts` replaces the document's own
`vocabulary.warn_conflicts` unless it is `nothing`.

Throws `ArgumentError` for an unknown top-level section, and passes on whatever the section
readers, `validate_tree` and `validate_stack` throw.
"""
function _read_description(document::AbstractDict, warn_conflicts::Union{Nothing,Bool})
    sections = Grammar.DOCUMENT
    _check_keys(document, sections, "the document", "section")
    vocabulary, kinds = _read_vocabulary(
        get(document, String(sections.vocabulary), Dict{String,Any}()), warn_conflicts
    )
    tree = ChipTree(vocabulary; kinds=kinds)
    top = "`$(sections.tree)`"
    for entry in _as_list(get(document, String(sections.tree), []), top)
        _read_node!(tree, tree.root, entry)
    end
    _read_overrides!(tree, get(document, String(sections.overrides), nothing))
    for (role, T) in pairs(_MEMBERSHIP_TYPES)
        word = sections[role]
        _read_memberships!(tree, T, get(document, String(word), nothing), word)
    end
    validate_tree(tree)
    stack = ChipStack()
    merge!(
        stack.materials, _read_materials(get(document, String(sections.materials), nothing))
    )
    _read_stack!(stack, get(document, String(sections.stack), nothing))
    return ChipDescription(vocabulary, tree, validate_stack(stack))
end

"""
    _read_vocabulary(section, warn_conflicts) -> (ChipVocabulary, KindTable)

Read a `vocabulary:` section into the *Vocabulary* and *Kind* table the rest of the document
is read against.

Every name listed under a name list is declared, so a strict *Vocabulary* accepts exactly
these later. `strict` and the document's own `warn_conflicts` default to `true`, and `kinds`
to the engine's default *Kinds*; a `warn_conflicts` other than `nothing` wins over the
document's.

Throws `ArgumentError` for a section that is not a mapping, an unknown key, a flag that is
not a boolean, a name that is not a plain scalar, and a *Kind* list `KindTable` refuses.
"""
function _read_vocabulary(section, warn_conflicts::Union{Nothing,Bool})
    keys_ = Grammar.VOCABULARY
    here = "`$(Grammar.DOCUMENT.vocabulary)`"
    entries = _as_mapping(section, here)
    _check_keys(entries, keys_, here, "key")
    context(role) = "`$(Grammar.DOCUMENT.vocabulary).$(keys_[role])`"
    strict = _read(Bool, get(entries, String(keys_.strict), true), context(:strict))
    warn = something(
        warn_conflicts,
        _read(
            Bool, get(entries, String(keys_.warn_conflicts), true), context(:warn_conflicts)
        ),
    )
    vocabulary = ChipVocabulary(; strict=strict, warn_conflicts=warn)
    for (role, T) in pairs(_DECLARED)
        for name in _as_list(get(entries, String(keys_[role]), []), context(role))
            declare!(vocabulary, T, _read(Symbol, name, context(role)))
        end
    end
    haskey(entries, String(keys_.kinds)) || return vocabulary, KindTable()
    kinds = Symbol[
        _read(Symbol, kind, context(:kinds)) for
        kind in _as_list(entries[String(keys_.kinds)], context(:kinds))
    ]
    return vocabulary, _within(() -> KindTable(kinds), context(:kinds))
end

"""
    _read_node!(tree::ChipTree, parent::Node, entry) -> Node

Add the *Node* `entry` describes under `parent`, with everything below it, and return it.

- **Kind and name** come from the one key of `entry` that names a *Kind* `tree` declares.
- **Attributes** are every other key but `contains:`, set in sorted key order.
- **Children** are read from `contains:` in the order written, each depth first.

# Errors

Throws `ArgumentError` if:

- `entry` is not a mapping, or has no *Kind* key or more than one;
- a name is not a plain scalar;
- the *Kind* may not nest under `parent`, or `parent` already has a child of that name;
- an *Attribute* key or value is rejected by the *Vocabulary*.
"""
function _read_node!(tree::ChipTree, parent::Node, entry)
    entry isa AbstractDict || throw(
        ArgumentError(
            "each tree entry must be a mapping of `<kind>: <name>`, got a $(typeof(entry))",
        ),
    )
    kind_keys = [key for key in keys(entry) if Symbol(key) in kind_names(tree.kinds)]
    # With no kind found, the likeliest cause is a class written where a kind goes, so the
    # message gives the hint `add_node!` gives for an unknown kind.
    length(kind_keys) == 1 || throw(
        ArgumentError(
            "each tree entry needs exactly one `<kind>: <name>` key, found " *
            "$(length(kind_keys)) in $(repr(sort!([String(k) for k in keys(entry)]))); " *
            "the declared kinds are " *
            join(("`$(k)`" for k in kind_names(tree.kinds)), ", ") *
            (
                if isempty(kind_keys)
                    ". A class such as `core` is not a kind: write it as the `class` " *
                    "attribute, or add the kind to " *
                    "`$(Grammar.DOCUMENT.vocabulary): $(Grammar.VOCABULARY.kinds):`"
                else
                    ""
                end
            ),
        ),
    )
    kind_key = only(kind_keys)
    name = _read(Symbol, entry[kind_key], "the name of a `$(kind_key)`")
    node = add_node!(tree, parent, name, resolve_kind(tree.kinds, Symbol(kind_key)))
    contains = String(Grammar.NODE.contains)
    for key in sort!([String(k) for k in keys(entry)])
        (key == kind_key || key == contains) && continue
        _read_attribute!(tree, node, key, entry[key], "at `$(string(NodePath(node)))`")
    end
    for child in _as_list(get(entry, contains, []), "the `$(contains):` of `$(name)`")
        _read_node!(tree, node, child)
    end
    return node
end

"""
    _read_attribute!(tree::ChipTree, node::Node, key::AbstractString, value, context)

Set the *Attribute* `key` on `node` to the name `value` holds, read as the type `key` takes.

`context` says where it was written and opens every error. Throws `ArgumentError` for a key
that is not an *Attribute*, a value that is not a plain name, and a name the *Vocabulary*
refuses.
"""
function _read_attribute!(
    tree::ChipTree, node::Node, key::AbstractString, value, context::AbstractString
)
    T = attribute_type(Symbol(key); context=context)
    typed = _read(T, value, "$(context): attribute `$(key)`")
    set_attribute!(tree, node, Symbol(key), typed)
    return nothing
end

# --- overrides --------------------------------------------------------------------------

"""
    _read_overrides!(tree::ChipTree, section) -> Nothing

Apply an `overrides:` section, setting *Attributes* on the *Nodes* its *Paths* name.

*Paths* are applied in sorted order, and the keys under each *Path* likewise, so one
document always fails on the same entry. A `section` of `nothing` applies nothing. Each
value is set on the named *Node* itself, overriding what that *Node* and everything below it
would inherit.

Throws `ArgumentError` for a section or a body that is not a mapping, a *Path* that is
malformed or names no *Node*, and an *Attribute* key or value the *Vocabulary* refuses.
"""
function _read_overrides!(tree::ChipTree, section)
    section === nothing && return nothing
    word = Grammar.DOCUMENT.overrides
    entries = _as_mapping(section, "`$(word)`")
    for path in sort!([String(k) for k in keys(entries)])
        context = "`$(word).$(path)`"
        body = _as_mapping(entries[path], context)
        node = _within(() -> resolve_node(tree, path), context)
        for key in sort!([String(k) for k in keys(body)])
            _read_attribute!(tree, node, key, body[key], "at $(context)")
        end
    end
    return nothing
end

# --- domains ----------------------------------------------------------------------------

"""
    _read_property(::Val{key}, value, context::AbstractString)

Return `value` read as the *Domain* property `key`: `nominal` a number, as `Float64`, and
`file` a plain string.
"""
_read_property(::Val{:nominal}, value, context) = Float64(_read(Real, value, context))
_read_property(::Val{:file}, value, context) = _read(String, value, context)

"""
    _rule_properties(T) -> Tuple{Vararg{Symbol}}

Return the properties a membership section's body may write for a name of type `T`: a
*Domain*'s, and none for an *Activity*.
"""
_rule_properties(::Type{T}) where {T<:AbstractTypedSymbol} = domain_properties(T)
_rule_properties(::Type{ActivityName}) = ()

"""
    _define_rule!(tree::ChipTree, T, name::Symbol, selection, allow_empty::Bool)

Store the membership rule `name` of type `T`: a *Domain*'s through `define_domain!`, an
*Activity*'s through `define_activity!`.
"""
function _define_rule!(
    tree::ChipTree, ::Type{T}, name::Symbol, selection, allow_empty::Bool
) where {T}
    define_domain!(tree, T, name, selection; allow_empty)
    return nothing
end
function _define_rule!(
    tree::ChipTree, ::Type{ActivityName}, name::Symbol, selection, allow_empty::Bool
)
    define_activity!(tree, name, selection; allow_empty)
    return nothing
end

"""
    _read_memberships!(tree::ChipTree, ::Type{T}, section, word::Symbol) -> Nothing

Define every *Domain* of type `T`, or every *Activity* where `T` is `ActivityName`, that
`section`, the section called `word`, names, in sorted name order, and give each the
properties its body writes.

A body is the whole rule, `matching:`, an `allow_empty:` defaulting to `false` and the
properties [`_rule_properties`](@ref)`(T)` names, such as `nominal:`; or one
*Selection* entry alone: a *Path* string, or a mapping carrying `path:`. A rule that writes
properties and no `matching:` defines no membership: the *Domain* reaches its *Nodes* by
*Attribute*. A `section` of `nothing` defines nothing. The *Domain*'s name is resolved as it
is defined: undeclared, it is refused under a strict *Vocabulary* and declared with a
warning otherwise.

# Errors

Throws `ArgumentError` if:

- `section` is not a mapping;
- a rule carries a key that is neither a rule key nor a property of `T`, writes a rule key
  beside `path:`, or writes `allow_empty:` with no `matching:`;
- `allow_empty` is not a boolean, a `nominal` not a number, a `file` not a plain string;
- a body yields no *Selection*.
"""
function _read_memberships!(
    tree::ChipTree, ::Type{T}, section, word::Symbol
) where {T<:AbstractTypedSymbol}
    section === nothing && return nothing
    entries = _as_mapping(section, "`$(word)`")
    rule = Grammar.DOMAIN
    path = String(Grammar.SELECTION.path)
    for name in sort!([String(k) for k in keys(entries)])
        body = entries[name]
        context = "$(word).$(name)"
        allow_empty = false
        selection_entries = body
        if body isa AbstractDict && haskey(body, path)
            # The rule and its one selection written as one mapping. Naming that is the whole
            # fix: otherwise a rule key reaches the attribute filters as an unknown attribute.
            for rule_key in (rule.allow_empty, rule.matching)
                haskey(body, String(rule_key)) && throw(
                    ArgumentError(
                        "`$(context)` writes `$(rule_key)` beside `$(path)`; " *
                        "`$(rule_key)` belongs to the domain rule, so move the selection " *
                        "under `$(rule.matching)`",
                    ),
                )
            end
        elseif body isa AbstractDict
            # A mapping with no `path:` is the rule; checking it against the rule keys is what
            # names a misspelled one, rather than reporting a missing `path`.
            properties = _rule_properties(T)
            _check_keys(body, (rule..., properties...), "`$(context)`", "key")
            haskey(body, String(rule.allow_empty)) &&
                !haskey(body, String(rule.matching)) &&
                throw(
                    ArgumentError(
                        "`$(context)` writes `$(rule.allow_empty)` and no " *
                        "`$(rule.matching)`; `$(rule.allow_empty)` belongs to a " *
                        "`$(rule.matching)` rule, and `$(name)` has none",
                    ),
                )
            given = [key for key in properties if haskey(body, String(key))]
            if !isempty(given)
                values = NamedTuple(
                    key =>
                        _read_property(Val(key), body[String(key)], "`$(context).$(key)`")
                    for key in given
                )
                set_domain_property!(tree, T, Symbol(name); values...)
                # Properties alone define no membership: the Domain reaches its Nodes by
                # attribute.
                haskey(body, String(rule.matching)) || continue
            end
            allow_empty = _read(
                Bool,
                get(body, String(rule.allow_empty), false),
                "`$(context).$(rule.allow_empty)`",
            )
            selection_entries = get(body, String(rule.matching), [])
        end
        selection = _read_selection(tree, selection_entries, context)
        _define_rule!(tree, T, Symbol(name), selection, allow_empty)
    end
    return nothing
end

"""
    _read_selection(tree::ChipTree, entries, context::AbstractString) -> AbstractSelection

Return the *Selection* `entries` describe: the one entry, or the entries joined with `|` in
the order written.

`entries` may be one entry rather than a list. Throws `ArgumentError` naming `context` if it
yields no entry at all.
"""
function _read_selection(tree::ChipTree, entries, context::AbstractString)
    selections = [
        _read_selection_entry(tree, entry, context) for
        entry in _as_list(entries, "`$(context)`")
    ]
    isempty(selections) && throw(
        ArgumentError(
            "`$(context)` defines no selection; give at least one entry with a " *
            "`$(Grammar.SELECTION.path)`",
        ),
    )
    return reduce(|, selections)
end

"""
    _read_selection_entry(tree::ChipTree, entry, context::AbstractString) -> Selection

Return the *Selection* for one `matching:` entry: a bare *Path* string, or a mapping whose
`path:` is the pattern and whose other keys are conditions.

A `kind:` is checked against the tree's *Kinds*, and every other key filters on an
*Attribute*, its value checked against the *Vocabulary* here rather than at first use:
undeclared, it is refused under a strict *Vocabulary* and declared with a warning otherwise.

# Errors

Throws `ArgumentError` if:

- `entry` is neither a string nor a mapping, or a mapping has no `path:`;
- a *Kind* or a name is undeclared;
- an *Attribute* key or value is rejected by the *Vocabulary*.
"""
function _read_selection_entry(::ChipTree, entry::AbstractString, context::AbstractString)
    return _within(() -> Selection(entry), "`$(context)`")
end

function _read_selection_entry(tree::ChipTree, entry, context::AbstractString)
    words = Grammar.SELECTION
    body = _as_mapping(entry, "an entry of `$(context)`")
    haskey(body, String(words.path)) ||
        throw(ArgumentError("`$(context)` entry is missing its `$(words.path)` key"))
    pattern = _read(String, body[String(words.path)], "`$(context).$(words.path)`")
    kind = _field(Symbol, body, words.kind, "`$(context)`")
    kind === nothing || resolve_kind(tree.kinds, kind)
    attributes = Dict{Symbol,Any}()
    for key in sort!([String(k) for k in keys(body)])
        Symbol(key) in words && continue
        T = attribute_type(Symbol(key); context="at `$(context)`")
        value = _read(T, body[key], "at `$(context)`: attribute `$(key)`")
        resolve!(tree.vocabulary, T, value.name; context="at `$(context)`")
        attributes[Symbol(key)] = value
    end
    return _within(
        () -> Selection(pattern; kind=kind, attributes=attributes), "`$(context)`"
    )
end

# --- materials and the stack ------------------------------------------------------------

"""
    _read_materials(section) -> Dict{Symbol,Material}

Return the *Materials* a `materials:` section defines, by name.

A `section` of `nothing` defines none. Throws `ArgumentError` for a section or a definition
that is not a mapping, an unknown key, a property left out or not a number, and whatever
`Material` refuses.
"""
function _read_materials(section)
    materials = Dict{Symbol,Material}()
    section === nothing && return materials
    words = Grammar.MATERIAL
    entries = _as_mapping(section, "`$(Grammar.DOCUMENT.materials)`")
    for name in sort!([String(k) for k in keys(entries)])
        context = "material `$(name)`"
        body = _as_mapping(entries[name], context)
        _check_keys(body, words, context, "key")
        conductivity = _required(Real, body, words.conductivity, context)
        density = _required(Real, body, words.density, context)
        specific_heat = _required(Real, body, words.specific_heat, context)
        materials[Symbol(name)] = _within(
            () -> Material(conductivity, density, specific_heat), context
        )
    end
    return materials
end

"""
    _read_stack!(stack::ChipStack, section)

Add the *Layers* a `stack:` section writes to `stack`, in the order written.

A `section` of `nothing` adds none. Throws `ArgumentError` for a *Layer* written twice, and
whatever reading an entry or `push!` throws. What each *Layer* rests on is checked
afterwards, by `validate_stack`.
"""
function _read_stack!(stack::ChipStack, section)
    section === nothing && return nothing
    top = "`$(Grammar.DOCUMENT.stack)`"
    for entry in _as_list(section, top)
        layer = _read_stack_layer(entry)
        haskey(stack.layers, layer.name) && throw(
            ArgumentError(
                "$(top) writes the layer `$(layer.name)` twice; a layer is written once"
            ),
        )
        push!(stack, layer)
    end
    return nothing
end

"""
    _read_stack_layer(entry) -> Layer

Return the *Layer* one entry of `stack:` writes, with its *Interfaces*.

# Errors

Throws `ArgumentError` for:

- an entry that is not a mapping, an unknown key, or no `layer:`;
- a *Material* or a thickness left out, or a value that does not read as what its key holds;
- `datum: false`, since a *Layer* that is not a *Datum* says what it rests on;
- whatever `Layer` and `Interface` refuse.
"""
function _read_stack_layer(entry)
    words = Grammar.STACK_LAYER
    body = _as_mapping(entry, "an entry of `$(Grammar.DOCUMENT.stack)`")
    _check_keys(body, words, "a stack entry", "key")
    haskey(body, String(words.name)) || throw(
        ArgumentError(
            "an entry of `$(Grammar.DOCUMENT.stack)` has no `$(words.name):`, so it names " *
            "no layer",
        ),
    )
    name = _read(Symbol, body[String(words.name)], "the `$(words.name):` of a stack entry")
    context = "layer `$(name)`"
    material = _required(Symbol, body, words.material, context)
    thickness = _required(Real, body, words.thickness, context)
    datum = _field(Bool, body, words.datum, context, false)
    (datum || !haskey(body, String(words.datum))) || throw(
        ArgumentError(
            "$(context) writes `$(words.datum): false`; leave `$(words.datum):` out, and " *
            "say what the layer rests on with `$(words.on):` or `$(words.below):`",
        ),
    )
    on = _field(Symbol, body, words.on, context)
    below = _field(Symbol, body, words.below, context)
    here = "the `$(words.interface):` of $(context)"
    interfaces = Interface[
        _read_interface(item, here) for
        item in _as_list(get(body, String(words.interface), []), here)
    ]
    return Layer(name; material, thickness, datum, on, below, interfaces)
end

"""
    _read_interface(entry, context::AbstractString) -> Interface

Return the *Interface* one entry of a *Layer*'s `interface:` writes.

Throws `ArgumentError` for an entry that is not a mapping, an unknown key, a face,
*Material* or thickness left out, a value that does not read as what its key holds, and
whatever `Interface` refuses.
"""
function _read_interface(entry, context::AbstractString)
    words = Grammar.INTERFACE
    here = "an entry of $(context)"
    body = _as_mapping(entry, here)
    _check_keys(body, words, here, "key")
    face = _required(Symbol, body, words.face, context)
    material = _required(Symbol, body, words.material, context)
    thickness = _required(Real, body, words.thickness, context)
    with = Symbol[
        _read(Symbol, layer, "the `$(words.with):` of $(context)") for
        layer in _as_list(get(body, String(words.with), []), context)
    ]
    return _within(() -> Interface(face; material, thickness, with), context)
end

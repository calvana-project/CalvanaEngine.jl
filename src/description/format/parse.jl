# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    parse_config(text::AbstractString; warn_conflicts=nothing) -> ChipTree

Build and validate a tree from the YAML document in `text`.

`warn_conflicts`, unless left `nothing`, overrides the document's own
`vocabulary.warn_conflicts`, which decides whether a node whose domain membership disagrees
with its own domain attribute is warned about. Under a vocabulary that is not `strict`, an
undeclared symbol is declared as it is met and warned about instead of rejected.

An empty document is read as a tree with no nodes, the default kinds and nothing declared.

# Errors

Throws `ArgumentError` for:

- a document that is not a mapping of sections;
- an unknown section or key;
- an entry that is not `<kind>: <name>`;
- an override naming no node;
- a symbol undeclared under a strict vocabulary;
- a domain whose selection matches nothing without `allow_empty`.

# Examples
```jldoctest
julia> tree = parse_config(\"\"\"
       vocabulary:
         classes: [core]
       tree:
         - socket: S0
           contains:
             - block: B0
               class: core
       \"\"\");

julia> resolved_attribute(resolve_node(tree, "/S0/B0"), :class)
Class(:core)
```
"""
function parse_config(text::AbstractString; warn_conflicts::Union{Nothing,Bool}=nothing)
    document = YAML.load(text; dicttype=Dict{String,Any})
    return _build(_as_document(document), warn_conflicts)
end

"""
    load_config(path::AbstractString; warn_conflicts=nothing) -> ChipTree

Build and validate a tree from the YAML file at `path`.

Reads the file and then behaves as [`parse_config`](@ref), `warn_conflicts` included.
Throws `SystemError` if `path` cannot be opened.
"""
function load_config(path::AbstractString; warn_conflicts::Union{Nothing,Bool}=nothing)
    document = YAML.load_file(path; dicttype=Dict{String,Any})
    return _build(_as_document(document), warn_conflicts)
end

# Without this, a document that is a scalar or a list is a user error that reaches `_build`
# as a `MethodError` about an internal signature.
"""
    _as_document(document, what::AbstractString="a description") -> AbstractDict

Return `document` as a mapping of sections, an empty one for the empty document `nothing`.

`what` names the kind of document in the error, so a floorplan is not reported as a
description. Throws `ArgumentError` naming the type for anything that is neither.
"""
function _as_document(document, what::AbstractString="a description")
    document === nothing && return Dict{String,Any}()
    document isa AbstractDict && return document
    return throw(
        ArgumentError("$(what) must be a mapping of sections, got a $(typeof(document))")
    )
end

# The section order is a dependency order — each may only refer back along it — so it is not
# free to reorder: nodes need the kinds, overrides need the nodes, domains need both.
"""
    _build(document::AbstractDict, warn_conflicts) -> ChipTree

Build a tree from an already-parsed `document` and return it validated.

Sections are read in a fixed order — `vocabulary`, `package`, `tree`, `overrides`, then the
voltage and clock domain sections — and a document reports the first error along that order,
not the first error in file order. A missing section is read as an empty one, and
`warn_conflicts` overrides `vocabulary.warn_conflicts` unless it is `nothing`.

Throws `ArgumentError` for an unknown top-level section, and whatever the section readers
and [`validate_tree`](@ref) throw.
"""
function _build(document::AbstractDict, warn_conflicts::Union{Nothing,Bool})
    _check_keys(document, DOCUMENT_SECTIONS, "the document", "section")
    vocabulary, kind_table = _build_vocabulary(
        get(document, VOCABULARY_SECTION, Dict{String,Any}()), warn_conflicts
    )
    tree = ChipTree(vocabulary; kinds=kind_table)
    for entry in _as_list(get(document, PACKAGE_SECTION, []), PACKAGE_SECTION)
        _build_node!(tree, tree.root, entry; packages=true)
    end
    for entry in _as_list(get(document, TREE_SECTION, []), TREE_SECTION)
        _build_node!(tree, tree.root, entry; packages=false)
    end
    _apply_overrides!(tree, get(document, OVERRIDES_SECTION, nothing))
    _build_domains!(
        tree, VoltageDomain, get(document, _domain_section(VoltageDomain), nothing)
    )
    _build_domains!(tree, ClockDomain, get(document, _domain_section(ClockDomain), nothing))
    return validate_tree(tree)
end

"""
    _check_keys(mapping, allowed, what, noun) -> Nothing

Validate that every key of `mapping` is one of `allowed`.

Throws `ArgumentError` naming the keys that are not, and returns `nothing` otherwise. The
message lists the offending keys in sorted order and then `allowed` in its own order;
`what` and `noun` word it, as `"<what> has 1 unknown <noun>: ..."`.
"""
function _check_keys(
    mapping::AbstractDict, allowed, what::AbstractString, noun::AbstractString
)
    unknown = sort!([String(k) for k in keys(mapping) if !(String(k) in allowed)])
    isempty(unknown) && return nothing
    return throw(
        ArgumentError(
            "$(what) has $(length(unknown)) unknown $(noun)$(length(unknown) == 1 ? "" : "s"): " *
            join(("`$(k)`" for k in unknown), ", ") *
            "; the $(noun)s are " *
            join(("`$(k)`" for k in allowed), ", "),
        ),
    )
end

"""
    _build_vocabulary(section, warn_conflicts) -> (ChipVocabulary, KindTable)

Read a `vocabulary:` section into the vocabulary and kind table the rest of the document is
read against.

Every name listed under a symbol key is declared, so a strict vocabulary accepts exactly
these later. `strict` and the document's own `warn_conflicts` default to `true`, the kind
lists to the engine's defaults, and a `warn_conflicts` other than `nothing` wins over the
document's.

# Errors

Throws `ArgumentError` if:

- `section` is not a mapping;
- it carries a key that is not a vocabulary key;
- a flag is not a boolean;
- a declared name is not a plain scalar.
"""
function _build_vocabulary(section, warn_conflicts::Union{Nothing,Bool})
    section isa AbstractDict ||
        throw(ArgumentError("`vocabulary` must be a mapping, got $(typeof(section))"))
    _check_keys(section, VOCABULARY_KEYS, "`vocabulary`", "key")
    strict = _as_flag(get(section, STRICT_KEY, true), "$(VOCABULARY_SECTION).$(STRICT_KEY)")
    warn = if warn_conflicts === nothing
        _as_flag(
            get(section, WARN_CONFLICTS_KEY, true),
            "$(VOCABULARY_SECTION).$(WARN_CONFLICTS_KEY)",
        )
    else
        warn_conflicts
    end
    vocabulary = ChipVocabulary(; strict=strict, warn_conflicts=warn)
    for (key, T) in (
        (_domain_section(VoltageDomain), VoltageDomain),
        (_domain_section(ClockDomain), ClockDomain),
        (CLASSES_KEY, Class),
        (POWER_MODELS_KEY, PowerModel),
        (SUBDIVISIONS_KEY, Subdivision),
    )
        for name in _as_list(get(section, key, []), "$(VOCABULARY_SECTION).$(key)")
            declare!(
                vocabulary,
                T,
                Symbol(_as_scalar_string(name, "$(VOCABULARY_SECTION).$(key)")),
            )
        end
    end
    tree_kinds = _names_or_default(section, TREE_KINDS_KEY, DEFAULT_TREE_KINDS)
    package_kinds = _names_or_default(section, PACKAGE_KINDS_KEY, DEFAULT_PACKAGE_KINDS)
    return vocabulary, KindTable(tree_kinds, package_kinds)
end

"""
    _names_or_default(section, key, default::Vector{Symbol}) -> Vector{Symbol}

Return the names listed under `key` in `section` as symbols, or `default` when `key` is
absent.

Note that `default` is returned as it was passed, not copied, so mutating the result
mutates it. Throws `ArgumentError` if the value under `key` is not a list, or holds anything
but plain names.
"""
function _names_or_default(
    section::AbstractDict, key::AbstractString, default::Vector{Symbol}
)
    haskey(section, key) || return default
    context = "$(VOCABULARY_SECTION).$(key)"
    return Symbol[
        Symbol(_as_scalar_string(name, context)) for name in _as_list(section[key], context)
    ]
end

"""
    _build_node!(tree::ChipTree, parent::Node, entry; packages::Bool) -> Node

Add the node `entry` describes under `parent`, with everything below it, and return it.

- **Kind and name** come from the single key of `entry` that names a kind `tree` declares.
- **Attributes** are every other key except `contains:`, applied in sorted key order.
- **Children** are read from `contains:` in the order written, each added depth first.
- **`packages`** says which top-level section the entry was written in, and is only checked
  when `parent` is the root.

# Errors

Throws `ArgumentError` if:

- `entry` is not a mapping;
- it has no kind key, or more than one;
- a name is not a plain scalar;
- the kind belongs in the other section;
- the kind may not nest under `parent`;
- `parent` already has a child of that name;
- an attribute key or value is rejected by the vocabulary.
"""
function _build_node!(tree::ChipTree, parent::Node, entry; packages::Bool)
    entry isa AbstractDict || throw(
        ArgumentError(
            "each tree entry must be a mapping of `<kind>: <name>`, got a $(typeof(entry))",
        ),
    )
    kind_keys = filter(key -> haskind(tree.kinds, Symbol(key)), collect(keys(entry)))
    if length(kind_keys) != 1
        throw(
            ArgumentError(
                "each tree entry needs exactly one `<kind>: <name>` key, found $(length(kind_keys)) " *
                "in $(repr(sort!([String(k) for k in keys(entry)]))); the declared kinds are " *
                join(("`$(k)`" for k in kind_names(tree.kinds)), ", "),
            ),
        )
    end
    kind_key = Symbol(only(kind_keys))
    name = Symbol(_as_scalar_string(entry[only(kind_keys)], String(kind_key)))
    _check_section_placement(tree, kind_key, name, parent, packages)
    node = add_node!(tree, parent, name, resolve_kind(tree.kinds, kind_key))
    for key in sort!([String(k) for k in keys(entry)])
        (Symbol(key) === kind_key || key == CONTAINS_KEY) && continue
        value = _coerce_attribute(Symbol(key), entry[key], "`$(_node_context(node))`")
        Layout.set_attribute!(tree, node, Symbol(key), value)
    end
    for child in _as_list(get(entry, CONTAINS_KEY, []), "`$(CONTAINS_KEY)` of `$(name)`")
        _build_node!(tree, node, child; packages=packages)
    end
    return node
end

"""
    _check_section_placement(tree, kind, name, parent, packages) -> Nothing

Validate that `kind` is written in the top-level section it belongs to.

Throws `ArgumentError` for a package kind outside `package:`, or a tree kind outside
`tree:`. Only children of the root are placed by section; for any other `parent` this
returns `nothing` and what may nest where is the kind table's rule alone. `packages` is
whether the entry came from `package:`, and `name` only words the message.
"""
function _check_section_placement(
    tree::ChipTree, kind::Symbol, name::Symbol, parent::Node, packages::Bool
)
    Layout.isroot(parent) || return nothing
    ispackage = haspackagekind(tree.kinds, kind)
    if packages && !ispackage
        throw(
            ArgumentError(
                "`package` holds package kinds only, but `$(kind): $(name)` is a tree kind; " *
                "move it to `tree`. The package kinds are " *
                join(("`$(k)`" for k in tree.kinds.package_kinds), ", "),
            ),
        )
    elseif !packages && ispackage
        throw(
            ArgumentError(
                "`$(kind): $(name)` is a package kind and belongs in the `package` section, not `tree`",
            ),
        )
    end
    return nothing
end

"""
    _node_context(node::Node) -> String

Return `node`'s path, for the "at `/S0/CORE_0`" part of a parse error message.
"""
_node_context(node::Node) = string(Layout.path(node))

"""
    _coerce_attribute(key::Symbol, raw, context::AbstractString) -> AbstractTypedSymbol

Wrap the raw YAML value `raw` in the typed symbol that attribute `key` takes.

The name is not checked against the vocabulary here — that happens when the value is set on
a node or resolved. `context` names the node or override the value came from and is prefixed
to both error messages, so they point at the line that carries the value.

Throws `ArgumentError` if `key` is not an attribute key, or if `raw` is not a plain name.
"""
function _coerce_attribute(key::Symbol, raw, context::AbstractString)
    T = try
        Vocabulary.attribute_type(key)
    catch exception
        exception isa ArgumentError || rethrow()
        throw(ArgumentError("at $(context): " * exception.msg))
    end
    # Wrapping only: a bare `VC2` becomes `VoltageDomain(:VC2)` here, and whether the name is
    # declared is checked by the `set_attribute!` or `resolve` call that follows.
    name = try
        _as_scalar_string(raw, String(key))
    catch exception
        exception isa ArgumentError || rethrow()
        throw(
            ArgumentError(
                "at $(context): attribute `$(key)` expects a declared name, but the file gives a `$(typeof(raw))`",
            ),
        )
    end
    return T(Symbol(name))
end

# --- overrides ------------------------------------------------------------------------

"""
    _apply_overrides!(tree::ChipTree, section) -> Nothing

Apply an `overrides:` section, setting attributes on the nodes its paths name.

Paths are applied in sorted order, and the keys under each path likewise, so one document
always fails on the same entry. A `section` of `nothing` applies nothing. Each value is set
on the named node itself, overriding what that node and everything below it would inherit.

# Errors

Throws `ArgumentError` if:

- `section`, or the body under one of its paths, is not a mapping;
- a path names no node;
- an attribute key or value is rejected by the vocabulary.
"""
function _apply_overrides!(tree::ChipTree, section)
    section === nothing && return nothing
    section isa AbstractDict || throw(
        ArgumentError(
            "`overrides` must be a mapping of node path to attributes, got a $(typeof(section))",
        ),
    )
    for path in sort!([String(k) for k in keys(section)])
        body = section[path]
        body isa AbstractDict || throw(
            ArgumentError(
                "`overrides.$(path)` must be a mapping of attribute to value, got a $(typeof(body))",
            ),
        )
        node = try
            Layout.resolve_node(tree, path)
        catch exception
            exception isa ArgumentError || rethrow()
            throw(ArgumentError("`$(OVERRIDES_SECTION).$(path)`: " * exception.msg))
        end
        for key in sort!([String(k) for k in keys(body)])
            value = _coerce_attribute(
                Symbol(key), body[key], "`$(OVERRIDES_SECTION).$(path)`"
            )
            Layout.set_attribute!(tree, node, Symbol(key), value)
        end
    end
    return nothing
end

# --- domains --------------------------------------------------------------------------

"""
    _build_domains!(tree::ChipTree, ::Type{T}, section) -> Nothing

Define every domain of type `T` that `section` names, in sorted name order.

A domain's body is either the whole rule — `matching:` and an `allow_empty:` that defaults
to `false` — or a single selection entry, which is the mapping carrying a `path:` key. A
`section` of `nothing` defines nothing.

The domain name is resolved as it is defined: undeclared throws under a strict vocabulary,
and is declared with a warning under one that is not.

# Errors

Throws `ArgumentError` if:

- `section` is not a mapping;
- a rule carries a key that is not a domain key;
- `allow_empty` is not a boolean;
- a body yields no selection.
"""
function _build_domains!(tree::ChipTree, ::Type{T}, section) where {T<:AbstractTypedSymbol}
    section === nothing && return nothing
    section isa AbstractDict || throw(
        ArgumentError("`$(_domain_section(T))` must be a mapping of domain name to rule"),
    )
    for name in sort!([String(k) for k in keys(section)])
        body = section[name]
        context = "$(_domain_section(T)).$(name)"
        allow_empty = false
        entries = body
        # A mapping here is either the domain rule (`matching:`/`allow_empty:`) or a single
        # selection entry, which is recognised by its `path:`. One with neither is a
        # misspelled rule key, and checking it against the rule keys is what names it --
        # otherwise it reaches the selection reader and is reported as a missing `path`.
        if body isa AbstractDict && haskey(body, PATH_KEY)
            # A rule key here means the author wrote the rule and the single selection as
            # one mapping. Naming that is the whole fix: it otherwise falls through to the
            # attribute filter and is reported as an unknown attribute.
            for rule_key in (ALLOW_EMPTY_KEY, MATCHING_KEY)
                haskey(body, rule_key) && throw(
                    ArgumentError(
                        "`$(context)` writes `$(rule_key)` beside `$(PATH_KEY)`;" *
                        " `$(rule_key)` belongs to the domain rule, so move the selection" *
                        " under `$(MATCHING_KEY)`",
                    ),
                )
            end
        elseif body isa AbstractDict
            _check_keys(body, DOMAIN_KEYS, "`$(context)`", "key")
            allow_empty = _as_flag(
                get(body, ALLOW_EMPTY_KEY, false), "$(context).$(ALLOW_EMPTY_KEY)"
            )
            entries = get(body, MATCHING_KEY, [])
        end
        selection = _build_selection(tree, entries, context)
        define_domain!(tree, T, Symbol(name), selection; allow_empty=allow_empty)
    end
    return nothing
end

"""
    _build_selection(tree::ChipTree, entries, context::AbstractString) -> AbstractSelection

Return the selection `entries` describe: the single entry, or a `SelectionUnion` of them in
the order written.

`entries` may be one entry rather than a list. Throws `ArgumentError` naming `context` if it
yields no entry at all.
"""
function _build_selection(tree::ChipTree, entries, context::AbstractString)
    parts = AbstractSelection[]
    for entry in _as_list(entries, context)
        push!(parts, _build_one_selection(tree, entry, context))
    end
    isempty(parts) && throw(
        ArgumentError(
            "`$(context)` defines no selection; give at least one entry with a `path`"
        ),
    )
    return length(parts) == 1 ? only(parts) : SelectionUnion(parts)
end

"""
    _build_one_selection(tree::ChipTree, entry, context::AbstractString) -> Selection

Return the selection for one `matching:` entry: a bare path string, or a mapping whose
`path:` is the pattern and whose other keys are filters.

A `kind:` key filters on node kind and is resolved against the tree's kinds. Every remaining
key filters on an attribute, in sorted key order after the kind, and its value is resolved
against the vocabulary here rather than at first use: an undeclared name throws under a
strict vocabulary, and is declared with a warning under one that is not.

# Errors

Throws `ArgumentError` if:

- `entry` is neither a string nor a mapping;
- a mapping has no `path:` key;
- a kind or a name is undeclared;
- an attribute key or value is rejected by the vocabulary.
"""
function _build_one_selection(::ChipTree, entry::AbstractString, ::AbstractString)
    return Selection(PathPattern(entry), Layout.AbstractPredicate[])
end

function _build_one_selection(tree::ChipTree, entry, context::AbstractString)
    entry isa AbstractDict || throw(
        ArgumentError(
            "`$(context)` entries must be a path string or a mapping, got a $(typeof(entry))",
        ),
    )
    haskey(entry, PATH_KEY) ||
        throw(ArgumentError("`$(context)` entry is missing its `path` key"))
    predicates = Layout.AbstractPredicate[]
    if haskey(entry, KIND_KEY)
        kind = Symbol(_as_scalar_string(entry[KIND_KEY], "$(context).kind"))
        push!(predicates, HasKind(resolve_kind(tree.kinds, kind)))
    end
    # Any key that is not `path` or `kind` filters on an attribute.
    for key in sort!([String(k) for k in keys(entry)])
        key in SELECTION_KEYS && continue
        value = _coerce_attribute(Symbol(key), entry[key], "`$(context)`")
        Vocabulary.resolve(tree.vocabulary, typeof(value), value.name)
        push!(predicates, HasAttribute(Symbol(key), value))
    end
    return Selection(PathPattern(_as_scalar_string(entry[PATH_KEY], "path")), predicates)
end

# --- scalar helpers ---------------------------------------------------------------------

"""
    _as_list(value, context::AbstractString) -> AbstractVector

Return `value` as a list, wrapping a lone string or mapping as the one-element shorthand.

Note that a vector is returned as it was passed, not copied. Throws `ArgumentError` naming
`context` for any other value.
"""
_as_list(value::AbstractVector, ::AbstractString) = value
_as_list(value::AbstractString, ::AbstractString) = [value]
_as_list(value::AbstractDict, ::AbstractString) = [value]
function _as_list(value, context::AbstractString)
    return throw(ArgumentError("`$(context)` must be a list, got a $(typeof(value))"))
end

"""
    _as_scalar_string(value, context::AbstractString) -> AbstractString

Return `value` as a plain name.

A string is returned as it was passed, and a `Symbol` or an `Integer` is converted.

Throws `ArgumentError` naming `context` for anything else, and for a `Bool` in particular:
YAML reads `true` and `false` in any capitalisation as booleans, so `True` and `"true"`
would otherwise reach the tree as one name. The remedy is to quote the name.
"""
function _as_scalar_string(value, context::AbstractString)
    value isa AbstractString && return value
    value isa Symbol && return String(value)
    # Before the `Integer` test, which `Bool` would otherwise satisfy: YAML resolves
    # `true`/`false` in any capitalisation to one value, so `True` and `"true"` would reach
    # the tree as the same name and collide as siblings.
    value isa Bool && throw(
        ArgumentError(
            "`$(context)` is the boolean `$(value)`, not a name; YAML reads `true` and" *
            " `false` in any capitalisation as booleans, so quote it to use it as a name",
        ),
    )
    value isa Integer && return string(value)
    return throw(ArgumentError("`$(context)` must be a plain name, got a $(typeof(value))"))
end

"""
    _as_flag(value, context::AbstractString) -> Bool

Return `value` as a flag — a YAML boolean and nothing else.

Nothing is coerced: a quoted `"true"` and a `1` are both errors. Throws `ArgumentError`
naming `context` for anything that is not a `Bool`.
"""
function _as_flag(value, context::AbstractString)
    value isa Bool && return value
    return throw(
        ArgumentError("`$(context)` must be true or false, got a $(typeof(value))")
    )
end

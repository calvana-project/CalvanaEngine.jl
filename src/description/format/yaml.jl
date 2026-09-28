# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# What both documents share about YAML itself: loading text, the shapes a value can arrive
# in, and how a scalar is quoted on the way out. What a value means is in `values.jl`.

# YAML.jl keeps the last of two equal keys in a mapping and only logs it, and its own strict
# check is not reachable through `load`. So each mapping is built as one of these, which
# records a repeated key instead of losing it, and `_plain` turns the whole document back
# into ordinary dictionaries, refusing any mapping that recorded one.
"""
    _Mapping()

A YAML mapping as it is being loaded: its entries, and every key that was stored a second
time.
"""
struct _Mapping <: AbstractDict{String,Any}
    "The mapping's entries, the last value kept for a repeated key."
    entries::Dict{String,Any}
    "Each key stored when it was already present, in the order it happened."
    repeated::Vector{String}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    _Mapping(entries::Dict{String,Any}, repeated::Vector{String}) = new(entries, repeated)
end

_Mapping() = _Mapping(Dict{String,Any}(), String[])

Base.length(mapping::_Mapping) = length(mapping.entries)
Base.iterate(mapping::_Mapping, state...) = iterate(mapping.entries, state...)
Base.get(mapping::_Mapping, key, default) = get(mapping.entries, key, default)
function Base.setindex!(mapping::_Mapping, value, key)
    haskey(mapping.entries, key) && push!(mapping.repeated, key)
    mapping.entries[key] = value
    return mapping
end

"""
    _parse_yaml(text::AbstractString) -> Any

Return the YAML document in `text` as dictionaries, lists and scalars, `nothing` for an
empty one.

Throws `ArgumentError` for a key written twice in one mapping, naming the key and where the
mapping is.
"""
_parse_yaml(text::AbstractString) = _loaded(YAML.load, text)

"""
    _load_yaml(path::AbstractString) -> Any

Return the YAML document in the file at `path`, as [`_parse_yaml`](@ref) does for a string.

Throws `SystemError` if `path` cannot be opened.
"""
_load_yaml(path::AbstractString) = _loaded(YAML.load_file, path)

"""
    _loaded(load, source::AbstractString) -> Any

Return what `load`, YAML.jl's `load` or `load_file`, reads from `source`, with every mapping
a plain `Dict{String,Any}` and a repeated key refused.
"""
function _loaded(load, source::AbstractString)
    # YAML.jl logs each repeated key as an error, with a dump of its parser's nodes. The key
    # is reported below instead, in the document's own terms, so the log is only noise.
    document = Logging.with_logger(Logging.NullLogger()) do
        return load(source; dicttype=_Mapping)
    end
    return _plain(document, "")
end

"""
    _plain(value, place::AbstractString)

Return `value` with every `_Mapping` in it replaced by a `Dict{String,Any}`, `place` being
where `value` sits in the document, as `tree[1].contains`, or empty for the whole document.

Throws `ArgumentError` for a mapping that stored a key twice. A key that overrides one
merged in with `<<:` is stored twice too, so the message names that cause as well.
"""
function _plain(mapping::_Mapping, place::AbstractString)
    isempty(mapping.repeated) || throw(
        ArgumentError(
            "$(isempty(place) ? "the document" : "`$(place)`") writes the key " *
            "`$(first(mapping.repeated))` twice, or overrides a key merged in with `<<:`, " *
            "which these documents do not support",
        ),
    )
    return Dict{String,Any}(
        key => _plain(value, isempty(place) ? key : "$(place).$(key)") for
        (key, value) in mapping.entries
    )
end
function _plain(list::AbstractVector, place::AbstractString)
    return Any[_plain(value, "$(place)[$(index)]") for (index, value) in enumerate(list)]
end
_plain(value, ::AbstractString) = value

"""
    _as_document(document, what::AbstractString) -> AbstractDict

Return `document` as a mapping of sections, an empty one for the empty document `nothing`.

`what` names the kind of document, as `"a chip description"`. Throws `ArgumentError` naming
the type for anything that is neither.
"""
function _as_document(document, what::AbstractString)
    document === nothing && return Dict{String,Any}()
    document isa AbstractDict && return document
    return throw(
        ArgumentError("$(what) must be a mapping of sections, got a $(typeof(document))")
    )
end

"""
    _as_mapping(value, context::AbstractString) -> AbstractDict

Return `value` as a mapping, `context` naming it in the error.

Throws `ArgumentError` for anything else, naming what `context` should hold.
"""
function _as_mapping(value, context::AbstractString)
    value isa AbstractDict && return value
    return throw(ArgumentError("$(context) must be a mapping, got a $(typeof(value))"))
end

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
    return throw(ArgumentError("$(context) must be a list, got a $(typeof(value))"))
end

"""
    _check_keys(mapping, allowed, what, noun) -> Nothing

Validate that every key of `mapping` is one of `allowed`.

`allowed` is a collection of spellings, `Symbol`s or strings. The message lists the
offending keys sorted and then `allowed` in its own order, worded by `what` and `noun` as
`"<what> has 1 unknown <noun>: ..."`.
"""
function _check_keys(
    mapping::AbstractDict, allowed, what::AbstractString, noun::AbstractString
)
    words = String[String(word) for word in allowed]
    unknown = sort!([String(k) for k in keys(mapping) if !(String(k) in words)])
    isempty(unknown) && return nothing
    plural = length(unknown) == 1 ? "" : "s"
    return throw(
        ArgumentError(
            "$(what) has $(length(unknown)) unknown $(noun)$(plural): " *
            join(("`$(k)`" for k in unknown), ", ") *
            "; the $(noun)s are " *
            join(("`$(k)`" for k in words), ", "),
        ),
    )
end

"""
    _within(build, context::AbstractString)

Return `build()`, prefixing `context` to the message of an `ArgumentError` it throws.

For a call into another module that validates what a document wrote but cannot know where in
the document it was written. Wrap one call only, so that nothing else is relabelled.
"""
function _within(build, context::AbstractString)
    try
        return build()
    catch exception
        exception isa ArgumentError || rethrow()
        throw(ArgumentError("$(context): $(exception.msg)"))
    end
end

"""
    _SAFE_SCALAR

The scalars [`_scalar`](@ref) may write unquoted: a letter, `_` or `/` first, then letters,
digits and `_./*-`. A word YAML reads as a boolean or null is quoted even so.
"""
const _SAFE_SCALAR = r"^[A-Za-z_/][A-Za-z0-9_./*-]*$"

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

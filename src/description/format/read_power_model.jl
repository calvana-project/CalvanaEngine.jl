# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The document is read into a plain value, not into a power model: the power models' types
# live in `Power`, which is built after this module, and turn the value into a model there.

"""
    parse_power_model_document(text::AbstractString) -> NamedTuple

Read the *Power model document* in `text` into its plain form, a `NamedTuple` holding, under
`dynamic` and `static`, each model's `type`, its key as written, and its `parameters`:

    (dynamic = (type = :cmos_dynamic, parameters = NamedTuple()),
     static = (type = :exponential_static, parameters = (icc = 10000.0, …)))

A key is read as written and not looked up: which keys name a model is for `Power`, which
builds the model from this value. Every parameter is a number, held as a `Float64`; the
parameters are sorted by name. The type of the result follows the parameters the document
writes, so it is not known from the argument's.

# Errors

Throws `ArgumentError`, naming the document:

- for a document that is not a mapping, or that writes a key twice;
- for a section other than `dynamic:` and `static:`, or one of the two left out;
- for a section that is not a mapping, or that has no `type:`;
- for a parameter that is not a number.

# Examples
```jldoctest
julia> using CalvanaEngine.Format: parse_power_model_document

julia> parse_power_model_document(\"\"\"
       dynamic: {type: cmos_dynamic}
       static: {type: exponential_static, vexp: 1, icc: 1.0e4}
       \"\"\")
(dynamic = (type = :cmos_dynamic, parameters = NamedTuple()), static = (type = :exponential_static, parameters = (icc = 10000.0, vexp = 1.0)))

julia> parse_power_model_document("dynamic: {type: cmos_dynamic}")
ERROR: ArgumentError: the power model document has no `static:`; a power model has a dynamic and a static model, each named by its `type:`
[...]
```

See also [`emit_power_model_document`](@ref) and [`load_power_model_document`](@ref).
"""
function parse_power_model_document(text::AbstractString)
    document = _as_document(_parse_yaml(text), "a power model document")
    return _read_power_model_document(document, "the power model document")
end

"""
    load_power_model_document(path::AbstractString) -> NamedTuple

Read the *Power model document* in the file at `path` into its plain form.

Reads the file and then behaves as [`parse_power_model_document`](@ref), its errors naming
`path`. Throws `SystemError` if `path` cannot be opened.
"""
function load_power_model_document(path::AbstractString)
    document = _as_document(_load_yaml(path), "a power model document")
    return _read_power_model_document(document, "the power model document `$(path)`")
end

"""
    _read_power_model_document(document::AbstractDict, what::AbstractString) -> NamedTuple

Return the plain form of a *Power model document* that YAML has already read into
`document`, `what` naming the document in every error.
"""
function _read_power_model_document(document::AbstractDict, what::AbstractString)
    sections = Grammar.POWER_MODEL_DOCUMENT
    _check_keys(document, sections, what, "section")
    return map(sections) do word
        entry = get(document, String(word), nothing)
        entry === nothing && throw(
            ArgumentError(
                "$(what) has no `$(word):`; a power model has a dynamic and a static " *
                "model, each named by its `$(Grammar.MODEL.type):`",
            ),
        )
        context = "the `$(word):` of $(what)"
        return _read_model(_as_mapping(entry, context), context)
    end
end

"""
    _read_model(entry::AbstractDict, context::AbstractString)
        -> @NamedTuple{type::Symbol, parameters::NamedTuple}

Return a model's entry as its key and its parameters, every key but `type:` read as a number
and the parameters sorted by name. `context` names the entry in every error.
"""
function _read_model(entry::AbstractDict, context::AbstractString)
    word = String(Grammar.MODEL.type)
    type = _required(Symbol, entry, word, context)
    names = sort!([key for key in keys(entry) if key != word])
    return (type=type, parameters=_numbers(entry, names, context))
end

"""
    _numbers(entry::AbstractDict, names, context::AbstractString) -> NamedTuple

Return the values `entry` writes under `names`, in that order, each read as a number and held
as a `Float64`; `context` names `entry` in every error.
"""
function _numbers(entry::AbstractDict, names, context::AbstractString)
    numbers = map(names) do name
        return Float64(_read(Real, entry[name], "the `$(name):` of $(context)"))
    end
    return NamedTuple{Tuple(Symbol.(names))}(Tuple(numbers))
end

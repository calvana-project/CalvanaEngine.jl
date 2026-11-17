# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Every value either document spells, read and written side by side: each `_read` method has
# its `_emit` beneath it, so a spelling is changed in one place and the round trip is visible
# in one screen.

"""
    _read(T::Type, value, context::AbstractString) -> T

Return `value`, as YAML handed it over, as a `T`.

`context` says where the value was written, as ``"the `origin:` of `/S0/A`"``, and every
error names it. Throws `ArgumentError` for a value that is not a `T` as written.
"""
function _read end

"""
    _emit(value) -> String

Return `value` as the YAML text [`_read`](@ref) reads back to it: a flow scalar or a flow
list.
"""
function _emit end

"""
    _field(T::Type, entry::AbstractDict, key, context::AbstractString, default=nothing)

Return `entry[key]` read as a `T`, or `default` where the key is left out or null.

`key` is a spelling, a `Symbol` or a string, and the error names it: ``"the `key:` of
<context>"``.
"""
function _field(
    ::Type{T}, entry::AbstractDict, key, context::AbstractString, default=nothing
) where {T}
    value = get(entry, String(key), nothing)
    value === nothing && return default
    return _read(T, value, "the `$(key):` of $(context)")
end

"""
    _required(T::Type, entry::AbstractDict, key, context::AbstractString)

Return `entry[key]` read as a `T`, as [`_field`](@ref) does, where the key must be written.

Throws `ArgumentError` naming `key` and `context` where it is left out or null.
"""
function _required(::Type{T}, entry::AbstractDict, key, context::AbstractString) where {T}
    value = _field(T, entry, key, context)
    value === nothing && throw(ArgumentError("$(context) has no `$(key):`"))
    return value
end

# --- names ------------------------------------------------------------------------------

# A bare boolean or number is refused rather than turned back into text: YAML has already
# changed it, so the text is no longer what was written, and two names would collide. `True`
# and `"true"` both read as `true`; `010`, `0x8` and `8` all read as `8`. `Bool` is refused
# first, being a `Real` too, so its message can say which words YAML takes for one.
function _read(::Type{String}, value, context::AbstractString)
    value isa AbstractString && return String(value)
    value isa Bool && throw(
        ArgumentError(
            "$(context) is the boolean `$(value)`, not a name; YAML reads `true` and " *
            "`false` in any capitalisation as booleans, so quote it to use it as a name",
        ),
    )
    value isa Real && throw(
        ArgumentError(
            "$(context) is the number `$(value)`, not a name; YAML reads an unquoted " *
            "number as a number, so quote it to use it as a name",
        ),
    )
    return throw(ArgumentError("$(context) must be a plain name, got a $(typeof(value))"))
end
_emit(text::AbstractString) = _scalar(text)

function _read(::Type{Symbol}, value, context::AbstractString)
    return Symbol(_read(String, value, context))
end
_emit(name::Symbol) = _scalar(String(name))

function _read(::Type{T}, value, context::AbstractString) where {T<:AbstractTypedSymbol}
    return T(_read(Symbol, value, context))
end
_emit(name::AbstractTypedSymbol) = _emit(name.name)

# A list of Activities is written bare where it replaces what a Node inherits, and as
# `{add: [...]}` where it adds to it; a single name stands for a list of one.
function _read(::Type{ActivityList}, value, context::AbstractString)
    add = Grammar.LIST.add
    if value isa AbstractDict
        _check_keys(value, Grammar.LIST, context, "key")
        haskey(value, String(add)) ||
            throw(ArgumentError("$(context) is a mapping with no `$(add)`; write a list"))
        names = _read_names(value[String(add)], "$(context).$(add)")
        return ActivityList(names; add=true, context)
    end
    return ActivityList(_read_names(value, context); context)
end
function _emit(list::ActivityList)
    return list.add ? "{$(Grammar.LIST.add): $(_emit(list.names))}" : _emit(list.names)
end

"""
    _read_names(value, context::AbstractString) -> Vector{Symbol}

Return the names `value` holds: a list of names, or one name standing for a list of one.
"""
function _read_names(value, context::AbstractString)
    value isa AbstractVector || return [_read(Symbol, value, context)]
    return Symbol[_read(Symbol, name, "$(context)[$(i)]") for (i, name) in enumerate(value)]
end

# A subdivision is not a declared name: the engine defines them, and building one checks it.
function _read(::Type{Subdivision}, value, context::AbstractString)
    name = _read(Symbol, value, context)
    return _within(() -> Subdivision(name), context)
end
_emit(subdivision::Subdivision) = _emit(subdivision.name)

# From a string only: `NodePath(Symbol("/A/B"))` would be one relative segment holding
# slashes, not the absolute path written.
function _read(::Type{NodePath}, value, context::AbstractString)
    text = _read(String, value, context)
    return _within(() -> NodePath(text), context)
end
_emit(path::NodePath) = _scalar(string(path))

function _read(
    ::Type{T}, value, context::AbstractString
) where {T<:Union{Orientation,Handle}}
    text = _read(String, value, context)
    return _within(() -> T(text), context)
end
_emit(orientation::Orientation) = _emit(Symbol(orientation))

_emit(names::AbstractVector) = "[" * join((_emit(name) for name in names), ", ") * "]"

# --- flags and numbers ------------------------------------------------------------------

function _read(::Type{Bool}, value, context::AbstractString)
    value isa Bool && return value
    return throw(ArgumentError("$(context) must be true or false, got a $(typeof(value))"))
end
_emit(flag::Bool) = string(flag)

# `Bool` is refused before `Real`, which it would otherwise pass: `true` reaching a
# coordinate as a 1 is a number the document never wrote.
# YAML.jl reads a whole number too large for an `Int64`, such as `100000000000000000000`,
# as an overflow error before it reaches here, where `1e20` reads as a `Float64`. The writer
# never writes one: it writes a whole number as an integer only up to `maxintfloat()`.
function _read(::Type{Real}, value, context::AbstractString)
    value isa Bool &&
        throw(ArgumentError("$(context) is the boolean `$(value)`, not a number"))
    value isa Real && return value
    return throw(ArgumentError("$(context) must be a number, got a $(typeof(value))"))
end

# `[6, 1.5]` reads as it was written; `[6.0, 1.5]` is the same value spelled as the storage
# happens to hold it.
# YAML spells an infinity `.inf` and `-.inf`; Julia's `Inf` would read back as a string. A
# whole number is written as an integer only while one holds it exactly.
function _emit(number::Real)
    isinf(number) && return number > 0 ? ".inf" : "-.inf"
    isnan(number) && return ".nan"
    isinteger(number) && abs(number) <= maxintfloat() && return string(Int(number))
    return string(number)
end

# --- geometry ---------------------------------------------------------------------------

function _read(::Type{Point}, value, context::AbstractString)
    (value isa AbstractVector && length(value) == 2) || throw(
        ArgumentError(
            "$(context) is written as the two numbers `[x, y]`, got " *
            _describe_value(value),
        ),
    )
    return Point(_read(Real, value[1], context), _read(Real, value[2], context))
end
_emit(point::Point) = _emit([point.x, point.y])

function _read(::Type{AARect}, value, context::AbstractString)
    (value isa AbstractVector && length(value) == 4) || throw(
        ArgumentError(
            "a rectangle of $(context) is written as the four numbers " *
            "`[west, south, east, north]`, got " *
            _describe_value(value),
        ),
    )
    edges = [_read(Real, edge, context) for edge in value]
    return _within(() -> AARect(edges...), context)
end
_emit(rect::AARect) = _emit([rect.west, rect.south, rect.east, rect.north])

# One rectangle and several are told apart by the first element: a number begins the four
# edges of one, and a list begins the first of several.
function _read(::Type{AARegion}, value, context::AbstractString)
    value isa AbstractVector || throw(
        ArgumentError(
            "$(context) is written as four numbers, or as a list of them, got " *
            _describe_value(value),
        ),
    )
    isempty(value) && return AARegion()
    first(value) isa AbstractVector || return AARegion(_read(AARect, value, context))
    return AARegion(AARect[_read(AARect, part, context) for part in value])
end
function _emit(region::AARegion)
    rects = shapes(region)
    length(rects) == 1 && return _emit(only(rects))
    return "[" * join((_emit(rect) for rect in rects), ", ") * "]"
end

"""
    _read_extent(value, context::AbstractString) -> Union{AARegion,Symbol}

Return a declared `extent:`: a *Region*, or the word written in its place as a `Symbol`,
which [`Site`](@ref) then checks.
"""
function _read_extent(value, context::AbstractString)
    value isa AbstractString && return Symbol(value)
    return _read(AARegion, value, context)
end

"""
    _read_offset(value, context::AbstractString) -> Union{Point,Real}

Return a *Handle* placement's `offset:`: a pair, as a displacement, or a number, as a
clearance.
"""
function _read_offset(value, context::AbstractString)
    value isa AbstractVector && return _read(Point, value, context)
    return _read(Real, value, context)
end

"""
    _describe_value(value) -> String

Return a short phrase naming what was written where something else was expected.

A list is described by its length, because its type says nothing a reader of the document
would recognise.
"""
function _describe_value(value)
    value isa AbstractVector && return "a list of $(length(value))"
    return "a $(typeof(value))"
end

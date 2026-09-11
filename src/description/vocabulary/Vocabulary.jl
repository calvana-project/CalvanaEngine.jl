# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Vocabulary

Typed names for the things a description refers to, and the table that declares them.

Attribute keys are fixed ([`ATTRIBUTE_TYPES`](@ref)). A description declares the values those
attributes may take, not new keys.

Nothing here is exported: qualify a name as `CalvanaEngine.Vocabulary.declare!`, or import
it by name.
"""
module Vocabulary

# `public` here covers two audiences: names a user calls, and names sibling modules call
# across the boundary. `resolve`, `validate_attribute` and `attribute_type` are the second
# kind — do not treat them as part of the user surface when changing them.
public ATTRIBUTE_TYPES,
    AbstractTypedSymbol,
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModel,
    Subdivision,
    VoltageDomain,
    attribute_keys,
    attribute_type,
    declare!,
    declared_symbols,
    isattribute,
    isdeclared,
    resolve,
    validate_attribute

"""
    AbstractTypedSymbol

Supertype of the typed symbols. Each subtype wraps one `Symbol` in its `name` field.

Names are scoped per subtype: `:VC2` can be declared as both a `VoltageDomain` and a
`ClockDomain`, and the two are unrelated.

Build them with [`declare!`](@ref) or [`resolve`](@ref); calling a constructor directly skips
the check against a vocabulary.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, VoltageDomain, :VC2)
VoltageDomain(:VC2)

julia> declare!(vocabulary, ClockDomain, :VC2)
ClockDomain(:VC2)
```
"""
abstract type AbstractTypedSymbol end

# Not `isbits` — `Symbol` is not. Anything assuming these can live in an isbits container is
# wrong.

"""
    VoltageDomain(name::Symbol)

A power rail. The type of `voltage_domain` attribute values.
"""
struct VoltageDomain <: AbstractTypedSymbol
    name::Symbol

    VoltageDomain(name::Symbol) = new(name)
end

"""
    ClockDomain(name::Symbol)

A clock. The type of `clock_domain` attribute values.
"""
struct ClockDomain <: AbstractTypedSymbol
    name::Symbol

    ClockDomain(name::Symbol) = new(name)
end

"""
    Class(name::Symbol)

What a node is — `:core`, `:cache`, `:phy`. The type of `class` attribute values.

A node's class is separate from its kind, which is its level in the tree. Classes never appear
in a path.
"""
struct Class <: AbstractTypedSymbol
    name::Symbol

    Class(name::Symbol) = new(name)
end

"""
    PowerModel(name::Symbol)

The power model a node is evaluated with. The type of `power_model` attribute values.

Names a model the engine holds. A model's coefficients are not written here.
"""
struct PowerModel <: AbstractTypedSymbol
    name::Symbol

    PowerModel(name::Symbol) = new(name)
end

"""
    Subdivision(name::Symbol)

The scheme a node is discretized by. The type of `subdivision` attribute values.

A scheme name, not a count: a bare number is not a legal value.
"""
struct Subdivision <: AbstractTypedSymbol
    name::Symbol

    Subdivision(name::Symbol) = new(name)
end

# Not a name a user ever writes: they name the type itself.
"""
    _symbol_tag(::Type{T}) -> Symbol

Return the key that symbol type `T` is tabulated under in a [`ChipVocabulary`](@ref), which
is also how `T` is named in error messages.

Defined for the types in `SYMBOL_TYPES` and no others, so any other type is a `MethodError`.
"""
_symbol_tag(::Type{VoltageDomain}) = :VoltageDomain
_symbol_tag(::Type{ClockDomain}) = :ClockDomain
_symbol_tag(::Type{Class}) = :Class
_symbol_tag(::Type{PowerModel}) = :PowerModel
_symbol_tag(::Type{Subdivision}) = :Subdivision

# A constant rather than a function: it can never depend on anything at run time, and a
# `ChipVocabulary` is built from it.
"""
    SYMBOL_TYPES

Every typed symbol type a [`ChipVocabulary`](@ref) tabulates, as a tuple of types.
"""
const SYMBOL_TYPES = (VoltageDomain, ClockDomain, Class, PowerModel, Subdivision)

"""
    ATTRIBUTE_TYPES

The engine's attribute namespace: every attribute key, and the type its value must take.

Keys are not declarable. An unrecognised key is an error, not a new attribute.

| Key | Value type | Meaning |
|---|---|---|
| `voltage_domain` | [`VoltageDomain`](@ref) | the rail this node is on — beats domain membership |
| `clock_domain` | [`ClockDomain`](@ref) | the clock this node is on — beats domain membership |
| `class` | [`Class`](@ref) | what the node is: core, cache, phy |
| `power_model` | [`PowerModel`](@ref) | the power model to evaluate the node with |
| `subdivision` | [`Subdivision`](@ref) | the scheme the node is discretized by |

# Examples
```jldoctest
julia> CalvanaEngine.Vocabulary.ATTRIBUTE_TYPES[:subdivision]
Subdivision
```
"""
const ATTRIBUTE_TYPES = Dict{Symbol,Type}(
    :voltage_domain => VoltageDomain,
    :clock_domain => ClockDomain,
    :class => Class,
    :power_model => PowerModel,
    :subdivision => Subdivision,
)

"""
    isattribute(key::Symbol) -> Bool

Return whether `key` is one of the engine's attribute keys.
"""
isattribute(key::Symbol) = haskey(ATTRIBUTE_TYPES, key)

"""
    attribute_keys() -> Vector{Symbol}

Return every attribute key the engine defines, sorted.
"""
attribute_keys() = sort!(collect(keys(ATTRIBUTE_TYPES)))

"""
    ChipVocabulary(; strict=true, warn_conflicts=true)

The set of names a description may use. A new vocabulary declares none.

With `strict=true` an undeclared name throws wherever [`resolve`](@ref) reaches it. With
`strict=false` it is declared on the spot and warned about, once — the second use of that
name finds it declared and is silent.

`warn_conflicts=true` warns when a node's domain membership disagrees with the
`voltage_domain` or `clock_domain` attribute it resolves to.

The struct is immutable but its declarations are not: [`declare!`](@ref) and
[`resolve`](@ref) add to the table in place. `==` compares that table by identity, so two
vocabularies holding the same names are equal only when they share it.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, VoltageDomain, :VC2)
VoltageDomain(:VC2)

julia> CalvanaEngine.Vocabulary.isdeclared(vocabulary, VoltageDomain, :VC2)
true
```
"""
struct ChipVocabulary
    "Whether an undeclared name throws instead of being declared where it is used."
    strict::Bool
    "Whether a domain membership disagreeing with a domain attribute warns."
    warn_conflicts::Bool
    "The declared names, keyed by symbol type as [`declared_symbols`](@ref) reports them."
    symbols::Dict{Symbol,Set{Symbol}}

    function ChipVocabulary(
        strict::Bool, warn_conflicts::Bool, symbols::Dict{Symbol,Set{Symbol}}
    )
        return new(strict, warn_conflicts, symbols)
    end
end

function ChipVocabulary(; strict::Bool=true, warn_conflicts::Bool=true)
    symbols = Dict{Symbol,Set{Symbol}}(
        _symbol_tag(K) => Set{Symbol}() for K in SYMBOL_TYPES
    )
    return ChipVocabulary(strict, warn_conflicts, symbols)
end

function Base.:(==)(a::ChipVocabulary, b::ChipVocabulary)
    return a.strict == b.strict &&
           a.warn_conflicts == b.warn_conflicts &&
           a.symbols == b.symbols
end

function Base.hash(vocabulary::ChipVocabulary, h::UInt)
    h = hash(vocabulary.strict, h)
    h = hash(vocabulary.warn_conflicts, h)
    return hash(vocabulary.symbols, h)
end

function Base.show(io::IO, vocabulary::ChipVocabulary)
    counts = join(
        ("$(k)=$(length(v))" for (k, v) in sort!(collect(vocabulary.symbols); by=first)),
        ", ",
    )
    print(
        io,
        "ChipVocabulary(strict=",
        vocabulary.strict,
        ", warn_conflicts=",
        vocabulary.warn_conflicts,
        ", ",
        counts,
        ")",
    )
    return nothing
end

"""
    declared_symbols(vocabulary, T::Type{<:AbstractTypedSymbol}) -> Vector{Symbol}

Return the declared symbols of kind `T`, sorted, as a fresh vector.
"""
function declared_symbols(
    vocabulary::ChipVocabulary, ::Type{T}
) where {T<:AbstractTypedSymbol}
    return sort!(collect(vocabulary.symbols[_symbol_tag(T)]))
end

"""
    isdeclared(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol) -> Bool
    isdeclared(vocabulary, symbol::AbstractTypedSymbol) -> Bool

Return whether `name` has been declared as a symbol of kind `T`.
"""
function isdeclared(
    vocabulary::ChipVocabulary, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    return name in vocabulary.symbols[_symbol_tag(T)]
end

function isdeclared(vocabulary::ChipVocabulary, symbol::AbstractTypedSymbol)
    return isdeclared(vocabulary, typeof(symbol), symbol.name)
end

"""
    declare!(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol) -> T
    declare!(vocabulary, symbol::AbstractTypedSymbol) -> typeof(symbol)

Declare `name` as a symbol of kind `T` in `vocabulary` and return it wrapped in `T`.

Declaring an already-declared symbol changes nothing and still returns `T(name)`. Names are
scoped per type, so declaring `:VC2` as a `VoltageDomain` leaves `ClockDomain(:VC2)`
undeclared. `strict` plays no part here — it governs [`resolve`](@ref), not this.

# Examples
```jldoctest
julia> vocabulary = ChipVocabulary();

julia> declare!(vocabulary, ClockDomain, :CD1)
ClockDomain(:CD1)

julia> declare!(vocabulary, ClockDomain(:CD1))
ClockDomain(:CD1)
```
"""
function declare!(
    vocabulary::ChipVocabulary, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    push!(vocabulary.symbols[_symbol_tag(T)], name)
    return T(name)
end

function declare!(vocabulary::ChipVocabulary, symbol::T) where {T<:AbstractTypedSymbol}
    return declare!(vocabulary, T, symbol.name)
end

"""
    resolve(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol) -> T

Return `T(name)` after checking `name` against `vocabulary`.

Throws `ArgumentError` listing the declared names of kind `T` if `name` is undeclared and
`vocabulary` is strict. On a non-strict `vocabulary` an undeclared `name` is instead
declared in it — so the call changes `vocabulary` — and warned about once.
"""
function resolve(
    vocabulary::ChipVocabulary, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    # Every symbol entering a description goes through here. A new path that builds symbols
    # without calling this is a hole in `strict`.
    isdeclared(vocabulary, T, name) && return T(name)
    if vocabulary.strict
        throw(
            ArgumentError(
                "undeclared $(_symbol_tag(T)) `:$(name)`; declared are $(_render(declared_symbols(vocabulary, T)))",
            ),
        )
    end
    @warn "registering undeclared $(_symbol_tag(T)) `:$(name)` (non-strict vocabulary)"
    return declare!(vocabulary, T, name)
end

"""
    attribute_type(key::Symbol) -> Type

Return the type the attribute `key` takes.

Throws `ArgumentError` listing every defined key if `key` is not one.

# Examples
```jldoctest
julia> CalvanaEngine.Vocabulary.attribute_type(:power_model)
PowerModel
```
"""
function attribute_type(key::Symbol)
    kind = get(ATTRIBUTE_TYPES, key, nothing)
    kind === nothing && throw(
        ArgumentError(
            "unknown attribute `$(key)`; the engine defines $(_render(attribute_keys()))." *
            " Attribute keys are not declarable — an unrecognised key is a typo, not a new attribute.",
        ),
    )
    return kind
end

"""
    validate_attribute(vocabulary, key::Symbol, value) -> value

Validate that `value` is a legal value for the attribute `key`, and return it.

Checks both that `value` has the type `key` requires and that its name is declared in
`vocabulary`. The message names every defined key when `key` is not one, and the expected
and actual types when `value` has the wrong one.

On a non-strict `vocabulary` an undeclared name is declared here and warned about rather
than rejected, so this call can add to `vocabulary`.
"""
function validate_attribute(vocabulary::ChipVocabulary, key::Symbol, value)
    kind = attribute_type(key)
    if !(value isa kind)
        throw(
            ArgumentError(
                "attribute `$(key)` expects a value of type `$(kind)`, got `$(repr(value))` of type `$(typeof(value))`",
            ),
        )
    end
    resolve(vocabulary, typeof(value)::Type{<:AbstractTypedSymbol}, value.name)
    return value
end

"""
    _render(names) -> String

Return `names` for an error message, comma-separated and each written `:name`, or the word
`none` when there are no names.
"""
_render(names) = isempty(names) ? "none" : join(("`:$(n)`" for n in names), ", ")

end # module Vocabulary

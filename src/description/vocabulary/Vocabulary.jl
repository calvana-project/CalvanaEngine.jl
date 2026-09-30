# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Vocabulary

Typed names for the things a description refers to, and the table that declares them.

*Attribute* keys are fixed ([`ATTRIBUTE_TYPES`](@ref)). A description declares the values
those *Attributes* may take, not new keys.

Nothing here is exported: qualify a name as `CalvanaEngine.Vocabulary.declare!`, or import
it by name.
"""
module Vocabulary

# `public` here covers two audiences: names a user calls, and names sibling modules call
# across the boundary. `resolve!`, `validate_attribute!`, `attribute_type` and
# `validate_subdivision` are the second kind; do not treat them as part of the user surface when changing them.

# --- typed symbols ----------------------------------------------------------------------
public AbstractTypedSymbol, VoltageDomain, ClockDomain, Class, PowerModel, Subdivision

# --- attributes -------------------------------------------------------------------------
public ATTRIBUTE_TYPES, attribute_keys, attribute_type, isattribute, validate_attribute!

# --- subdivisions -----------------------------------------------------------------------
public validate_subdivision

# --- the vocabulary ---------------------------------------------------------------------
public ChipVocabulary, declare!, declared_symbols, isdeclared, resolve!

"""
    AbstractTypedSymbol

Supertype of the *Typed symbols*. Each subtype wraps one `Symbol` in its `name` field.

Names are scoped per subtype: `:VC2` can be declared as both a `VoltageDomain` and a
`ClockDomain`, and the two are unrelated.

Build them with [`declare!`](@ref) or [`resolve!`](@ref). Note that calling a constructor
directly skips the check against a *Vocabulary*.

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

# Not `isbits`, because `Symbol` is not. Anything assuming these can live in an isbits
# container is wrong.

"""
    VoltageDomain(name::Symbol)

A power rail. The type of `voltage_domain` *Attribute* values.
"""
struct VoltageDomain <: AbstractTypedSymbol
    "The voltage *Domain*'s name."
    name::Symbol
end

"""
    ClockDomain(name::Symbol)

A clock. The type of `clock_domain` *Attribute* values.
"""
struct ClockDomain <: AbstractTypedSymbol
    "The clock *Domain*'s name."
    name::Symbol
end

"""
    Class(name::Symbol)

What a *Node* is, such as `:core`, `:cache` or `:phy`. The type of `class` *Attribute*
values.

A *Node*'s *Class* is separate from its *Kind*, which is its level in the tree. *Classes*
never appear in a *Path*.
"""
struct Class <: AbstractTypedSymbol
    "The *Class*'s name."
    name::Symbol
end

"""
    PowerModel(name::Symbol)

The power model a *Node* is evaluated with. The type of `power_model` *Attribute* values.

Names a model the engine holds. A model's coefficients are not written here.
"""
struct PowerModel <: AbstractTypedSymbol
    "The power model's name."
    name::Symbol
end

"""
    Subdivision(name::Symbol)

The scheme a *Node* is discretized by. The type of `subdivision` *Attribute* values.

A scheme name, not a count: a bare number is not a legal value.
"""
struct Subdivision <: AbstractTypedSymbol
    "The *Subdivision* scheme's name."
    name::Symbol
end

# The subdivisions the engine can cut a footprint or an outline by. A name outside this list
# would cut nothing, so it is refused wherever a subdivision enters a description: declared
# in a vocabulary, or written on a floorplan site or layer.
"""
    _KNOWN_SUBDIVISIONS

The names of the *Subdivisions* the engine can cut a *Footprint* or an *Outline* by.
"""
const _KNOWN_SUBDIVISIONS = (:grid_2x2,)

"""
    validate_subdivision(subdivision::Subdivision; context="") -> Subdivision

Return `subdivision` if the engine can cut by it: `grid_2x2`, 2 × 2 equal cells.

A non-empty `context` says where the name was met, such as ``"on layer `DIE`"``, and opens
the error message.

# Errors

Throws `ArgumentError` naming the *Subdivisions* the engine can cut, for any other.
"""
function validate_subdivision(subdivision::Subdivision; context::AbstractString="")
    subdivision.name in _KNOWN_SUBDIVISIONS && return subdivision
    return throw(
        ArgumentError(
            _in(
                context,
                "the engine cannot cut by the subdivision `:$(subdivision.name)`; it can " *
                "cut by " *
                _render(_KNOWN_SUBDIVISIONS),
            ),
        ),
    )
end

"""
    ATTRIBUTE_TYPES

The engine's *Attribute* namespace: every *Attribute* key, and the type its value must take.

Keys are not declarable. An unrecognised key is an error, not a new *Attribute*.

| Key | Value type | Meaning |
|---|---|---|
| `voltage_domain` | [`VoltageDomain`](@ref) | the rail this *Node* is on; beats *Domain* membership |
| `clock_domain` | [`ClockDomain`](@ref) | the clock this *Node* is on; beats *Domain* membership |
| `class` | [`Class`](@ref) | what the *Node* is: core, cache, phy |
| `power_model` | [`PowerModel`](@ref) | the power model to evaluate the *Node* with |
| `subdivision` | [`Subdivision`](@ref) | the scheme the *Node* is discretized by |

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

# Every symbol type a vocabulary declares is the value type of an attribute, so the types are
# read off `ATTRIBUTE_TYPES` rather than listed a second time. A declared name that is not an
# attribute value would break that, and would need its own list.

"""
    isattribute(key::Symbol) -> Bool

Return whether `key` is one of the engine's *Attribute* keys.
"""
isattribute(key::Symbol) = haskey(ATTRIBUTE_TYPES, key)

"""
    attribute_keys() -> Vector{Symbol}

Return every *Attribute* key the engine defines, sorted.
"""
attribute_keys() = sort!(collect(keys(ATTRIBUTE_TYPES)))

"""
    ChipVocabulary(; strict=true, warn_conflicts=true)

The set of names a description may use. A new *Vocabulary* declares none.

With `strict=true` an undeclared name throws wherever [`resolve!`](@ref) reaches it. With
`strict=false` it is declared on the spot and warned about once: the second use of that name
finds it declared and is silent.

`warn_conflicts=true` warns when a *Node*'s *Domain* membership disagrees with the
`voltage_domain` or `clock_domain` *Attribute* it resolves to.

The struct is immutable but its declarations are not: [`declare!`](@ref) and
[`resolve!`](@ref) add to the table in place. `==` and `hash` compare the flags and the
declared names.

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
    "Whether a *Domain* membership disagreeing with a *Domain* *Attribute* warns."
    warn_conflicts::Bool
    "The declared names, keyed by the symbol type they were declared as."
    symbols::Dict{DataType,Set{Symbol}}
end

function ChipVocabulary(; strict::Bool=true, warn_conflicts::Bool=true)
    symbols = Dict{DataType,Set{Symbol}}(
        T => Set{Symbol}() for T in values(ATTRIBUTE_TYPES)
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
        (
            "$(nameof(T))=$(length(names))" for
            (T, names) in sort!(collect(vocabulary.symbols); by=nameof ∘ first)
        ),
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

Return the names declared as type `T`, sorted, as a fresh vector.
"""
function declared_symbols(
    vocabulary::ChipVocabulary, ::Type{T}
) where {T<:AbstractTypedSymbol}
    return sort!(collect(_declared(vocabulary, T)))
end

"""
    isdeclared(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol) -> Bool
    isdeclared(vocabulary, symbol::AbstractTypedSymbol) -> Bool

Return whether `name` has been declared as type `T`.
"""
function isdeclared(
    vocabulary::ChipVocabulary, ::Type{T}, name::Symbol
) where {T<:AbstractTypedSymbol}
    return name in _declared(vocabulary, T)
end

function isdeclared(vocabulary::ChipVocabulary, symbol::AbstractTypedSymbol)
    return isdeclared(vocabulary, typeof(symbol), symbol.name)
end

"""
    declare!(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol) -> T
    declare!(vocabulary, symbol::AbstractTypedSymbol) -> typeof(symbol)

Declare `name` as type `T` in `vocabulary` and return it wrapped in `T`.

Declaring an already-declared symbol changes nothing and still returns `T(name)`. Names are
scoped per type, so declaring `:VC2` as a `VoltageDomain` leaves `ClockDomain(:VC2)`
undeclared. `strict` plays no part here; it governs [`resolve!`](@ref).

A *Subdivision* the engine cannot cut is refused, by [`validate_subdivision`](@ref), since
nothing could use it.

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
    symbol = T(name)
    symbol isa Subdivision && validate_subdivision(symbol)
    push!(_declared(vocabulary, T), name)
    return symbol
end

function declare!(vocabulary::ChipVocabulary, symbol::T) where {T<:AbstractTypedSymbol}
    return declare!(vocabulary, T, symbol.name)
end

"""
    resolve!(vocabulary, T::Type{<:AbstractTypedSymbol}, name::Symbol; context="") -> T

Return `T(name)` after checking `name` against `vocabulary`, declaring it first where
`vocabulary` is not strict.

- **Strict:** throws `ArgumentError` listing the declared names of type `T` if `name` is
  undeclared.
- **Not strict:** an undeclared `name` is declared in `vocabulary` and warned about, so this
  call changes `vocabulary`. The next call finds it declared and is silent.

A non-empty `context` says where the name was met, such as ``"at `/S0`"``, and opens the
error message.

Use [`isdeclared`](@ref) to ask whether a name is declared without declaring it.
"""
function resolve!(
    vocabulary::ChipVocabulary, ::Type{T}, name::Symbol; context::AbstractString=""
) where {T<:AbstractTypedSymbol}
    # Every symbol entering a description goes through here. A new path that builds symbols
    # without calling this is a hole in `strict`.
    isdeclared(vocabulary, T, name) && return T(name)
    if vocabulary.strict
        throw(
            ArgumentError(
                _in(
                    context,
                    "undeclared $(nameof(T)) `:$(name)`; declared are " *
                    _render(declared_symbols(vocabulary, T)),
                ),
            ),
        )
    end
    @warn "registering undeclared $(nameof(T)) `:$(name)` (non-strict vocabulary)"
    return declare!(vocabulary, T, name)
end

"""
    attribute_type(key::Symbol; context="") -> Type

Return the type the *Attribute* `key` takes.

Throws `ArgumentError` listing every defined key if `key` is not one. A non-empty `context`
says where the key was met and opens the message.

# Examples
```jldoctest
julia> CalvanaEngine.Vocabulary.attribute_type(:power_model)
PowerModel
```
"""
function attribute_type(key::Symbol; context::AbstractString="")
    kind = get(ATTRIBUTE_TYPES, key, nothing)
    kind === nothing && throw(
        ArgumentError(
            _in(
                context,
                "unknown attribute `$(key)`; the engine defines $(_render(attribute_keys()))." *
                " Attribute keys are not declarable: an unrecognised key is a typo, not a" *
                " new attribute.",
            ),
        ),
    )
    return kind
end

"""
    validate_attribute!(vocabulary, key::Symbol, value; context="") -> value

Validate that `value` is a legal value for the *Attribute* `key`, and return it.

Checks both that `value` has the type `key` requires and that its name is declared in
`vocabulary`. The message names every defined key when `key` is not one, and the expected
and actual types when `value` has the wrong one. A non-empty `context` says where the
*Attribute* was met, such as ``"at `/S0`"``, and opens every message.

On a non-strict `vocabulary` an undeclared name is declared here and warned about rather
than rejected, so this call can add to `vocabulary`.
"""
function validate_attribute!(
    vocabulary::ChipVocabulary, key::Symbol, value; context::AbstractString=""
)
    kind = attribute_type(key; context)
    if !(value isa kind)
        throw(
            ArgumentError(
                _in(
                    context,
                    "attribute `$(key)` expects a value of type `$(kind)`, got" *
                    " `$(repr(value))` of type `$(typeof(value))`",
                ),
            ),
        )
    end
    resolve!(vocabulary, typeof(value)::Type{<:AbstractTypedSymbol}, value.name; context)
    return value
end

"""
    _declared(vocabulary::ChipVocabulary, T::Type) -> Set{Symbol}

Return the set of names declared as type `T`, the table's own set rather than a copy.

Throws `ArgumentError` if `T` is not a type a *Vocabulary* declares.
"""
function _declared(vocabulary::ChipVocabulary, ::Type{T}) where {T}
    return get(vocabulary.symbols, T) do
        return throw(
            ArgumentError(
                "`$(nameof(T))` is not a type a vocabulary declares; those are " *
                join(("`$(nameof(S))`" for S in _symbol_types(vocabulary)), ", "),
            ),
        )
    end
end

"""
    _symbol_types(vocabulary::ChipVocabulary) -> Vector{DataType}

Return the symbol types `vocabulary` declares names for, sorted by name.
"""
function _symbol_types(vocabulary::ChipVocabulary)
    return sort!(collect(keys(vocabulary.symbols)); by=nameof)
end

"""
    _in(context::AbstractString, message::AbstractString) -> String

Return `message` opened by `context`, or `message` alone when `context` is empty.
"""
function _in(context::AbstractString, message::AbstractString)
    return isempty(context) ? message : context * ": " * message
end

"""
    _render(names) -> String

Return `names` for an error message, comma-separated and each written `:name`, or the word
`none` when there are no names.
"""
_render(names) = isempty(names) ? "none" : join(("`:$(n)`" for n in names), ", ")

end # module Vocabulary

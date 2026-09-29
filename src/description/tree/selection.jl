# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AnySegment()

Pattern segment matching exactly one *Node* name, written `*`.
"""
struct AnySegment end

"""
    AnyDepth()

Pattern segment matching zero or more *Node* names, written `**`.
"""
struct AnyDepth end

"""
    NamePattern(text::AbstractString; source=text)

Pattern segment matching one *Node* name against a glob written inside that name, such as
`CORE_*`, `*_ROW`, `PHY_?` or `L[123]`.

The glob is anchored: it has to match the name in full.

- **`*`** matches any run of characters, including none.
- **`?`** matches exactly one character.
- **`[…]`** matches one character of the class, ranges such as `0-9` included. A leading `!`
  or `^` negates the class, and a `]` written first in it is a literal `]`.
- **None of the three match `/`**, so one `NamePattern` never covers two *Path* segments.
- **No escape character.** Note that a `\\` matches a backslash, and every character with
  no glob meaning matches itself.

Equality and `hash` read `text` alone, so `NamePattern("CORE_?")` and
`NamePattern("CORE_[0-9]")` are different patterns whatever they match. The `matcher` a
pattern holds is always the one its `text` compiles to, so two patterns comparing equal
match the same names.

Throws `ArgumentError` if a `[` character class is left unclosed or does not compile. The
message quotes `source`, the whole path pattern `text` was taken from, where it differs.
"""
struct NamePattern
    "The glob as written."
    text::String
    "The anchored regex `text` compiles to."
    matcher::Regex

    # Derives `matcher` from `text`, so no pattern can hold one that disagrees with the text
    # `==` and `hash` read.
    function NamePattern(text::AbstractString; source::AbstractString=text)
        return new(String(text), _glob_matcher(text, source))
    end
end

Base.:(==)(a::NamePattern, b::NamePattern) = a.text == b.text
Base.hash(pattern::NamePattern, h::UInt) = hash(pattern.text, h)

"""
    PatternSegment

One segment of a [`PathPattern`](@ref): a literal name, a [`NamePattern`](@ref), `*`, or
`**`.
"""
const PatternSegment = Union{Symbol,NamePattern,AnySegment,AnyDepth}

"""
    _GLOB_CHARS

The characters that make a pattern segment a glob rather than a literal name.

A segment holding none of them stays a `Symbol` and is compared directly.
"""
const _GLOB_CHARS = ('*', '?', '[')

# The anchors are what make a glob match a whole name, and `[^/]` rather than `.` is what
# keeps a segment from spanning a `/`.
"""
    _glob_matcher(text::AbstractString, source::AbstractString) -> Regex

Compile the glob `text` into an anchored regex matching one whole *Node* name.

`*` becomes `[^/]*`, `?` becomes `[^/]`, a `[…]` class is copied across by
[`_glob_class!`](@ref), and every other character matches literally. Throws `ArgumentError`
quoting `text`, and `source` where it differs, if a `[` is left unclosed, or if the class it
holds is one the regex engine refuses, such as the reversed range `[9-0]`.
"""
function _glob_matcher(text::AbstractString, source::AbstractString)
    buffer = IOBuffer()
    print(buffer, '^')
    index = firstindex(text)
    while index <= lastindex(text)
        char = text[index]
        if char == '*'
            print(buffer, "[^/]*")
        elseif char == '?'
            print(buffer, "[^/]")
        elseif char == '['
            index = _glob_class!(buffer, text, index, source)
        else
            _print_literal(buffer, char)
        end
        index = nextind(text, index)
    end
    print(buffer, '$')
    pattern = String(take!(buffer))
    # `_glob_class!` rejects only an unclosed `[`; every other malformed class is refused by
    # PCRE instead, as an `ErrorException` that names neither the glob nor the pattern it came
    # from. This one call is wrapped so the message can.
    return try
        Regex(pattern)
    catch exception
        exception isa ErrorException || rethrow()
        throw(
            ArgumentError(
                "`$(text)` is not a usable glob" *
                _in_pattern(text, source) *
                ": " *
                sprint(showerror, exception),
            ),
        )
    end
end

"""
    _in_pattern(text::AbstractString, source::AbstractString) -> String

Return the clause naming `source`, the pattern a glob `text` was taken from, for an error
message, or an empty string when the glob is the whole pattern.
"""
function _in_pattern(text::AbstractString, source::AbstractString)
    return text == source ? "" : ", in pattern `$(source)`"
end

"""
    _glob_class!(buffer::IO, text::AbstractString, open::Int, source::AbstractString) -> Int

Write the `[…]` class of `text` that starts at `open` into `buffer` as a regex class, and
return the index of its closing `]`.

Translates the spellings the two dialects disagree on: a leading `!` becomes `^`, a `]`
written first stays a literal, and `\\`, `[` and `^` inside the class are escaped. Throws
`ArgumentError` quoting `text`, and `source` where it differs, when there is no closing `]`.
"""
function _glob_class!(buffer::IO, text::AbstractString, open::Int, source::AbstractString)
    index = nextind(text, open)
    print(buffer, '[')
    if index <= lastindex(text) && (text[index] == '!' || text[index] == '^')
        print(buffer, '^')          # a glob negates with `!`, a regex with `^`
        index = nextind(text, index)
    end
    if index <= lastindex(text) && text[index] == ']'
        print(buffer, "\\]")        # `]` first in a class is a literal, in both dialects
        index = nextind(text, index)
    end
    while index <= lastindex(text) && text[index] != ']'
        char = text[index]
        char in ('\\', '[', '^') && print(buffer, '\\')
        print(buffer, char)
        index = nextind(text, index)
    end
    if index > lastindex(text)
        throw(
            ArgumentError(
                "unclosed `[` in `$(text)`" *
                _in_pattern(text, source) *
                "; a character class needs a closing `]`",
            ),
        )
    end
    print(buffer, ']')
    return index
end

"""
    _REGEX_SPECIALS

The characters a regex reads as syntax, which [`_print_literal`](@ref) escapes.
"""
const _REGEX_SPECIALS = Set{Char}("\\.^\$|()[]{}*+?")

"""
    _print_literal(buffer::IO, char::AbstractChar)

Write `char` to `buffer`, backslash-escaped when a regex would read it as syntax.
"""
function _print_literal(buffer::IO, char::AbstractChar)
    char in _REGEX_SPECIALS && print(buffer, '\\')
    print(buffer, char)
    return nothing
end

"""
    _parse_segment(part::AbstractString, source::AbstractString) -> PatternSegment

Parse `part`, one `/`-separated piece of a pattern, into the segment it denotes.

[`AnyDepth`](@ref) for `**`, [`AnySegment`](@ref) for `*`, a [`NamePattern`](@ref) for
anything holding a glob character, and the plain `Symbol` otherwise.

`source` is the whole pattern, quoted in the error when the glob in `part` does not compile.
"""
function _parse_segment(part::AbstractString, source::AbstractString)
    part == "**" && return AnyDepth()
    part == "*" && return AnySegment()
    any(char -> char in _GLOB_CHARS, part) || return Symbol(part)
    return NamePattern(part; source)
end

"""
    _match_segment(segment::PatternSegment, name::Symbol) -> Bool

Return whether `segment` matches a single *Node* name.

Note that `AnyDepth` has no method here and raises `MethodError`: `**` spans a variable
number of segments, so [`_match_from`](@ref) is what handles it.
"""
_match_segment(segment::Symbol, name::Symbol) = segment === name
_match_segment(::AnySegment, ::Symbol) = true
_match_segment(segment::NamePattern, name::Symbol) = occursin(segment.matcher, String(name))

# No `AnyDepth` method here, and adding one would not help: `**` spans a variable number of
# segments, so `_match_from` has to handle it rather than ask about one name.

"""
    PathPattern(str::AbstractString)
    PathPattern(segments::Vector{PatternSegment})

A glob over *Node* *Paths*, following the `globstar` convention.

| Written | Matches |
|---|---|
| `NAME` | exactly that *Node* name |
| `*` | exactly one segment, whatever it is named |
| `**` | zero or more segments, so `A/**` includes `A` itself |
| `CORE_*`, `*_ROW` | one segment, by a glob inside the name |
| `PHY_?` | one segment, `?` standing for one character |
| `L[123]`, `CORE_[0-9]` | one segment, with a character class; `[!…]` negates |

A pattern is matched against a *Node*'s whole *Path* from the *Root*, so `COMPUTE/**` and
`/COMPUTE/**` select the same *Nodes*, while `COMPUTE` alone does not select `COMPUTE`'s
children. A leading `/` is dropped, and `string(::PathPattern)` gives the pattern back
without it.

- **Both ends are anchored**: every segment of the *Path* has to be consumed, so `COMPUTE/*`
  matches a *Path* of exactly two segments and nothing longer.
- **Equality** is on the segments as written, so `X` and `[X]` are different patterns
  although they match the same name; `hash` follows `==`.
- **The `Vector{PatternSegment}` form** takes the vector as given, neither copied nor
  checked, so it may repeat `**`, and an empty vector builds the pattern that matches only
  the *Root*.

# Errors

Throws `ArgumentError` for a pattern it cannot read:

- an empty segment, named by position, so `A//B` and `A/` are both rejected;
- the empty pattern, `""` or `"/"`, which could only ever match the implicit *Root*; `**` is
  what selects every *Node*;
- an unclosed `[` class inside a segment, quoting the whole pattern.

# Examples
```jldoctest
julia> pattern = CalvanaEngine.Tree.PathPattern("COMPUTE/*");

julia> CalvanaEngine.Tree.matches(pattern, [:COMPUTE, :CORE_0])
true

julia> CalvanaEngine.Tree.matches(pattern, [:COMPUTE, :CORE_0, :ALU])
false

julia> deep = CalvanaEngine.Tree.PathPattern("COMPUTE/**");

julia> CalvanaEngine.Tree.matches(deep, [:COMPUTE])
true
```
"""
struct PathPattern
    "The pattern's segments, one per `/`-separated piece, in *Path* order."
    segments::Vector{PatternSegment}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    PathPattern(segments::Vector{PatternSegment}) = new(segments)
end

function PathPattern(str::AbstractString)
    body = startswith(str, '/') ? str[(nextind(str, 1)):end] : str
    if isempty(body)
        # An empty pattern matches the root and nothing else, and `select` never returns the
        # root, so it can only ever select nothing. `**` is what selects every node.
        throw(
            ArgumentError(
                "an empty path pattern selects nothing: it matches only the implicit root," *
                " which is never selected. Write `**` to select every node.",
            ),
        )
    end
    parts = split(body, '/')
    segments = Vector{PatternSegment}(undef, length(parts))
    for (index, part) in enumerate(parts)
        if isempty(part)
            throw(
                ArgumentError(
                    "empty segment at position $(index) in pattern `$(str)`; segments " *
                    "must be non-empty and separated by a single `/`",
                ),
            )
        end
        segments[index] = _parse_segment(part, str)
    end
    return PathPattern(segments)
end

"""
    _segment_string(segment::PatternSegment) -> String

Return `segment` as it was written, the form `string(::PathPattern)` joins back together.
"""
_segment_string(segment::Symbol) = String(segment)
_segment_string(segment::NamePattern) = segment.text
_segment_string(::AnySegment) = "*"
_segment_string(::AnyDepth) = "**"

Base.string(pattern::PathPattern) = join(_segment_string.(pattern.segments), '/')
function Base.show(io::IO, pattern::PathPattern)
    return print(io, "PathPattern(\"", string(pattern), "\")")
end
Base.:(==)(a::PathPattern, b::PathPattern) = a.segments == b.segments
Base.hash(pattern::PathPattern, h::UInt) = hash(pattern.segments, h)

"""
    matches(pattern::PathPattern, segments::Vector{Symbol}) -> Bool

Return whether `segments`, a *Node*'s *Path* from the *Root*, matches `pattern` end to end.

Every name has to be consumed: without a `**`, a pattern matches only a *Path* of its own
length. The empty `segments` vector is the *Root*, which only an all-`**` pattern matches.
"""
function matches(pattern::PathPattern, segments::Vector{Symbol})
    return _match_from(pattern.segments, 1, segments, 1)
end

# `AnyDepth` is the only segment that needs a search: it spans a variable number of
# segments, so every split point is tried. Everything else consumes exactly one. This
# backtracks once per `**`, so `**/**/**/X` costs a power of the path's depth; with depths
# under ten that is harmless, and memoising it would cost more than it saves.
"""
    _match_from(
        pattern::Vector{PatternSegment}, pindex::Int, segments::Vector{Symbol}, sindex::Int
    ) -> Bool

Return whether `pattern` from `pindex` onwards matches `segments` from `sindex` onwards,
both running out together.

Both indices are 1-based; one past the end means an empty tail, which matches an empty
pattern tail. Recurses once per `**`.
"""
function _match_from(
    pattern::Vector{PatternSegment}, pindex::Int, segments::Vector{Symbol}, sindex::Int
)
    while pindex <= length(pattern)
        segment = pattern[pindex]
        if segment isa AnyDepth
            # `**` matches zero or more segments; try every split point.
            for skip in sindex:(length(segments) + 1)
                _match_from(pattern, pindex + 1, segments, skip) && return true
            end
            return false
        end
        sindex > length(segments) && return false
        _match_segment(segment, segments[sindex]) || return false
        pindex += 1
        sindex += 1
    end
    return sindex == length(segments) + 1
end

"""
    HasKind(kind::NodeKind)

Predicate holding for *Nodes* whose *Kind* is exactly `kind`.

Nothing checks that `kind` is one a [`KindTable`](@ref) declares; an undeclared one builds a
predicate that no *Node* satisfies.
"""
struct HasKind <: AbstractPredicate
    "The *Kind* a *Node* must carry, compared by name."
    kind::NodeKind
end

Base.:(==)(a::HasKind, b::HasKind) = a.kind == b.kind
Base.hash(predicate::HasKind, h::UInt) = hash(predicate.kind, hash(:HasKind, h))

"""
    HasAttribute(key::Symbol, value)

Predicate holding for *Nodes* whose resolved *Attribute* `key` equals `value`.

Resolved means inherited: a *Node* satisfies the predicate when the value was set on an
ancestor and nothing lower down overrode it. A *Node* for which `key` is set nowhere fails
the predicate rather than raising.

`value` is compared with `==` against what the tree stores, and a tree stores a *Vocabulary*
*Attribute* as a *Typed symbol*: `HasAttribute(:power_model, PowerModel(:cmos))` can hold,
while `HasAttribute(:power_model, :cmos)` matches nothing. The keyword form of
[`Selection`](@ref) converts a plain name to the *Typed symbol* for its key.
"""
struct HasAttribute{V} <: AbstractPredicate
    "The *Attribute* key, resolved through inheritance at each *Node*."
    key::Symbol
    "The value the *Attribute* must equal."
    value::V
end

Base.:(==)(a::HasAttribute, b::HasAttribute) = a.key == b.key && a.value == b.value

function Base.hash(predicate::HasAttribute, h::UInt)
    return hash(predicate.value, hash(predicate.key, hash(:HasAttribute, h)))
end

"""
    Selection(pattern::AbstractString; kind=nothing, attributes=Dict())
    Selection(pattern::PathPattern, predicates::Vector{AbstractPredicate})

A rule naming a set of *Nodes*: a path pattern, and conditions every selected *Node* must
also meet.

For example, `Selection("COMPUTE/**"; kind=:block, attributes=Dict(:class => :core))`
selects the blocks under `COMPUTE` whose *Class* is `core`.

- **`kind`** is a `Symbol` or a [`NodeKind`](@ref); `nothing` adds no condition.
- **`attributes`** maps an *Attribute* key to the value it must resolve to, so an inherited
  value counts. A `Symbol` or a string is converted to the *Typed symbol* the key takes, so
  `:class => :core` means `Class(:core)`.
- **Order** of the conditions from the keyword form is the *Kind* first, then the
  *Attributes* sorted by key, which keeps `==` independent of how `attributes` iterates.
- **`|`** joins two *Selections* into one that matches a *Node* either matches.
- **The pattern string** is read by [`PathPattern`](@ref), so a malformed or empty one
  throws here rather than at the first match.

[`parts`](@ref) returns a *Selection* as the keyword form's arguments.

# Errors

Throws `ArgumentError` if the pattern cannot be read, if an *Attribute* key is not one, or
if its value is neither the key's type nor a name that converts to it.

!!! note "Kinds and attribute names are not checked against a tree"
    A misspelled `kind`, or a name no *Vocabulary* declares, builds a *Selection* that
    matches nothing rather than throwing.

# Examples
```jldoctest
julia> Selection("/SOCKET_1/**") == Selection("SOCKET_1/**")
true

julia> Selection("**"; attributes=Dict(:class => :core)) ==
       Selection("**"; attributes=Dict(:class => Class(:core)))
true
```
"""
struct Selection <: AbstractSelection
    "The glob every selected *Node*'s *Path* must match."
    pattern::PathPattern
    "The conditions that must all hold on a *Node* the pattern matched; empty means none."
    predicates::Vector{AbstractPredicate}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function Selection(pattern::PathPattern, predicates::Vector{AbstractPredicate})
        return new(pattern, predicates)
    end
end

function Selection(
    pattern::AbstractString;
    kind::Union{Nothing,Symbol,NodeKind}=nothing,
    attributes::AbstractDict=Dict{Symbol,Any}(),
)
    predicates = AbstractPredicate[]
    if kind !== nothing
        push!(predicates, HasKind(kind isa NodeKind ? kind : NodeKind(kind)))
    end
    # `==` compares the two predicate vectors in order, so the keys are sorted to keep it
    # from depending on the iteration order of `attributes`.
    for (key, value) in sort!([Symbol(k) => v for (k, v) in attributes]; by=first)
        push!(predicates, HasAttribute(key, _attribute_value(key, value)))
    end
    return Selection(PathPattern(pattern), predicates)
end

"""
    _attribute_value(key::Symbol, value) -> AbstractTypedSymbol

Return `value` as the *Typed symbol* *Attribute* `key` takes: unchanged if it already is
one, and converted if it is a `Symbol` or a string naming one.

Throws `ArgumentError` naming the key and the type it takes for any other value, and for a
key that is not an *Attribute*.
"""
function _attribute_value(key::Symbol, value)
    T = attribute_type(key; context="in a selection")
    value isa T && return value
    value isa Union{Symbol,AbstractString} && return T(Symbol(value))
    return throw(
        ArgumentError(
            "in a selection: attribute `$(key)` takes a `$(T)` or a name, got" *
            " `$(repr(value))` of type `$(typeof(value))`",
        ),
    )
end

function Base.:(==)(a::Selection, b::Selection)
    return a.pattern == b.pattern && a.predicates == b.predicates
end

function Base.hash(selection::Selection, h::UInt)
    return hash(selection.predicates, hash(selection.pattern, hash(:Selection, h)))
end

"""
    SelectionUnion(parts::Vector{AbstractSelection})

The union of several *Selections*: a *Node* matching any part is selected.

`|` builds one and flattens as it goes, so `a | b | c` has three parts rather than two, in
the order written. Parts are not deduplicated, but [`select`](@ref) filters the tree's
*Nodes*, so a *Node* several parts match is still returned once.

# Examples
```jldoctest
julia> selection = Selection("A/**") | Selection("B/**") | Selection("C/**");

julia> length(selection.parts)
3
```
"""
struct SelectionUnion <: AbstractSelection
    "The *Selections* making up the union, in the order given."
    parts::Vector{AbstractSelection}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    SelectionUnion(parts::Vector{AbstractSelection}) = new(parts)
end

Base.:(==)(a::SelectionUnion, b::SelectionUnion) = a.parts == b.parts
function Base.hash(selection::SelectionUnion, h::UInt)
    return hash(selection.parts, hash(:SelectionUnion, h))
end

"""
    _as_written(value) -> String

Return an *Attribute* value as a caller writes it: a *Typed symbol* by its name, `:core`,
rather than as the `Class(:core)` it is held as.
"""
_as_written(value) = value isa AbstractTypedSymbol ? ":$(value.name)" : repr(value)

# Shown as the keyword form that builds it, so what the REPL prints can be pasted back, and
# the pattern and conditions it is held as stay out of view.
function Base.show(io::IO, selection::Selection)
    form = _keyword_form(selection)
    keywords = String[]
    form.kind === nothing || push!(keywords, "kind=$(repr(form.kind))")
    if !isempty(form.attributes)
        written = (
            "$(repr(key)) => $(_as_written(value))" for
            (key, value) in sort!(collect(form.attributes); by=first)
        )
        push!(keywords, "attributes=Dict(" * join(written, ", ") * ")")
    end
    print(io, "Selection(", repr(form.pattern))
    isempty(keywords) || print(io, "; ", join(keywords, ", "))
    return print(io, ")")
end

Base.show(io::IO, selection::SelectionUnion) = join(io, selection.parts, " | ")

"""
    _flatten(selection::AbstractSelection) -> Vector{AbstractSelection}

Return the parts of `selection` as a flat vector, whether or not it is a union.
"""
_flatten(selection::AbstractSelection) = AbstractSelection[selection]
_flatten(selection::SelectionUnion) = selection.parts

# Flattened on both sides, so unions build flat instead of nesting.
function Base.:|(a::AbstractSelection, b::AbstractSelection)
    return SelectionUnion(vcat(_flatten(a), _flatten(b)))
end

"""
    parts(selection) -> Vector{NamedTuple}

Return `selection` as the arguments of the keyword form of [`Selection`](@ref), one entry
per part of a union joined with `|`, in order.

Each entry is `(; pattern, kind, attributes)`: the pattern as a `String` without its leading
`/`, the *Kind*'s name or `nothing`, and a `Dict{Symbol,Any}` of the *Attribute* conditions.
Joining `Selection(p.pattern; kind=p.kind, attributes=p.attributes)` over the entries with
`|` gives back a *Selection* equal to `selection`.

Throws `ArgumentError` for a *Selection* built from conditions the keyword form cannot
state, such as two *Kinds*.

# Examples
```jldoctest
julia> only(CalvanaEngine.Tree.parts(Selection("/A/**"; kind=:block)))
(pattern = "A/**", kind = :block, attributes = Dict{Symbol, Any}())
```
"""
parts(selection::AbstractSelection) = map(_keyword_form, _flatten(selection))

"""
    _keyword_form(selection::Selection) -> NamedTuple

Return one *Selection* as the keyword form's arguments, the entry [`parts`](@ref) returns.
"""
function _keyword_form(selection::Selection)
    kind = nothing
    attributes = Dict{Symbol,Any}()
    for predicate in selection.predicates
        if predicate isa HasKind && kind === nothing
            kind = predicate.kind.name
        elseif predicate isa HasAttribute && !haskey(attributes, predicate.key)
            attributes[predicate.key] = predicate.value
        else
            throw(
                ArgumentError(
                    "selection `$(_describe(selection))` holds a condition the keyword form" *
                    " of `Selection` cannot state, so it has no keyword form",
                ),
            )
        end
    end
    return (; pattern=string(selection.pattern), kind, attributes)
end

# A domain concept, kept in this file because `ChipTree`'s fields are typed on it and
# `chip_tree.jl` is included before `domains.jl`.
#
# `selection` is typed abstractly on purpose, although a field is otherwise concrete: a domain
# takes any selection, and matching one is chosen at run time anyway, since the conditions
# inside a selection are of mixed types. A concrete field would repeat the list of selection
# types here and buy speed only where a description is read, which is not where time is spent.
"""
    DomainDefinition(selection::AbstractSelection; allow_empty=false)
    DomainDefinition(selection::AbstractSelection, allow_empty::Bool)

A *Domain*'s membership rule: the *Selection* naming the *Nodes* that belong to it.

Unless `allow_empty=true`, [`domain_members`](@ref) and [`validate_tree`](@ref) throw
`ArgumentError` when the *Selection* matches no *Node*.

Note that membership is the *Selection*, not a list of *Nodes*: it is matched again on every
call, so *Nodes* added after the *Domain* was defined join it.
"""
struct DomainDefinition
    "The *Selection* naming the *Domain*'s members."
    selection::AbstractSelection
    "Whether the *Selection* may match no *Node* without that being an error."
    allow_empty::Bool
end

function DomainDefinition(selection::AbstractSelection; allow_empty::Bool=false)
    return DomainDefinition(selection, allow_empty)
end

function Base.:(==)(a::DomainDefinition, b::DomainDefinition)
    return a.selection == b.selection && a.allow_empty == b.allow_empty
end

function Base.hash(definition::DomainDefinition, h::UInt)
    return hash(
        definition.allow_empty, hash(definition.selection, hash(:DomainDefinition, h))
    )
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AnySegment()

Pattern segment matching exactly one node name — written `*`.
"""
struct AnySegment end

"""
    AnyDepth()

Pattern segment matching zero or more node names — written `**`.
"""
struct AnyDepth end

"""
    NamePattern(text::AbstractString)

Pattern segment matching one node name against a glob written inside that name — `CORE_*`,
`*_ROW`, `PHY_?`, `L[123]`.

The glob is anchored: it has to match the name in full.

- **`*`** matches any run of characters, including none.
- **`?`** matches exactly one character.
- **`[…]`** matches one character of the class, ranges such as `0-9` included. A leading `!`
  or `^` negates the class, and a `]` written first in it is a literal `]`.
- **None of the three match `/`**, so one `NamePattern` never covers two path segments.
- **No escape character.** Note that a `\\` matches a backslash, and every character with
  no glob meaning matches itself.

Equality and `hash` read `text` alone, so `NamePattern("CORE_?")` and
`NamePattern("CORE_[0-9]")` are different patterns whatever they match. The `matcher` a
pattern holds is always the one its `text` compiles to, so two patterns comparing equal
match the same names.

Throws `ArgumentError` if a `[` character class is left unclosed or does not compile.
"""
struct NamePattern
    "The glob as written."
    text::String
    # Built by `_glob_matcher` on the way in. A `matcher` from any other source makes two
    # patterns that match different names compare equal, since `==` reads `text` alone.
    "The anchored regex `text` compiles to."
    matcher::Regex

    NamePattern(text::String, matcher::Regex) = new(text, matcher)
end

NamePattern(text::AbstractString) = NamePattern(String(text), _glob_matcher(text))

Base.:(==)(a::NamePattern, b::NamePattern) = a.text == b.text
Base.hash(pattern::NamePattern, h::UInt) = hash(pattern.text, h)

"""
    PatternSegment

One segment of a [`PathPattern`](@ref): a literal name, a [`NamePattern`](@ref), `*`, or `**`.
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
    _glob_matcher(text::AbstractString) -> Regex

Compile the glob `text` into an anchored regex matching one whole node name.

`*` becomes `[^/]*`, `?` becomes `[^/]`, a `[…]` class is copied across by
[`_glob_class!`](@ref), and every other character matches literally. Throws `ArgumentError`
quoting `text` if a `[` is left unclosed, or if the class it holds is one the regex engine
refuses — a reversed range such as `[9-0]`, say.
"""
function _glob_matcher(text::AbstractString)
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
            index = _glob_class!(buffer, text, index)
        else
            _print_literal(buffer, char)
        end
        index = nextind(text, index)
    end
    print(buffer, '$')
    pattern = String(take!(buffer))
    # `_glob_class!` rejects only an unclosed `[`; every other malformed class is refused by
    # PCRE instead, as an `ErrorException` that would escape the caller's `ArgumentError`
    # wrapping and name neither the glob nor the pattern it came from.
    return try
        Regex(pattern)
    catch exception
        exception isa ArgumentError && rethrow()
        throw(
            ArgumentError("`$(text)` is not a usable glob: " * sprint(showerror, exception))
        )
    end
end

"""
    _glob_class!(buffer::IO, text::AbstractString, open::Int) -> Int

Write the `[…]` class of `text` that starts at `open` into `buffer` as a regex class, and
return the index of its closing `]`.

Translates the spellings the two dialects disagree on: a leading `!` becomes `^`, a `]`
written first stays a literal, and `\\`, `[` and `^` inside the class are escaped. Throws
`ArgumentError` quoting `text` when there is no closing `]`.
"""
function _glob_class!(buffer::IO, text::AbstractString, open::Int)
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
                "unclosed `[` in `$(text)`; a character class needs a closing `]`"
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
    try
        return NamePattern(part)
    catch exception
        exception isa ArgumentError || rethrow()
        throw(ArgumentError(exception.msg * ", in pattern `$(source)`"))
    end
end

"""
    _match_segment(segment::PatternSegment, name::Symbol) -> Bool

Return whether `segment` matches a single node name.

Note that `AnyDepth` has no method here and raises `MethodError`; `**` spans a variable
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

A glob over node paths, following the `globstar` convention.

| Written | Matches |
|---|---|
| `NAME` | exactly that node name |
| `*` | exactly one segment, whatever it is named |
| `**` | zero or more segments, so `A/**` includes `A` itself |
| `CORE_*`, `*_ROW` | one segment, by a glob inside the name |
| `PHY_?` | one segment, `?` standing for one character |
| `L[123]`, `CORE_[0-9]` | one segment, with a character class; `[!…]` negates |

A pattern is matched against a node's whole path from the root, so `COMPUTE/**` and
`/COMPUTE/**` select the same nodes, while `COMPUTE` alone does not select `COMPUTE`'s
children. A leading `/` is dropped, and `string(::PathPattern)` gives the pattern back
without it.

- **Both ends are anchored**: every segment of the path has to be consumed, so `COMPUTE/*`
  matches a path of exactly two segments and nothing longer.
- **Equality** is on the segments as written, so `X` and `[X]` are different patterns
  although they match the same name; `hash` follows `==`.
- **The `Vector{PatternSegment}` form** takes the vector as given — neither copied nor
  checked, so it may repeat `**`, and an empty vector builds the pattern that matches only
  the root.

# Errors

Throws `ArgumentError` for a pattern it cannot read:

- an empty segment, named by position, so `A//B` and `A/` are both rejected;
- the empty pattern, `""` or `"/"`, which could only ever match the implicit root — write
  `**` to select every node;
- an unclosed `[` class inside a segment, quoting the whole pattern.

# Examples
```jldoctest
julia> pattern = CalvanaEngine.Layout.PathPattern("COMPUTE/*");

julia> CalvanaEngine.Layout.matches(pattern, [:COMPUTE, :CORE_0])
true

julia> CalvanaEngine.Layout.matches(pattern, [:COMPUTE, :CORE_0, :ALU])
false

julia> deep = CalvanaEngine.Layout.PathPattern("COMPUTE/**");

julia> CalvanaEngine.Layout.matches(deep, [:COMPUTE])
true
```
"""
struct PathPattern
    "One entry per `/`-separated segment, in path order."
    segments::Vector{PatternSegment}

    PathPattern(segments::Vector{PatternSegment}) = new(segments)
end

function PathPattern(str::AbstractString)
    body = startswith(str, '/') ? str[(nextind(str, 1)):end] : str
    if isempty(body)
        # An empty pattern matches the root and nothing else, and `select` never returns the
        # root — so it can only ever select nothing. `**` is what selects every node.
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
                    "empty segment at position $(index) in pattern `$(str)`; segments must be non-empty and separated by a single `/`",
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

Return whether `segments` — a node's path from the root — matches `pattern` end to end.

Every name has to be consumed: without a `**`, a pattern matches only a path of its own
length. The empty `segments` vector is the root, which only an all-`**` pattern matches.
"""
function matches(pattern::PathPattern, segments::Vector{Symbol})
    return _match_from(pattern.segments, 1, segments, 1)
end

# `AnyDepth` is the only segment that needs a search: it spans a variable number of
# segments, so every split point is tried. Everything else consumes exactly one.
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

Predicate holding for nodes whose kind is exactly `kind`.

Nothing checks that `kind` is one a [`KindTable`](@ref) declares; an undeclared one builds a
predicate that no node satisfies.
"""
struct HasKind <: AbstractPredicate
    "The kind a node must carry, compared by name."
    kind::NodeKind

    HasKind(kind::NodeKind) = new(kind)
end

Base.:(==)(a::HasKind, b::HasKind) = a.kind == b.kind
Base.hash(predicate::HasKind, h::UInt) = hash(predicate.kind, hash(:HasKind, h))

"""
    HasAttribute(key::Symbol, value)

Predicate holding for nodes whose resolved attribute `key` equals `value`.

Resolved means inherited: a node satisfies the predicate when the value was set on an ancestor
and nothing lower down overrode it. A node for which `key` is set nowhere fails the predicate
rather than raising.

`value` is compared with `==` against what the tree stores, and a tree stores a vocabulary
attribute as a typed symbol: `HasAttribute(:power_model, PowerModel(:cmos))` can hold, while
`HasAttribute(:power_model, :cmos)` matches nothing.
"""
struct HasAttribute{V} <: AbstractPredicate
    "The attribute key, resolved through inheritance at each node."
    key::Symbol
    "The value the attribute must equal."
    value::V

    HasAttribute(key::Symbol, value::V) where {V} = new{V}(key, value)
end

Base.:(==)(a::HasAttribute, b::HasAttribute) = a.key == b.key && a.value == b.value

function Base.hash(predicate::HasAttribute, h::UInt)
    return hash(predicate.value, hash(predicate.key, hash(:HasAttribute, h)))
end

"""
    Selection(pattern::PathPattern, predicates::Vector{AbstractPredicate})
    Selection(pattern::AbstractString; kind=nothing, attributes=Dict())

A path glob together with predicates that must all hold — blocks under `COMPUTE/**` whose
class is `core`.

- **`kind`** adds a [`HasKind`](@ref) predicate and takes a `Symbol` or a
  [`NodeKind`](@ref); `nothing` adds none.
- **`attributes`** adds one [`HasAttribute`](@ref) per entry, tested against the resolved,
  and so possibly inherited, value.
- **Predicate order** from the keyword form is the kind first, then the attributes sorted
  by key, which keeps `==` independent of how `attributes` iterates. The two-argument form
  keeps the vector as given, and `==` compares predicates in order.
- **`|`** joins two selections into a [`SelectionUnion`](@ref).
- **The pattern string** goes through [`PathPattern`](@ref), so a malformed or empty one
  throws `ArgumentError` here rather than at the first match.

!!! note "Kinds and attribute values are not checked here"
    Nothing here is checked against a [`KindTable`](@ref) or a vocabulary. A misspelled `kind`
    or attribute value builds a selection that matches nothing rather than throwing.

# Examples
```jldoctest
julia> Selection("/SOCKET_1/**") == Selection("SOCKET_1/**")
true

julia> Selection("**"; kind=:block) == Selection("**"; kind=NodeKind(:block))
true
```
"""
struct Selection <: AbstractSelection
    "The glob every selected node's path must match."
    pattern::PathPattern
    "Conditions that must all hold on a node the pattern matched; empty means none."
    predicates::Vector{AbstractPredicate}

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
    for key in sort!(collect(keys(attributes)))
        push!(predicates, HasAttribute(Symbol(key), attributes[key]))
    end
    return Selection(PathPattern(pattern), predicates)
end

function Base.:(==)(a::Selection, b::Selection)
    return a.pattern == b.pattern && a.predicates == b.predicates
end

function Base.hash(selection::Selection, h::UInt)
    return hash(selection.predicates, hash(selection.pattern, hash(:Selection, h)))
end

"""
    SelectionUnion(parts::Vector{AbstractSelection})

The union of several selections: a node matching any part is selected.

`|` builds one and flattens as it goes, so `a | b | c` has three parts rather than two, in
the order written. Parts are not deduplicated, but [`select`](@ref) filters the tree's
nodes, so a node several parts match is still returned once.

# Examples
```jldoctest
julia> selection = Selection("A/**") | Selection("B/**") | Selection("C/**");

julia> length(selection.parts)
3
```
"""
struct SelectionUnion <: AbstractSelection
    "The selections making up the union, in the order given."
    parts::Vector{AbstractSelection}

    SelectionUnion(parts::Vector{AbstractSelection}) = new(parts)
end

Base.:(==)(a::SelectionUnion, b::SelectionUnion) = a.parts == b.parts
function Base.hash(selection::SelectionUnion, h::UInt)
    return hash(selection.parts, hash(:SelectionUnion, h))
end

"""
    _parts(selection::AbstractSelection) -> Vector{AbstractSelection}

Return the parts of `selection` as a flat vector, whether or not it is a union.
"""
_parts(selection::AbstractSelection) = AbstractSelection[selection]
_parts(selection::SelectionUnion) = selection.parts

# Flattened through `_parts` on both sides, so unions build flat instead of nesting.
function Base.:|(a::AbstractSelection, b::AbstractSelection)
    return SelectionUnion(vcat(_parts(a), _parts(b)))
end

"""
    DomainDefinition(selection::AbstractSelection; allow_empty=false)
    DomainDefinition(selection::AbstractSelection, allow_empty::Bool)

A domain's membership rule: the selection naming the nodes that belong to it.

Unless `allow_empty=true`, [`domain_members`](@ref) and [`validate_tree`](@ref) throw
`ArgumentError` when the selection matches no node.

Note that membership is the selection, not a list of nodes: it is matched again on every
call, so nodes added after the domain was defined join it.
"""
struct DomainDefinition
    "The rule naming the domain's members."
    selection::AbstractSelection
    "Whether matching no node is allowed rather than an error at the point of use."
    allow_empty::Bool

    function DomainDefinition(selection::AbstractSelection, allow_empty::Bool)
        return new(selection, allow_empty)
    end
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

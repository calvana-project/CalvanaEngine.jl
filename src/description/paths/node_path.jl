# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Relative is the no-slash form, as in a shell. From the tree the two forms name the same node;
# they differ only when resolved against a node, which is what a template relies on: paths inside
# a unit placed several times must name something below the placement, never an ancestor.
# Equality compares the absolute flag, so `NodePath("A")` and `NodePath("/A")` are different
# keys in a `Dict` even where they name the same node.
"""
    NodePath(segments::Vector{Symbol}, absolute::Bool)
    NodePath(str::AbstractString)
    NodePath(segments::Symbol...)

A *Path* to a *Node*, absolute or relative.

A *Path* that starts with `/` is **absolute**: it is followed from the *Root* of the tree,
whichever *Node* it is resolved against. A *Path* without one is **relative**: it is
followed from the *Node* it is resolved against, so one relative *Path* can name a different
*Node* from each starting point. The `Symbol...` form always builds a relative *Path*. `"/"`
names the *Root*, and `""` names the starting point itself.

- **Equality** covers the flag as well as the names, so `NodePath("A")` and `NodePath("/A")`
  are different *Paths*; `hash` follows `==`.
- **Iteration** yields the segments outermost first, so `length` counts them and `isempty`
  holds for `"/"` and `""` alike.
- **`string`** returns the *Path* as written, leading `/` included when it is absolute.
- **The `Vector{Symbol}` form** takes the vector as given, neither copied nor checked. Note
  that a segment may then hold a `/` that `string` renders as a separator.

# Errors

Throws `ArgumentError`:

- from the string form, naming the position of an empty segment, so `A//B` and `A/` are both
  rejected;
- from the `Symbol...` form, for a segment that is empty or holds a `/`, since no *Path*
  could carry it.

# Examples
```jldoctest
julia> node_path = NodePath(:SOCKET_1, :COMPUTE)
NodePath("SOCKET_1/COMPUTE")

julia> node_path.absolute
false

julia> NodePath("A") == NodePath("/A")
false
```

See also [`resolve_node`](@ref CalvanaEngine.Description.Tree.resolve_node).
"""
struct NodePath
    "The names along the *Path*, outermost first, without the *Root*."
    segments::Vector{Symbol}
    "Whether the *Path* was written with a leading `/`."
    absolute::Bool

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    NodePath(segments::Vector{Symbol}, absolute::Bool) = new(segments, absolute)
end

function NodePath(str::AbstractString)
    absolute = startswith(str, '/')
    body = absolute ? str[(nextind(str, 1)):end] : str
    if isempty(body)
        return NodePath(Symbol[], absolute)
    end
    parts = split(body, '/')
    segments = Vector{Symbol}(undef, length(parts))
    for (index, part) in enumerate(parts)
        if isempty(part)
            throw(
                ArgumentError(
                    "empty segment at position $(index) in path `$(str)`; segments must " *
                    "be non-empty and separated by a single `/`",
                ),
            )
        end
        segments[index] = Symbol(part)
    end
    return NodePath(segments, absolute)
end

function NodePath(segments::Symbol...)
    foreach(_check_segment, segments)
    return NodePath(Symbol[segments...], false)
end

"""
    _check_segment(segment::Symbol)

Validate that `segment` can be one segment of a *Path*: not empty, and holding no `/`.
"""
function _check_segment(segment::Symbol)
    text = String(segment)
    isempty(text) && throw(ArgumentError("a path segment cannot be empty"))
    occursin('/', text) && throw(
        ArgumentError(
            "path segment `$(text)` holds a `/`, which separates segments; write the" *
            " segments separately, as in `NodePath(" *
            join((":" * part for part in split(text, '/')), ", ") *
            ")`",
        ),
    )
    return nothing
end

Base.:(==)(a::NodePath, b::NodePath) = a.absolute == b.absolute && a.segments == b.segments
Base.hash(path::NodePath, h::UInt) = hash(path.segments, hash(path.absolute, h))
Base.isempty(path::NodePath) = isempty(path.segments)
Base.length(path::NodePath) = length(path.segments)
Base.eltype(::Type{NodePath}) = Symbol
Base.iterate(path::NodePath, state::Int=1) = iterate(path.segments, state)

function Base.string(path::NodePath)
    body = join(path.segments, '/')
    return path.absolute ? "/" * body : body
end

Base.show(io::IO, path::NodePath) = print(io, "NodePath(\"", string(path), "\")")

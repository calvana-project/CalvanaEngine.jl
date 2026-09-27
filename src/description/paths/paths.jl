# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    NodePath(segments::Vector{Symbol}, absolute::Bool)
    NodePath(str::AbstractString)
    NodePath(segments::Symbol...)

A path to a node, absolute or relative.

A leading `/` makes the path absolute: it resolves from the root whatever node it is resolved
against. Without one it resolves from the node it is given, and the `Symbol...` form is always
relative. `"/"` names the root; `""` names the node it is resolved against.

- **Equality** covers the flag as well as the names, so `NodePath("A")` and `NodePath("/A")`
  are different paths; `hash` follows `==`.
- **Iteration** yields the segments outermost first, so `length` counts them and `isempty`
  holds for `"/"` and `""` alike.
- **`string`** returns the path as written, leading `/` included when it is absolute.
- **The `Vector{Symbol}` form** takes the vector as given — neither copied nor checked. Note
  that a segment may then hold a `/` that `string` renders as a separator.

Throws `ArgumentError` naming the position of an empty segment, so `A//B` and `A/` are both
rejected.

# Examples
```jldoctest
julia> node_path = NodePath(:SOCKET_1, :COMPUTE)
NodePath("SOCKET_1/COMPUTE")

julia> node_path.absolute
false

julia> NodePath("A") == NodePath("/A")
false
```

See also [`resolve_node`](@ref CalvanaEngine.Description.Tree.resolve_node) and
[`path`](@ref CalvanaEngine.Description.Tree.path).
"""
struct NodePath
    "The names along the path, outermost first, without the root."
    segments::Vector{Symbol}
    "Whether the path was written with a leading `/`."
    absolute::Bool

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
                    "empty segment at position $(index) in path `$(str)`; segments must be non-empty and separated by a single `/`",
                ),
            )
        end
        segments[index] = Symbol(part)
    end
    return NodePath(segments, absolute)
end

NodePath(segments::Symbol...) = NodePath(Symbol[segments...], false)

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

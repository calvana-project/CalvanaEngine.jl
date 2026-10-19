# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    TileGraph{E}(ntiles::Integer)

Return an empty graph over *Tiles* `1:ntiles`, whose edges are rows of type `E`. Rows are
added with `push!` and `append!`.

A row is one place where two *Tiles* meet: a value whose fields `a` and `b` are the numbers
of the two *Tiles*, beside whatever that kind of meeting carries. Every *Tile* is a vertex,
whether or not a row touches it.

- **Several rows may join one pair of *Tiles*,** one for each place they meet, and each is
  kept.
- **A row is stored once, as added.** Nothing mirrors it: the row with `a = 1` and `b = 2`
  is the one edge between *Tiles* 1 and 2, and [`neighbors`](@ref) finds it from either
  end.
- **Rows stay in the order they were added.**

Read it through [`ntiles`](@ref), [`edges`](@ref) and [`neighbors`](@ref).

# Errors

Throws `ArgumentError` where `ntiles` is negative, or where `E` is not a concrete type with
fields `a` and `b`.

# Examples
```jldoctest
julia> Overlap = @NamedTuple{a::Int, b::Int, shared::Float64};

julia> graph = TileGraph{Overlap}(11)
TileGraph: 11 Tiles, 0 edges

julia> push!(graph, (a=1, b=7, shared=16.0));

julia> append!(graph, [(a=1, b=9, shared=8.0), (a=2, b=7, shared=6.0)])
TileGraph: 11 Tiles, 3 edges

julia> neighbors(graph, 7)
2-element Vector{Int64}:
 1
 2

julia> neighbors(graph, 4)
Int64[]
```
"""
struct TileGraph{E}
    "The number of *Tiles*: the vertices are `1:ntiles`."
    ntiles::Int
    "The rows, in the order they were added."
    edges::Vector{E}

    # Hides the fields: a graph starts empty, so every row enters through `push!`, which
    # checks the two Tiles it names.
    function TileGraph{E}(ntiles::Integer) where {E}
        ntiles >= 0 || throw(
            ArgumentError("a graph needs a number of Tiles of 0 or more, got $(ntiles)")
        )
        isconcretetype(E) && hasfield(E, :a) && hasfield(E, :b) || throw(
            ArgumentError(
                "a row type needs to be concrete, with fields `a` and `b` naming two " *
                "Tiles; got `$(E)`",
            ),
        )
        return new{E}(ntiles, E[])
    end
end

function Base.show(io::IO, graph::TileGraph)
    print(io, "TileGraph: ", graph.ntiles, " Tiles, ", length(graph.edges), " edges")
    return nothing
end

"""
    push!(graph::TileGraph{E}, row::E) -> TileGraph{E}

Add `row` to `graph`, after the rows already there, and return `graph`.

Throws `ArgumentError` where `row.a` or `row.b` is no *Tile* of `graph`, or where the two
are the same *Tile*; `graph` is then unchanged.
"""
function Base.push!(graph::TileGraph{E}, row::E) where {E}
    (; a, b) = row
    for tile in (a, b)
        1 <= tile <= graph.ntiles || throw(
            ArgumentError(
                "a row joins Tile $(tile), but the graph's Tiles are 1:$(graph.ntiles)"
            ),
        )
    end
    a == b && throw(ArgumentError("a row joins Tile $(a) to itself"))
    push!(graph.edges, row)
    return graph
end

"""
    append!(graph::TileGraph, rows) -> TileGraph

Add each of `rows` to `graph` in turn, as `push!` does, and return `graph`.

Throws what `push!` throws. The rows before the one refused stay added.
"""
function Base.append!(graph::TileGraph, rows)
    for row in rows
        push!(graph, row)
    end
    return graph
end

"""
    ntiles(graph::TileGraph) -> Int

Return the number of *Tiles* in `graph`, those no row touches included.
"""
ntiles(graph::TileGraph) = graph.ntiles

"""
    edges(graph::TileGraph{E}) -> Vector{E}
    edges(graph::TileGraph{E}, tile::Integer) -> Vector{E}

Return every row of `graph`, or the rows with `tile` at either end, in the order they were
added.

The first form returns the rows `graph` holds: read them, do not modify them, since a row
added that way skips the checks of `push!`. The second returns a new vector, and costs a
pass over every row. Throws `BoundsError` for a `tile` that is no *Tile* of `graph`.

# Examples
```jldoctest
julia> Overlap = @NamedTuple{a::Int, b::Int, shared::Float64};

julia> graph = TileGraph{Overlap}(11);

julia> append!(graph, [(a=1, b=7, shared=16.0), (a=2, b=7, shared=6.0)]);

julia> edges(graph, 2)
1-element Vector{@NamedTuple{a::Int64, b::Int64, shared::Float64}}:
 (a = 2, b = 7, shared = 6.0)
```
"""
edges(graph::TileGraph) = graph.edges

function edges(graph::TileGraph, tile::Integer)
    checkbounds(1:(graph.ntiles), tile)
    return filter(row -> row.a == tile || row.b == tile, graph.edges)
end

"""
    neighbors(graph::TileGraph, tile::Integer) -> Vector{Int}

Return the *Tiles* that share a row with `tile`, sorted, each once however many rows join
them. A *Tile* no row touches has none.

Costs a pass over every row. Throws `BoundsError` for a `tile` that is no *Tile* of `graph`.
See [`TileGraph`](@ref) for an example.
"""
function neighbors(graph::TileGraph, tile::Integer)
    checkbounds(1:(graph.ntiles), tile)
    found = Int[]
    for row in graph.edges
        row.a == tile && push!(found, row.b)
        row.b == tile && push!(found, row.a)
    end
    return unique!(sort!(found))
end

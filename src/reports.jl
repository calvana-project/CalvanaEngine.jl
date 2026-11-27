# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The power reports a script reads by name. Each takes, in turn, a run; a record with the
# simulator that filled it; or the power on every Tile, bare or as a TilePower. The by-name
# reports sum the Tiles of each group, a domain or a Node, through one matrix of groups ×
# Tiles, and over a record fold it into the power maps, so that no Tiles × Steps matrix is
# built.

"""
    tile_power(run::ChipRun) -> TilePower

Return the power on every *Tile* at every *Step* of `run`, in W, *Tiles* × *Steps*: each
call's, as [`tile_power`](@ref CalvanaEngine.Power.tile_power) reads its record, joined in
order, as the readers of a run join theirs. Allocates the static part and the total of each
call, 8 bytes a *Tile* a *Step* each.

# Examples
```jldoctest
julia> using CalvanaEngine: tile_power

julia> study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]);

julia> run = load_run(files...);

julia> simulate!(run, 0.01); simulate!(run, 0.02);

julia> tile_power(run)   # the two calls' Steps, one after the other
TilePower: 6 Tiles, 300 Steps
```
"""
function tile_power(run::ChipRun)
    parts = [tile_power(record, run.simulator) for record in run.records]
    n = length(run.T)
    return TilePower(
        _Joined(n, [p.dynamic for p in parts]),
        _Joined(n, [p.static for p in parts]),
        _Joined(n, [p.total for p in parts]),
        run.simulator.chip_power.chip,
    )
end

"""
    _DomainKind

The kinds of name a *Tile* has one of, by which [`domain_power`](@ref) sums.
"""
const _DomainKind = Union{VoltageDomain,ClockDomain,PowerModelType,Class}

"""
    domain_power(run::ChipRun, T) -> NamedTuple
    domain_power(record::SimulationRecord, sim::ChipSimulator, catalog::CompiledCatalog,
                 T) -> NamedTuple
    domain_power(catalog::CompiledCatalog, T, tp::TilePower) -> NamedTuple
    domain_power(catalog::CompiledCatalog, T, tile_watts::AbstractVecOrMat) -> NamedTuple

Return the power of each name of kind `T` (`VoltageDomain`, `ClockDomain`, `PowerModelType`
or `Class`) the chip declares, in W, the power on its *Tiles* summed, as a table of one row
a name: a `NamedTuple` of vectors, `domain` the names, as `Symbol`s, in the order of their
codes, and last `nothing`, the *Tiles* of no name of kind `T`, so that the rows sum to the
whole chip's power. A name no *Tile* has is a row of zeros.

- **Of a run or a record**, every *Step* it holds: the columns `dynamic`, `static` and
  `total`, each row a vector over the *Steps*. No *Tiles* × *Steps* matrix is built.
- **Of a [`TilePower`](@ref CalvanaEngine.Power.TilePower)**: the same three columns, each
  row a number, or a vector over the *Steps* where `tp` holds every *Step*.
- **Of `tile_watts`**, the power on every *Tile* in W, a vector or *Tiles* × *Steps*: one
  column, `power`. Only its length is checked.

The table reads as a table where Tables.jl is loaded: `DataFrame(domain_power(run, T))`.
To read a row by name, `DictTable` of TypedTables.jl takes the first column as the key:
`DictTable(domain_power(run, VoltageDomain))[:VDD_CORE].total`.

# Errors

- Throws `ArgumentError` where `record` was filled by a simulator of another model than
  `sim`, or where `catalog` was compiled with another chip than `sim`'s, compared by
  identity.
- Throws `ArgumentError` where `tp` was computed on another chip than `catalog`'s, compared
  by identity.
- Throws `DimensionMismatch` where `tile_watts` does not have a row for each *Tile*.

# Examples
```jldoctest
julia> using CalvanaEngine: domain_power

julia> using CalvanaEngine.Vocabulary: VoltageDomain

julia> study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]);

julia> run = load_run(files...);

julia> simulate!(run, 0.01);

julia> r = domain_power(run, VoltageDomain);

julia> r.domain   # by code, and the Tiles of no voltage domain
3-element Vector{Union{Nothing, Symbol}}:
 :VDD_CORE
 :VDD_MEM
 nothing

julia> round.(last.(r.total); digits=2)   # at the last Step; the air draws nothing
3-element Vector{Float64}:
 11.28
  2.16
  0.0
```
"""
function domain_power(
    catalog::CompiledCatalog, ::Type{T}, tile_watts::AbstractVecOrMat{<:Real}
) where {T<:_DomainKind}
    return _table(:domain, _domain_groups(catalog, T), _checked(catalog, tile_watts))
end

function domain_power(
    catalog::CompiledCatalog, ::Type{T}, tp::TilePower
) where {T<:_DomainKind}
    _check_same_chip(tp.chip, catalog)
    return _table(:domain, _domain_groups(catalog, T), tp)
end

function domain_power(
    record::SimulationRecord, sim::ChipSimulator, catalog::CompiledCatalog, ::Type{T}
) where {T<:_DomainKind}
    _check_record(record, sim)
    _check_same_chip(sim.chip_power.chip, catalog)
    return _table(:domain, _domain_groups(catalog, T), ([record], sim))
end

function domain_power(run::ChipRun, ::Type{T}) where {T<:_DomainKind}
    return _table(:domain, _domain_groups(run.catalog, T), (run.records, run.simulator))
end

"""
    component_power(run::ChipRun) -> NamedTuple
    component_power(record::SimulationRecord, sim::ChipSimulator,
                    catalog::CompiledCatalog) -> NamedTuple
    component_power(catalog::CompiledCatalog, tile_watts) -> NamedTuple

Return the power of each *Class*: [`domain_power`](@ref) of kind `Class`, its forms and its
table.

# Examples

With the `record` of a chip that declares no *Class*, its `sim` and its `catalog`, as in
[`SimulationRecord`](@ref CalvanaEngine.Simulation.SimulationRecord)'s example:

```jldoctest
julia> using CalvanaEngine: component_power

julia> component_power(record, sim, catalog).domain   # every Tile in no Class
1-element Vector{Union{Nothing, Symbol}}:
 nothing
```
"""
component_power(run::ChipRun) = domain_power(run, Class)
function component_power(
    record::SimulationRecord, sim::ChipSimulator, catalog::CompiledCatalog
)
    return domain_power(record, sim, catalog, Class)
end
function component_power(catalog::CompiledCatalog, tile_watts)
    return domain_power(catalog, Class, tile_watts)
end

"""
    node_power(run::ChipRun[, path])
    node_power(record::SimulationRecord, sim::ChipSimulator,
               catalog::CompiledCatalog[, path])
    node_power(catalog::CompiledCatalog[, path], tp::TilePower)
    node_power(catalog::CompiledCatalog[, path], tile_watts::AbstractVecOrMat)

Return the power of the *Node* at `path`, a `String` or a `NodePath`, in W: the power on the
*Tiles* of every *Leaf* it holds, summed. Without `path`, return that of every *Node* some
*Tile* belongs to, as a table of one row a *Node*: a `NamedTuple` of vectors, `node` the
*Paths*, as `String`s, sorted; a *Tile* is counted in its *Leaf* and in every *Node* above
it, so the rows do not sum to the chip's power.

What each form gives is [`domain_power`](@ref)'s: `dynamic`, `static` and `total`, over the
*Steps* of a run or a record, or of `tp`; `power`, of `tile_watts`. With `path`, the row
alone: a `NamedTuple` of the three, or the one power, each a number or a vector over the
*Steps*.

# Errors

- Throws `ArgumentError` where `path` names no *Node* of the chip, the root `/` included,
  and where [`domain_power`](@ref) throws it.
- Throws `DimensionMismatch` where `tile_watts` does not have a row for each *Tile*.

# Examples

With the `record`, `sim` and `catalog` of
[`SimulationRecord`](@ref CalvanaEngine.Simulation.SimulationRecord)'s example, a chip of
one block, `CORE`, on the voltage domain `VDD`:

```jldoctest
julia> using CalvanaEngine: domain_power, node_power

julia> using CalvanaEngine.Vocabulary: VoltageDomain

julia> node_power(record, sim, catalog).node
1-element Vector{String}:
 "/CORE"

julia> core = node_power(record, sim, catalog, "/CORE");   # the row alone

julia> core.total == domain_power(record, sim, catalog, VoltageDomain).total[1]
true
```
"""
function node_power(catalog::CompiledCatalog, tile_watts::AbstractVecOrMat{<:Real})
    return _table(:node, _node_groups(catalog), _checked(catalog, tile_watts))
end

function node_power(catalog::CompiledCatalog, tp::TilePower)
    _check_same_chip(tp.chip, catalog)
    return _table(:node, _node_groups(catalog), tp)
end

function node_power(record::SimulationRecord, sim::ChipSimulator, catalog::CompiledCatalog)
    _check_record(record, sim)
    _check_same_chip(sim.chip_power.chip, catalog)
    return _table(:node, _node_groups(catalog), ([record], sim))
end

function node_power(run::ChipRun)
    return _table(:node, _node_groups(run.catalog), (run.records, run.simulator))
end

function node_power(catalog::CompiledCatalog, path, tile_watts::AbstractVecOrMat{<:Real})
    return only(_parts(_node_group(catalog, path), _checked(catalog, tile_watts)).power)
end

function node_power(catalog::CompiledCatalog, path, tp::TilePower)
    _check_same_chip(tp.chip, catalog)
    return map(only, _parts(_node_group(catalog, path), tp))
end

function node_power(
    record::SimulationRecord, sim::ChipSimulator, catalog::CompiledCatalog, path
)
    _check_record(record, sim)
    _check_same_chip(sim.chip_power.chip, catalog)
    return map(only, _parts(_node_group(catalog, path), ([record], sim)))
end

function node_power(run::ChipRun, path)
    return map(only, _parts(_node_group(run.catalog, path), (run.records, run.simulator)))
end

# --- the groups, and their sums -----------------------------------------------------------

"""
    _domain_groups(catalog::CompiledCatalog, T) -> NamedTuple

Return each name of kind `T` `catalog`'s chip declares, in the order of their codes, and
`nothing` last, with the matrix of groups × *Tiles* whose row `k` is `1` on the *Tiles* of
the `k`th: `(; names, G)`.
"""
function _domain_groups(catalog::CompiledCatalog, ::Type{T}) where {T}
    n = ntiles(catalog.chip)
    declared = declared_symbols(catalog, T)
    rows, columns = Int[], Int[]
    named = falses(n)
    for (k, name) in enumerate(declared)
        found = tiles(catalog, T(name))
        append!(rows, fill(k, length(found)))
        append!(columns, found)
        named[found] .= true
    end
    unnamed = findall(!, named)
    append!(rows, fill(length(declared) + 1, length(unnamed)))
    append!(columns, unnamed)
    names = Union{Symbol,Nothing}[declared; nothing]
    return (; names, G=sparse(rows, columns, 1.0, length(names), n))
end

"""
    _node_groups(catalog::CompiledCatalog) -> NamedTuple

Return the *Path* of every *Node* some *Tile* of `catalog`'s chip belongs to, as a `String`,
sorted, with the matrix of groups × *Tiles* whose row `k` is `1` on the *Tiles* of the
`k`th: `(; names, G)`.
"""
function _node_groups(catalog::CompiledCatalog)
    paths = Set{NodePath}()
    for tile in 1:ntiles(catalog.chip)
        leaf = leafpath(catalog, tile)
        leaf === nothing && continue
        for depth in 1:length(leaf.segments)
            push!(paths, NodePath(leaf.segments[1:depth], true))
        end
    end
    names = sort!([string(p) for p in paths])
    rows, columns = Int[], Int[]
    for (k, name) in enumerate(names)
        found = tiles(catalog, name)
        append!(rows, fill(k, length(found)))
        append!(columns, found)
    end
    return (; names, G=sparse(rows, columns, 1.0, length(names), ntiles(catalog.chip)))
end

"""
    _node_group(catalog::CompiledCatalog, path) -> SparseMatrixCSC

Return the matrix of one row × *Tiles* that is `1` on the *Tiles* of the *Node* at `path`;
throws `ArgumentError`, as [`tiles`](@ref) does, where `path` names no *Node*.
"""
function _node_group(catalog::CompiledCatalog, path)
    found = tiles(catalog, path)
    return sparse(ones(Int, length(found)), found, 1.0, 1, ntiles(catalog.chip))
end

"""
    _table(key::Symbol, groups::NamedTuple, power) -> NamedTuple

Return the table of `groups`' power: the column `key`, the groups' names, then the columns
[`_parts`](@ref) gives.
"""
function _table(key::Symbol, groups::NamedTuple, power)
    return merge(NamedTuple{(key,)}((groups.names,)), _parts(groups.G, power))
end

"""
    _parts(G::SparseMatrixCSC, power) -> NamedTuple

Return each group's power, `G` times the power on every *Tile*, row by row: of a plain
vector or matrix, `(; power)`; of a `TilePower`, or of records read with their simulator,
given as `(records, sim)`, `(; dynamic, static, total)`. Each row is a number, or a vector
over the *Steps*.
"""
_parts(G::SparseMatrixCSC, x::AbstractVecOrMat) = (; power=_rows(G * x))
function _parts(G::SparseMatrixCSC, tp::TilePower)
    return (;
        dynamic=_rows(G * tp.dynamic),
        static=_rows(G * tp.static),
        total=_rows(G * tp.total),
    )
end
function _parts(G::SparseMatrixCSC, (records, sim)::Tuple{AbstractVector,ChipSimulator})
    # The groups folded into the maps: groups × Channels, so that a record's Channels sum
    # straight into the groups.
    GD, GS = G * dynamic_map(sim.chip_power), G * static_map(sim.chip_power)
    dynamic = reduce(
        hcat,
        [(GD * dynamic_power_per_event(r))[:, event_per_step(r)] for r in records];
        init=zeros(size(G, 1), 0),
    )
    static = reduce(
        hcat, [GS * static_power_per_step(r) for r in records]; init=zeros(size(G, 1), 0)
    )
    return (; dynamic=_rows(dynamic), static=_rows(static), total=_rows(dynamic + static))
end

"""
    _rows(M::AbstractVecOrMat) -> Vector

Return the rows of `M`: its entries, for a vector, or each row as a vector of its own.
"""
_rows(M::AbstractVector) = Vector{Float64}(M)
_rows(M::AbstractMatrix) = [M[k, :] for k in axes(M, 1)]

"""
    _checked(catalog::CompiledCatalog, tile_watts::AbstractVecOrMat) -> tile_watts

Throw `DimensionMismatch` unless `tile_watts` has a row for each *Tile* of `catalog`'s
chip.
"""
function _checked(catalog::CompiledCatalog, tile_watts::AbstractVecOrMat)
    n = ntiles(catalog.chip)
    size(tile_watts, 1) == n || throw(
        DimensionMismatch(
            "the power has $(size(tile_watts, 1)) rows; the chip has $(n) Tiles, one " *
            "row each",
        ),
    )
    return tile_watts
end

"""
    _check_same_chip(chip::CompiledChip, catalog::CompiledCatalog) -> Nothing

Throw `ArgumentError` unless `catalog` was compiled with `chip`, compared by identity.
"""
function _check_same_chip(chip::CompiledChip, catalog::CompiledCatalog)
    catalog.chip === chip || throw(
        ArgumentError(
            "the catalog was compiled with another chip than the power's: give the " *
            "catalog compiled with it",
        ),
    )
    return nothing
end

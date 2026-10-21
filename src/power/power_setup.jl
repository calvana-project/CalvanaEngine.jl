# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    power(chip::CompiledChip, catalog::CompiledCatalog; activities=[], models=power_models())
        -> ChipPower

Set up `chip`'s power, once, for the step functions [`dynamic_power!`](@ref) and
[`static_power!`](@ref) to evaluate at every step, and return it as a [`ChipPower`](@ref).
`catalog` is the one [`compile`](@ref CalvanaEngine.Compile.compile) returned with `chip`.

- **`activities`** lists each *Activity* as its name and the *Nodes* it drives, by *Path*:
  `[:COMPUTE => ["/S0/C0/CORE_0", "/S0/C0/CORE_1"], …]`. An interior *Node* stands for all
  its *Leaves*. The order is that of the trace's rows.
- **`models`** holds a [`PowerModel`](@ref) for each name the chip document gives in
  `power_model:`; left out, the models [`power_models`](@ref) ships.

The *Channels*:

- **A powered *Tile*** is one whose *Leaf* has a power model; a *Tile* with no *Leaf*, such as
  a heatsink's, has no *Channel*.
- **A dynamic *Channel*** stands for every powered *Tile* driven by one *Activity* with one
  voltage domain, one clock domain and one power model. **A static *Channel*** stands for one
  powered *Tile*, those held at a fixed temperature included, since their power is reported.
- **Each model's *Channels* are consecutive**, the models in the order of their codes.

Each model is built for its *Channels* by [`instantiate`](@ref): a static model is given the
*Area* of each *Channel*'s *Leaf*, in m².

# Errors

Throws what [`align`](@ref CalvanaEngine.Compile.Catalog.align) throws where `models` has no
model for a name some *Tile* has, and what
[`tiles`](@ref CalvanaEngine.Compile.Catalog.tiles) throws for a *Path* that names no *Node*.
Throws `ArgumentError` where two *Activities* share a name, since each names one row of the
trace, and where an *Activity* drives a *Leaf* with no power model, naming both.

Logs a warning, and carries on, for:

- powered *Leaves* with no voltage domain, whose power is computed at `0` V;
- driven *Leaves* with no clock domain, whose dynamic power is computed at `0` Hz;
- powered *Leaves* no *Activity* drives, whose model has a dynamic part other than
  [`NoDynamic`](@ref): they draw no dynamic power.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: power, dynamic_power!, static_power!, trace_fields

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree:
         - block: CORE
           voltage_domain: VDD
           clock_domain: CLK
           power_model: default
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile(description, floorplan);

julia> chip_power = power(chip, catalog; activities=[:COMPUTE => ["/CORE"]])
ChipPower: 1 dynamic and 4 static Channels, 1 power model

julia> trace_fields(chip_power)
3-element Vector{Symbol}:
 :ceq
 :coff
 :pact

julia> dynamic_power!(chip_power, [0.8], [2e9], [1e-9 0.0 0.0])    # the whole core, in W
1-element Vector{Float64}:
 1.2800000000000002
```
"""
function power(
    chip::CompiledChip,
    catalog::CompiledCatalog;
    activities::AbstractVector{<:Pair{Symbol}}=Pair{Symbol,Vector{String}}[],
    models::AbstractDict{Symbol,<:PowerModel}=power_models(),
)
    model_code = codes(chip, PowerModelType)
    voltage = codes(chip, VoltageDomain)
    clock = codes(chip, ClockDomain)
    weights = power_weights(chip)
    N = ntiles(chip)
    leaves = [leafpath(catalog, tile) for tile in 1:N]
    powered = [leaves[tile] !== nothing && !iszero(model_code[tile]) for tile in 1:N]
    _refuse_repeated(activities)
    driven = [_driven(catalog, paths) for (_, paths) in activities]
    _refuse_unpowered(activities, driven, leaves, powered)
    library = align(catalog, PowerModelType, models)

    # The dynamic Channels: one per (model, Activity, voltage domain, clock domain), sorted in
    # that order, so that each model's Channels are consecutive.
    pairs = [
        (tile, i) for (i, tiles) in enumerate(driven) for tile in tiles if powered[tile]
    ]
    key(tile, i) = (Int(model_code[tile]), i, Int(voltage[tile]), Int(clock[tile]))
    channel_keys = sort!(unique(key(tile, i) for (tile, i) in pairs))
    channel = Dict(k => j for (j, k) in enumerate(channel_keys))
    dynamic_map = sparse(
        first.(pairs),
        [channel[key(tile, i)] for (tile, i) in pairs],
        weights[first.(pairs)],
        N,
        length(channel_keys),
    )

    # The static Channels: one per powered Tile, by model, then by Tile.
    static_tiles = sort!(findall(powered); by=t -> (model_code[t], t))
    static_map = sparse(
        static_tiles,
        eachindex(static_tiles),
        weights[static_tiles],
        N,
        length(static_tiles),
    )

    used = sort!(unique(Int.(model_code[static_tiles])))
    dynamic_ranges = [_range(k -> first(k) == code, channel_keys) for code in used]
    static_ranges = [_range(t -> model_code[t] == code, static_tiles) for code in used]
    _warn(chip, leaves, powered, voltage, clock, driven, library)

    leaf_area = _leaf_areas(chip, leaves)
    built = Tuple(
        PowerModel(
            instantiate(library[code].dynamic, (;)),
            instantiate(
                library[code].static,
                (; area=[leaf_area[leaves[t]] for t in static_tiles[range]]),
            ),
        ) for (code, range) in zip(used, static_ranges)
    )
    fields = Symbol[]
    for model in built, field in trace_fields(model.dynamic)
        field in fields || push!(fields, field)
    end
    column = Dict(field => c for (c, field) in enumerate(fields))
    columns = [
        Int[column[field] for field in trace_fields(model.dynamic)] for model in built
    ]

    K, S = length(channel_keys), length(static_tiles)
    with_voltage = [k for k in 1:K if !iszero(channel_keys[k][3])]
    with_clock = [k for k in 1:K if !iszero(channel_keys[k][4])]
    static_with_voltage = [k for k in 1:S if !iszero(voltage[static_tiles[k]])]
    return ChipPower(
        built,
        dynamic_ranges,
        static_ranges,
        dynamic_map,
        static_map,
        fields,
        Int[k[2] for k in channel_keys],
        columns,
        _Gather(with_voltage, Int[channel_keys[k][3] for k in with_voltage]),
        _Gather(with_clock, Int[channel_keys[k][4] for k in with_clock]),
        _Gather(
            static_with_voltage, Int[voltage[static_tiles[k]] for k in static_with_voltage]
        ),
        static_tiles,
        zeros(K),
        zeros(K),
        zeros(K),
        zeros(K, maximum(length, columns; init=0)),
        zeros(S),
        zeros(S),
        zeros(S),
    )
end

"""
    _refuse_repeated(activities) -> Nothing

Throw `ArgumentError` where two of `activities` share a name, naming each such name once.
"""
function _refuse_repeated(activities)
    # One pass with a set of the names seen, where counting each name would be quadratic.
    seen, found = Set{Symbol}(), Set{Symbol}()
    for (name, _) in activities
        name in seen ? push!(found, name) : push!(seen, name)
    end
    repeated = sort!(collect(found))
    isempty(repeated) && return nothing
    return throw(
        ArgumentError(
            "the Activities " *
            join(("`:$(name)`" for name in repeated), ", ") *
            " are listed more than once; each names one row of the trace, so list each " *
            "once, with every Node it drives",
        ),
    )
end

"""
    _driven(catalog::CompiledCatalog, paths) -> Vector{Int}

Return the *Tiles* of the *Nodes* at `paths`, each once, in order: those of every *Leaf*
below an interior *Node*.
"""
function _driven(catalog::CompiledCatalog, paths)
    found = Int[]
    for path in paths
        append!(found, tiles(catalog, path))
    end
    return unique!(sort!(found))
end

"""
    _range(belongs, items) -> UnitRange{Int}

Return the positions of the `items` for which `belongs` holds, which are consecutive; an
empty range where none does.
"""
function _range(belongs, items)
    found = findall(belongs, items)
    return isempty(found) ? (1:0) : (first(found):last(found))
end

"""
    _leaf_areas(chip::CompiledChip, leaves) -> Dict{NodePath,Float64}

Return the *Area* of each *Leaf*, in m²: the *Areas* of its *Tiles* on every *Layer*.
"""
function _leaf_areas(chip::CompiledChip, leaves)
    square = metres_per_unit(chip)^2
    found = Dict{NodePath,Float64}()
    for (tile, leaf) in enumerate(leaves)
        leaf === nothing && continue
        found[leaf] = get(found, leaf, 0.0) + area(region(chip, tile)) * square
    end
    return found
end

"""
    _listing(paths) -> String

Return `paths` as a list for a message, each once and sorted, the first five and a count of
the rest where there are more.
"""
function _listing(paths)
    names = sort!(unique(string.(paths)))
    shown = join(("`$(name)`" for name in first(names, 5)), ", ")
    return length(names) <= 5 ? shown : shown * " and $(length(names) - 5) more"
end

"""
    _refuse_unpowered(activities, driven, leaves, powered) -> Nothing

Throw `ArgumentError` where an *Activity* drives a *Leaf* with no power model, naming each
such *Activity* and its *Leaves*.
"""
function _refuse_unpowered(activities, driven, leaves, powered)
    problems = String[]
    for ((name, _), tiles) in zip(activities, driven)
        unpowered = [leaves[t] for t in tiles if !powered[t] && leaves[t] !== nothing]
        isempty(unpowered) && continue
        push!(problems, "the Activity `:$(name)` drives $(_listing(unpowered))")
    end
    isempty(problems) && return nothing
    return throw(
        ArgumentError(
            join(problems, "; ") *
            ", which have no power model; give each one with `power_model:`, or drive " *
            "only Leaves that have one",
        ),
    )
end

"""
    _warn(chip, leaves, powered, voltage, clock, driven, library) -> Nothing

Log a warning for each kind of *Leaf* whose power is computed from something missing: no
voltage domain, no clock domain where an *Activity* drives it, or a dynamic model and no
*Activity* driving it.
"""
function _warn(chip, leaves, powered, voltage, clock, driven, library)
    is_driven = falses(ntiles(chip))
    for tiles in driven
        is_driven[tiles] .= true
    end
    no_voltage = [leaves[t] for t in eachindex(leaves) if powered[t] && iszero(voltage[t])]
    isempty(no_voltage) || @warn "$(_listing(no_voltage)) have no voltage domain; their " *
        "power is computed at 0 V"
    no_clock = [
        leaves[t] for
        t in eachindex(leaves) if powered[t] && is_driven[t] && iszero(clock[t])
    ]
    isempty(no_clock) ||
        @warn "$(_listing(no_clock)) have no clock domain; their dynamic " *
            "power is computed at 0 Hz"
    idle = [
        leaves[t] for t in eachindex(leaves) if powered[t] &&
            !is_driven[t] &&
            !(library[codes(chip, PowerModelType)[t]].dynamic isa NoDynamic)
    ]
    isempty(idle) ||
        @warn "$(_listing(idle)) have a dynamic power model, but no Activity " *
            "drives them; they draw no dynamic power"
    return nothing
end

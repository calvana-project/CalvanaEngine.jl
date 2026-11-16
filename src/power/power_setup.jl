# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    power(chip::CompiledChip, models::AbstractVector; activities=[]) -> ChipPower

Set up `chip`'s power, once, for the step functions [`dynamic_power!`](@ref) and
[`static_power!`](@ref) to evaluate at every step, and return it as a [`ChipPower`](@ref).
Everything is passed as numbers: names are turned into them beforehand, through the catalog
[`compile`](@ref CalvanaEngine.Compile.compile) returned with `chip`.

- **`models`** holds the [`PowerModel`](@ref) of each power-model code, as
  [`align`](@ref CalvanaEngine.Compile.Catalog.align)`(catalog, PowerModelType, library)`
  returns them for `chip`, from a library such as [`power_models`](@ref)`()`.
- **`activities`** lists each *Activity* as its name and the *Tiles* it drives, by number:
  `[:COMPUTE => tiles(catalog, "/S0/C0"), …]`, with
  [`tiles`](@ref CalvanaEngine.Compile.Catalog.tiles). The order numbers the *Activities* in
  [`dynamic_channels`](@ref).

The *Channels*:

- **A powered *Tile*** is one whose *Leaf* has a power model; a *Tile* with no *Leaf*, such as
  a heatsink's, has no *Channel*.
- **A dynamic *Channel*** stands for every powered *Tile* driven by one *Activity* with one
  voltage domain, one clock domain and one power model. A *Tile* whose model's dynamic part is
  [`NoDynamic`](@ref) has none, driven or not. **A static *Channel*** stands for one
  powered *Tile*, those held at a fixed temperature included, since their power is reported.
  A *Tile* whose model's static part is [`NoStatic`](@ref) has none.
- **A *Tile* with no *Channel* of a kind** reads `0` of that kind of power through its map.
- **Each model's *Channels* are consecutive**, the models in the order of their codes.

Each model is built for its *Channels* by [`instantiate`](@ref): a static model is given the
*Area* of each *Channel*'s *Leaf*, in m².

# Errors

Throws `ArgumentError`:

- where `models` was aligned for another compiled chip, whose codes may differ;
- where two *Activities* share a name, since each names one stream of values;
- where an *Activity* drives *Tiles* with no power model, naming the *Activity* and the
  *Tiles*.

A number that is no *Tile* of `chip` throws `BoundsError`.

Logs a warning, and carries on, naming the *Tiles*, for driven *Tiles* with no clock domain,
whose dynamic power is computed at `0` Hz, and for powered *Tiles* no *Activity* drives
whose model has a dynamic part other than [`NoDynamic`](@ref): they draw no dynamic power. A
*Leaf* with a power model and no voltage domain is warned about by `compile`, by name.

# Examples
```jldoctest
julia> using CalvanaEngine.Power:
           CMOSActivity, dynamic_channels, dynamic_power!, power, power_models

julia> using CalvanaEngine.Vocabulary: PowerModelType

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

julia> power_models_by_code = align(catalog, PowerModelType, power_models());

julia> activities = [:COMPUTE => tiles(catalog, "/CORE")];

julia> chip_power = power(chip, power_models_by_code; activities)
ChipPower: 1 dynamic and 4 static Channels, 1 power model

julia> dynamic_channels(chip_power)
(activity = [1], voltage = [1], clock = [1], model = [1])

julia> values = ([CMOSActivity(1e-9, 0.0, 0.0)],);    # the one model's one Channel

julia> dynamic_power!(chip_power, [0.8], [2e9], values)    # the whole core, in W
1-element Vector{Float64}:
 1.2800000000000002
```
"""
function power(
    chip::CompiledChip,
    models::AbstractVector;
    activities::AbstractVector{<:Pair{Symbol,<:AbstractVector{<:Integer}}}=Pair{
        Symbol,Vector{Int}
    }[],
)
    _refuse_other_chip(chip, models)
    _refuse_repeated(activities)
    model_code = codes(chip, PowerModelType)
    voltage = codes(chip, VoltageDomain)
    clock = codes(chip, ClockDomain)
    weights = power_weights(chip)
    N = ntiles(chip)
    # A Tile takes its power-model code from its Leaf, so a code is a Leaf with a model.
    powered = [!iszero(model_code[tile]) for tile in 1:N]
    driven = [unique!(sort!(collect(Int, tiles))) for (_, tiles) in activities]
    _refuse_unpowered(activities, driven, powered)

    # The dynamic Channels: one per (model, Activity, voltage domain, clock domain), sorted in
    # that order, so that each model's Channels are consecutive. A Tile whose model draws no
    # dynamic power has none, driven or not: there is nothing for an Activity to give it.
    pairs = [
        (tile, i) for (i, tiles) in enumerate(driven) for
        tile in tiles if !(models[model_code[tile]].dynamic isa NoDynamic)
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

    # The static Channels: one per powered Tile, by model, then by Tile. A Tile whose model
    # draws no static power has none, as for the dynamic Channels: its row of the map is
    # empty, which reads as 0.
    static_tiles = sort!(
        [t for t in findall(powered) if !(models[model_code[t]].static isa NoStatic)];
        by=t -> (model_code[t], t),
    )
    S = length(static_tiles)
    static_map = sparse(static_tiles, 1:S, weights[static_tiles], N, S)

    # Every model a Tile names, those with Channels of one kind only included.
    used = sort!(unique(Int.(model_code[powered])))
    dynamic_ranges = [_range(k -> first(k) == code, channel_keys) for code in used]
    static_ranges = [_range(t -> model_code[t] == code, static_tiles) for code in used]
    _warn(chip, powered, driven, models)

    # A Tile's weight is its Area over its Leaf's, so its Leaf's Area is its own over its weight.
    square = metres_per_unit(chip)^2
    leaf_area(t) = area(region(chip, t)) * square / weights[t]
    built = Tuple(
        PowerModel(
            instantiate(models[code].dynamic, (;)),
            instantiate(models[code].static, (; area=leaf_area.(static_tiles[range]))),
        ) for (code, range) in zip(used, static_ranges)
    )
    position = Dict(code => j for (j, code) in enumerate(used))
    dynamic_channels = (
        activity=Int[k[2] for k in channel_keys],
        voltage=Int[k[3] for k in channel_keys],
        clock=Int[k[4] for k in channel_keys],
        model=Int[position[k[1]] for k in channel_keys],
    )

    K = length(channel_keys)
    with_voltage = [k for k in 1:K if !iszero(channel_keys[k][3])]
    with_clock = [k for k in 1:K if !iszero(channel_keys[k][4])]
    static_with_voltage = [k for k in 1:S if !iszero(voltage[static_tiles[k]])]
    return ChipPower(
        built,
        dynamic_ranges,
        static_ranges,
        dynamic_map,
        static_map,
        Symbol[name for (name, _) in activities],
        dynamic_channels,
        _Gather(with_voltage, Int[channel_keys[k][3] for k in with_voltage]),
        _Gather(with_clock, Int[channel_keys[k][4] for k in with_clock]),
        _Gather(
            static_with_voltage, Int[voltage[static_tiles[k]] for k in static_with_voltage]
        ),
        static_tiles,
        zeros(K),
        zeros(K),
        zeros(K),
        zeros(S),
        zeros(S),
        zeros(S),
    )
end

"""
    _refuse_other_chip(chip::CompiledChip, models::AbstractVector) -> Nothing

Throw `ArgumentError` where `models` was aligned for a compiled chip other than `chip`, or
holds no chip to tell.
"""
function _refuse_other_chip(chip::CompiledChip, models::AbstractVector)
    # Identity, not equality: only the very chip the models were aligned with is known to
    # number its power models as they assume.
    hasproperty(models, :chip) && models.chip === chip && return nothing
    return throw(
        ArgumentError(
            "the models were not aligned for this chip; align them with the catalog compiled " *
            "with it: `align(catalog, PowerModelType, library)`",
        ),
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
            " are listed more than once; each names one stream of values, so list each " *
            "once, with every Tile it drives",
        ),
    )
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
    _listing(tiles::Vector{Int}) -> String

Return `tiles` as a list of *Tile* numbers for a message, the first five and a count of the
rest where there are more.
"""
function _listing(tiles::Vector{Int})
    shown = join(first(tiles, 5), ", ")
    return length(tiles) <= 5 ? shown : shown * " and $(length(tiles) - 5) more"
end

"""
    _refuse_unpowered(activities, driven::Vector{Vector{Int}}, powered::Vector{Bool})
        -> Nothing

Throw `ArgumentError` where an *Activity* drives *Tiles* with no power model, naming each such
*Activity* and its *Tiles*.
"""
function _refuse_unpowered(activities, driven::Vector{Vector{Int}}, powered::Vector{Bool})
    problems = String[]
    for ((name, _), tiles) in zip(activities, driven)
        unpowered = [t for t in tiles if !powered[t]]
        isempty(unpowered) && continue
        push!(problems, "the Activity `:$(name)` drives Tiles $(_listing(unpowered))")
    end
    isempty(problems) && return nothing
    return throw(
        ArgumentError(
            join(problems, "; ") *
            ", which have no power model; drive only the Tiles of Leaves that have one",
        ),
    )
end

"""
    _warn(chip::CompiledChip, powered::Vector{Bool}, driven::Vector{Vector{Int}}, models)
        -> Nothing

Log a warning, naming the *Tiles*, for driven *Tiles* with no clock domain, and for powered
*Tiles* no *Activity* drives whose model has a dynamic part other than `NoDynamic`.
"""
function _warn(
    chip::CompiledChip, powered::Vector{Bool}, driven::Vector{Vector{Int}}, models
)
    # These two depend on the Activities, which are given here, so they are reported here,
    # by Tile number; what depends on the description alone is reported by compile, by name.
    is_driven = falses(ntiles(chip))
    for tiles in driven
        is_driven[tiles] .= true
    end
    clock, model_code = codes(chip, ClockDomain), codes(chip, PowerModelType)
    no_clock = [t for t in eachindex(clock) if is_driven[t] && iszero(clock[t])]
    isempty(no_clock) || @warn "Tiles $(_listing(no_clock)) are driven but have no clock " *
        "domain; their dynamic power is computed at 0 Hz"
    idle = [
        t for t in eachindex(powered) if
        powered[t] && !is_driven[t] && !(models[model_code[t]].dynamic isa NoDynamic)
    ]
    isempty(idle) || @warn "Tiles $(_listing(idle)) have a dynamic power model, but no " *
        "Activity drives them; they draw no dynamic power"
    return nothing
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    build_power(chip::CompiledChip, models::AbstractVector) -> ChipPower

Set up `chip`'s power, once, for the step functions [`dynamic_power!`](@ref) and
[`static_power!`](@ref) to evaluate at every step, and return it as a [`ChipPower`](@ref).
Everything is passed as numbers: names are turned into them beforehand, through the catalog
[`compile_chip`](@ref CalvanaEngine.Compile.compile_chip) returned with `chip`.

`models` holds the [`PowerModel`](@ref) of each power-model code, as
[`align_power_models`](@ref CalvanaEngine.Compile.Catalog.align_power_models)`(catalog, library)`
returns them for `chip`, from a library such as [`power_model_library`](@ref)`()`. The *Activities*
are the chip's: those its *Leaves* run, as the chip document gives them.

The *Channels*:

- **A dynamic *Channel*** is one of the chip's *Drives*
  ([`drives`](@ref CalvanaEngine.Compile.drives)) whose power model has a dynamic part other
  than [`NoDynamic`](@ref): the *Tiles* one *Activity* drives within one voltage domain, one
  clock domain and one power model. **A static *Channel*** stands for one *Tile* with a
  power model, those held at a fixed temperature included, since their power is reported. A
  *Tile* whose model's static part is [`NoStatic`](@ref) has none.
- **A *Tile* with no *Channel* of a kind** reads `0` of that kind of power through its map;
  a *Tile* with no *Leaf*, such as a heatsink's, has none of either.
- **Each model's *Channels* are consecutive**, the models in the order of their codes.

Each model is built for its *Channels* by [`instantiate`](@ref): a static model is given the
*Area* of each *Channel*'s *Leaf*, in m².

Throws `ArgumentError` where `models` was aligned for another compiled chip, whose codes may
differ.

Logs a warning, and carries on, naming the *Tiles*, for *Tiles* that run no *Activity* and
whose model has a dynamic part other than [`NoDynamic`](@ref): they draw no dynamic power.

# Examples
```jldoctest
julia> using CalvanaEngine.Power:
           CMOSActivity, dynamic_channels, dynamic_power!, build_power, power_model_library

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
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
           activity: COMPUTE
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> chip_power = build_power(chip, align_power_models(catalog, power_model_library()))
ChipPower: 1 dynamic and 4 static Channels, 1 power model

julia> dynamic_channels(chip_power)
(activity = [1], voltage = [1], clock = [1], model = [1])

julia> values = ([CMOSActivity(1e-9, 0.0, 0.0)],);    # the one model's one Channel

julia> dynamic_power!(chip_power, [0.8], [2e9], values)    # the whole core, in W
1-element Vector{Float64}:
 1.2800000000000002
```
"""
function build_power(chip::CompiledChip, models::AbstractVector)
    # `models` has no default, such as the engine's library: a default would have to be
    # aligned for this chip, which turns names into codes, and a stage after compile takes
    # numbers only; the names are turned into numbers before the call, on the catalog's side,
    # by `align`. So the engine's models arrive as `load_setup` gives them, aligned.
    _refuse_other_chip(chip, models)
    model_code = codes(chip, PowerModelType)
    voltage = codes(chip, VoltageDomain)
    weights = power_weights(chip)
    N = ntiles(chip)
    used = used_codes(chip, PowerModelType)

    # The dynamic Channels are the chip's Drives whose model draws dynamic power, in the
    # Drives' order, so each model's Channels are consecutive; each Tile takes its weight.
    kept = _dynamic_drives(chip, models)
    channels = _channels(chip, used, kept)
    tiles, columns, _ = findnz(drive_map(chip)[:, kept])
    dynamic_map = sparse(tiles, columns, weights[tiles], N, length(kept))

    # The static Channels: one per Tile with a power model, by model, then by Tile. A Tile
    # whose model draws no static power has none: its row of the map is empty, which reads
    # as 0.
    static_tiles = sort!(
        Int[
            t for t in 1:N if
            !iszero(model_code[t]) && !(models[model_code[t]].static isa NoStatic)
        ];
        by=t -> (model_code[t], t),
    )
    S = length(static_tiles)
    static_map = sparse(static_tiles, 1:S, weights[static_tiles], N, S)

    # Every model a Tile names, those with Channels of one kind only included.
    dynamic_ranges = [_range(==(j), channels.model) for j in eachindex(used)]
    static_ranges = [_range(t -> model_code[t] == code, static_tiles) for code in used]
    _warn(chip, models)

    # A Tile's weight is its Area over its Leaf's, so its Leaf's Area is its own over its weight.
    square = metres_per_unit(chip)^2
    leaf_area(t) = area(region(chip, t)) * square / weights[t]
    built = Tuple(
        PowerModel(
            instantiate(models[code].dynamic, (;)),
            instantiate(models[code].static, (; area=leaf_area.(static_tiles[range]))),
        ) for (code, range) in zip(used, static_ranges)
    )

    K = length(kept)
    return ChipPower(
        built,
        dynamic_ranges,
        static_ranges,
        dynamic_map,
        static_map,
        channels,
        Int[voltage[t] for t in static_tiles],
        static_tiles,
        zeros(K),
        zeros(K),
        zeros(K),
        zeros(S),
        zeros(S),
        zeros(S),
        chip,
    )
end

"""
    dynamic_channels(chip::CompiledChip, models::AbstractVector) ->
    @NamedTuple{activity::Vector{Int},voltage::Vector{Int},clock::Vector{Int},model::Vector{Int}}

Return the dynamic *Channels* [`build_power`](@ref)`(chip, models)` sets up, as `dynamic_channels`
returns them from the [`ChipPower`](@ref) it makes, without making it: what a stage that
feeds `build_power`'s *Channels*, such as the workload's, lays its values out by. `models` is as
`build_power` takes it.

Throws `ArgumentError` where `models` was aligned for another compiled chip.
"""
function dynamic_channels(chip::CompiledChip, models::AbstractVector)
    _refuse_other_chip(chip, models)
    return _channels(chip, used_codes(chip, PowerModelType), _dynamic_drives(chip, models))
end

"""
    _dynamic_drives(chip::CompiledChip, models::AbstractVector) -> Vector{Int}

Return the *Drives* of `chip` whose power model, in `models`, has a dynamic part other than
`NoDynamic`: the dynamic *Channels*, in order.
"""
function _dynamic_drives(chip::CompiledChip, models::AbstractVector)
    # Typed: where the compiler proves the filter false for every model, an untyped
    # comprehension would be a `Vector{Union{}}`.
    return Int[
        d for (d, code) in enumerate(drives(chip).power_model) if
        !(models[code].dynamic isa NoDynamic)
    ]
end

"""
    _channels(chip::CompiledChip, used::AbstractVector{<:Integer}, kept::Vector{Int}) ->
    @NamedTuple{activity::Vector{Int},voltage::Vector{Int},clock::Vector{Int},model::Vector{Int}}

Return the codes of the *Drives* `kept`, each a dynamic *Channel*, with the position of its
power model's code in `used`, the power-model codes some *Tile* has.
"""
function _channels(chip::CompiledChip, used::AbstractVector{<:Integer}, kept::Vector{Int})
    (; activity, voltage, clock, power_model) = drives(chip)
    position = Dict(code => j for (j, code) in enumerate(used))
    return (;
        activity=Vector{Int}(activity[kept]),
        voltage=Vector{Int}(voltage[kept]),
        clock=Vector{Int}(clock[kept]),
        model=Int[position[code] for code in power_model[kept]],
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
            "with it: `align_power_models(catalog, library)`",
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
    _warn(chip::CompiledChip, models::AbstractVector) -> Nothing

Log a warning, naming the *Tiles*, for *Tiles* that run no *Activity* and whose model has a
dynamic part other than `NoDynamic`.
"""
function _warn(chip::CompiledChip, models::AbstractVector)
    # This depends on the models, which are given here, so it is reported here, by Tile
    # number; what depends on the description alone is reported by compile, by name.
    driven = falses(ntiles(chip))
    driven[rowvals(activity_map(chip))] .= true
    model_code = codes(chip, PowerModelType)
    idle = [
        t for t in eachindex(driven) if !driven[t] &&
            !iszero(model_code[t]) &&
            !(models[model_code[t]].dynamic isa NoDynamic)
    ]
    isempty(idle) || @warn "Tiles $(_listing(idle)) have a dynamic power model, but no " *
        "Activity drives them; they draw no dynamic power"
    return nothing
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile:
    codes, compile_chip, drives, nstates, ntiles, power_weights, region
using CalvanaEngine.Catalog: align, tiles
using CalvanaEngine.Geometry: area
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Power:
    AbstractActivity,
    AbstractDynamicModel,
    ChipPower,
    CMOSActivity,
    CMOSDynamic,
    ExponentialStaticLaw,
    NoActivity,
    NoDynamic,
    NoStatic,
    PowerModel,
    activity_type,
    add_power_model!,
    dynamic_channels,
    dynamic_map,
    dynamic_power!,
    models,
    build_power,
    power_model_library,
    static_map,
    static_power!,
    static_voltage!
using Random: Xoshiro
using Test

# Three cores on a die, CORE_0 cut in four, CORE_2 on its own voltage domain; a heatsink of
# no Leaf; and a board drawn over the whole ambient, a Leaf held at a fixed temperature,
# whose memory model draws no dynamic power. The Activities, coded in sorted order: COMPUTE
# 1, IO 2, MEMORY 3, STORE 4; core 1 and 2 run on one operating point, core 3 on another,
# and the board runs STORE, which its model reads nothing of.
const _POWER_CHIP = """
    vocabulary:
      voltage_domains: [VA, VB]
      clock_domains: [CLK]
      power_models: [cmos, dram]
      activities: [COMPUTE, IO, MEMORY, STORE]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      copper: {conductivity: 400, density: 8960, specific_heat: 385}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: SINK, material: copper, thickness: 5, on: DIE}
      - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
    tree:
      - socket: S0
        contains:
          - block: CORE_0
            voltage_domain: VA
            clock_domain: CLK
            power_model: cmos
            activity: [COMPUTE, IO, MEMORY]
          - block: CORE_1
            voltage_domain: VA
            clock_domain: CLK
            power_model: cmos
            activity: [COMPUTE, MEMORY]
          - block: CORE_2
            voltage_domain: VB
            clock_domain: CLK
            power_model: cmos
            activity: COMPUTE
          - block: BOARD
            voltage_domain: VA
            clock_domain: CLK
            power_model: dram
            activity: STORE
    """

const _POWER_FLOORPLAN = """
    floorplan:
      - layer: AMBIENT
        extent: [0, 0, 20, 4]
        contains: [{path: /S0/BOARD, footprint: [0, 0, 20, 4]}]
      - {layer: SINK, extent: [0, 0, 20, 4]}
      - layer: DIE
        extent: [0, 0, 20, 4]
        contains:
          - {path: /S0/CORE_0, footprint: [0, 0, 4, 4], subdivision: grid_2x2}
          - {path: /S0/CORE_1, footprint: [4, 0, 8, 4]}
          - {path: /S0/CORE_2, footprint: [8, 0, 12, 4]}
    """

# The Leaves each Activity drawing dynamic power runs on, in code order, for checking by
# hand.
const _ACTIVITY_PATHS = [
    :COMPUTE => ["/S0/CORE_0", "/S0/CORE_1", "/S0/CORE_2"],
    :IO => ["/S0/CORE_0"],
    :MEMORY => ["/S0/CORE_0", "/S0/CORE_1"],
]

"""The leakage model with one `icc` and the constants the power tests share."""
function _test_leakage(icc)
    return ExponentialStaticLaw(;
        icc, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0
    )
end

"""The chip of the power tests, compiled from `document` and `plan`."""
function _power_compile(document=_POWER_CHIP, plan=_POWER_FLOORPLAN)
    return compile_chip(parse_config(document), parse_floorplan(plan))
end

"""The *Activity* values of a dynamic model reading one capacitance, named as `CMOSActivity`'s."""
struct _CeqActivity <: AbstractActivity
    "The capacitance switched per clock cycle, in F."
    ceq::Float64
end

"""A dynamic model of switching alone, `V² F C_eq`, reading `_CeqActivity`."""
struct _CeqOnly <: AbstractDynamicModel end

CalvanaEngine.Power.activity_type(::_CeqOnly) = _CeqActivity

function CalvanaEngine.Power.dynamic_power!(
    p, ::_CeqOnly, V, F, a::AbstractVector{_CeqActivity}
)
    for k in eachindex(p, V, F, a)
        p[k] = V[k]^2 * F[k] * a[k].ceq
    end
    return p
end

"""
Each model's dynamic *Channel* values for `chip_power`, from `X`, one row per *Activity*
holding `C_eq`, `C_off` and `P_act`: each *Channel* takes its *Activity*'s row, in the type its
model reads.
"""
function _values(chip_power, X)
    (; activity, model) = dynamic_channels(chip_power)
    function of(j, power_model)
        T = activity_type(power_model.dynamic)
        rows = [X[activity[k], :] for k in eachindex(model) if model[k] == j]
        T === CMOSActivity && return [CMOSActivity(row...) for row in rows]
        T === _CeqActivity && return [_CeqActivity(first(row)) for row in rows]
        return fill(NoActivity(), length(rows))
    end
    return Tuple(of(j, m) for (j, m) in enumerate(models(chip_power)))
end

@testset "power" begin
    (; chip, catalog) = _power_compile()
    library = Dict(
        :cmos => PowerModel(CMOSDynamic(), _test_leakage(2e4)),
        :dram => PowerModel(NoDynamic(), _test_leakage(5e3)),
    )
    power_models_by_code = align(catalog, PowerModelType, library)
    chip_power = build_power(chip, power_models_by_code)
    N = ntiles(chip)
    V = [something(v) for v in align(catalog, VoltageDomain, Dict(:VA => 0.8, :VB => 0.9))]
    F = [something(f) for f in align(catalog, ClockDomain, Dict(:CLK => 2e9))]
    rng = Xoshiro(20261021)
    X = hcat(1e-9 .* rand(rng, 4), 0.1 .* rand(rng, 4), rand(rng, 4))
    values = _values(chip_power, X)
    T = 300 .+ 40 .* rand(rng, N)
    allocations(f, args...) = (f(args...); @allocated f(args...))

    @testset "the chip's Activities give four dynamic Channels" begin
        # COMPUTE at (VA, CLK) and at (VB, CLK); IO and MEMORY at (VA, CLK).
        @test size(dynamic_map(chip_power)) == (N, 4)
        @test sprint(show, chip_power) ==
            "ChipPower: 4 dynamic and 7 static Channels, 2 power models"
        # Sorted by model, Activity, voltage domain and clock domain: VA is code 1, VB 2.
        @test dynamic_channels(chip_power) == (
            activity=[1, 1, 2, 3],
            voltage=[1, 2, 1, 1],
            clock=[1, 1, 1, 1],
            model=[1, 1, 1, 1],
        )
    end

    @testset "the dynamic Channels are those power sets up, told without setting it up" begin
        @test dynamic_channels(chip, power_models_by_code) == dynamic_channels(chip_power)
        @test_throws "the models were not aligned for this chip" dynamic_channels(
            chip, [library[:cmos], library[:dram]]
        )
    end

    @testset "a static Channel per powered Tile, the board held fixed included" begin
        cores = ("CORE_0", "CORE_1", "CORE_2", "BOARD")
        powered = reduce(vcat, [tiles(catalog, "/S0/$(leaf)") for leaf in cores])
        @test sort(chip_power.tile) == sort(powered)
        @test any(>(nstates(chip)), chip_power.tile)
        for none in tiles(catalog, :SINK)
            @test iszero(sum(static_map(chip_power)[none, :]))
            @test iszero(sum(dynamic_map(chip_power)[none, :]))
        end
    end

    @testset "a Tile drawing no dynamic power gets no dynamic Channel, though driven" begin
        # The board's Drive of STORE is the chip's; power drops it, its model being
        # NoDynamic.
        board = tiles(catalog, "/S0/BOARD")
        @test 4 in drives(chip).activity
        @test !(4 in dynamic_channels(chip_power).activity)
        @test iszero(sum(dynamic_map(chip_power)[board, :]))
    end

    @testset "each model's Channels are consecutive, the models in code order" begin
        @test chip_power.dynamic_ranges == [1:4, 5:4]
        @test chip_power.static_ranges == [1:6, 7:7]
        @test models(chip_power)[1] isa PowerModel{CMOSDynamic}
        @test models(chip_power)[2] isa PowerModel{NoDynamic}
    end

    @testset "dynamic power per Tile through the map, against each Tile by hand" begin
        p = dynamic_power!(chip_power, V, F, values)
        by_tile = dynamic_map(chip_power) * p
        voltage, weights = codes(chip, VoltageDomain), power_weights(chip)
        expected = zeros(N)
        driven(paths) = reduce(vcat, [tiles(catalog, path) for path in paths])
        for (i, (_, paths)) in enumerate(_ACTIVITY_PATHS), t in driven(paths)
            v = V[voltage[t]]
            expected[t] += weights[t] * (v^2 * (F[1] * X[i, 1] + X[i, 2]) + X[i, 3])
        end
        @test by_tile ≈ expected rtol = 1e-12
        # A Leaf's Tiles share its power: CORE_0's four quarters are equal, and sum to the
        # power of the whole core under its three Activities.
        core_0 = tiles(catalog, "/S0/CORE_0")
        whole = sum(V[1]^2 * (F[1] * X[i, 1] + X[i, 2]) + X[i, 3] for i in 1:3)
        @test sum(by_tile[core_0]) ≈ whole rtol = 1e-12
        @test all(≈(whole / 4; rtol=1e-12), by_tile[core_0])
    end

    @testset "a Tile whose model draws no static power gets no static Channel, and reads 0" begin
        quiet_library = Dict(
            :cmos => PowerModel(CMOSDynamic(), _test_leakage(2e4)),
            :dram => PowerModel(NoDynamic(), NoStatic()),
        )
        quiet = build_power(chip, align(catalog, PowerModelType, quiet_library))
        board = tiles(catalog, "/S0/BOARD")
        @test isempty(intersect(quiet.tile, board))
        @test quiet.static_ranges[1] == chip_power.static_ranges[1]
        @test isempty(quiet.static_ranges[2])
        @test length(models(quiet)) == 2
        by_tile = static_map(quiet) * static_power!(static_voltage!(quiet, V), T)
        @test iszero(by_tile[board])
        @test all(>(0), by_tile[tiles(catalog, "/S0/CORE_0")])
    end

    @testset "static power per Tile through the map, against each Tile by hand" begin
        s = static_power!(static_voltage!(chip_power, V), T)
        by_tile = static_map(chip_power) * s
        voltage, weights = codes(chip, VoltageDomain), power_weights(chip)
        expected = zeros(N)
        for (name, icc) in
            (("CORE_0", 2e4), ("CORE_1", 2e4), ("CORE_2", 2e4), ("BOARD", 5e3))
            leaf = tiles(catalog, "/S0/$(name)")
            leaf_area = sum(t -> area(region(chip, t)), leaf) * 1e-6
            for t in leaf
                v = V[voltage[t]]
                leak = icc * leaf_area * v * 2^((v - 0.8) / 0.1) * 2^((T[t] - 318) / 20)
                expected[t] = weights[t] * leak
            end
        end
        @test by_tile ≈ expected rtol = 1e-12
    end

    @testset "neither step allocates" begin
        @test allocations(dynamic_power!, chip_power, V, F, values) == 0
        @test allocations(static_voltage!, chip_power, V) == 0
        @test allocations(static_power!, chip_power, T) == 0
    end

    @testset "a type with no combination of its own is combined alike at any frequency" begin
        busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
        combined = [
            CalvanaEngine.Power.combine_activities((busy, quiet), (1, 3), F) for
            F in (0.0, 1e9, 3e9)
        ]
        @test allequal(combined)
        @test combined[1].ceq ≈ 3.25e-10 && combined[1].pact ≈ 0.075    # each field's mean
    end

    @testset "weighted_field_mean of two values is the stochastic blend it replaced, bit for bit" begin
        # The blend SampleLibrary's model computed itself for a Quantum of two samples, before
        # it called weighted_field_mean, which must give the same Quanta from the same seed.
        fields(x) = ntuple(i -> Float64(getfield(x, i)), Val(fieldcount(typeof(x))))
        blend(a, b, wa, wb) =
            CMOSActivity(((fields(a) .* wa .+ fields(b) .* wb) .* inv(wa + wb))...)
        rng = Xoshiro(7)
        same = map(1:1000) do _
            a, b = CMOSActivity(rand(rng, 3)...), CMOSActivity(rand(rng, 3)...)
            wa, wb = 1e6 * rand(rng), 1e6 * rand(rng)
            CalvanaEngine.Power.weighted_field_mean((a, b), (wa, wb)) ===
            blend(a, b, wa, wb)
        end
        @test all(same)
    end

    @testset "two models whose fields share a name each read their own values" begin
        # CORE_2 switches under a model reading only `ceq`, as CMOSActivity's first field is
        # named; COMPUTE's two Channels then belong to two models and take two values.
        document = replace(_POWER_CHIP, "[cmos, dram]" => "[cmos, dram, lite]")
        on_core_2 = "power_model: cmos\n        activity: COMPUTE"    # CORE_2's alone
        document = replace(document, on_core_2 => replace(on_core_2, "cmos" => "lite"))
        variant = _power_compile(document)
        both = merge(library, Dict(:lite => PowerModel(_CeqOnly(), _test_leakage(2e4))))
        mixed = build_power(variant.chip, align(variant.catalog, PowerModelType, both))
        @test dynamic_channels(mixed).model == [1, 1, 1, 3]
        cmos = [
            CMOSActivity(1e-9, 0.0, 0.0),
            CMOSActivity(0.0, 0.0, 0.5),
            CMOSActivity(0.0, 0.0, 0.25),
        ]
        p = dynamic_power!(mixed, V, F, (cmos, NoActivity[], [_CeqActivity(3e-9)]))
        @test p ≈ [V[1]^2 * F[1] * 1e-9, 0.5, 0.25, V[2]^2 * F[1] * 3e-9] rtol = 1e-14
    end

    @testset "values for another number of models, or of another type, are refused" begin
        @test_throws DimensionMismatch dynamic_power!(chip_power, V, F, values[1:1])
        wrong = (fill(NoActivity(), 4), NoActivity[])
        @test_throws MethodError dynamic_power!(chip_power, V, F, wrong)
    end

    @testset "models aligned for another compile of the chip are refused" begin
        other = _power_compile()
        @test_throws "the models were not aligned for this chip" build_power(
            other.chip, power_models_by_code
        )
        @test_throws "the models were not aligned for this chip" build_power(
            chip, [library[:cmos], library[:dram]]
        )
    end

    @testset "compile refuses a Leaf with a power model and no voltage domain" begin
        document = replace(_POWER_CHIP, "        voltage_domain: VB\n" => "")
        @test_throws "`/S0/CORE_2` has no voltage domain" _power_compile(document)
    end

    @testset "compile refuses a Leaf with a power model and no clock domain" begin
        document = replace(_POWER_CHIP, "VB\n        clock_domain: CLK\n" => "VB\n")
        @test_throws "`/S0/CORE_2` has no clock domain" _power_compile(document)
    end

    @testset "Tiles with a dynamic model and no Activity are warned about, by number" begin
        quiet_core = replace(_POWER_CHIP, "        activity: COMPUTE\n" => "")
        variant = _power_compile(quiet_core)
        core_2 = only(tiles(variant.catalog, "/S0/CORE_2"))
        @test_logs (:warn, Regex("Tiles $(core_2) have a dynamic power model, but no")) build_power(
            variant.chip, align(variant.catalog, PowerModelType, library)
        )
        # The board's memory model draws no dynamic power, and is not warned about.
        @test_logs build_power(chip, power_models_by_code)
    end

    @testset "the shipped library, added to directly or through the API" begin
        shipped = power_model_library()
        @test sort!(collect(keys(shipped))) == [:default, :none, :roofline]
        shipped[:cmos] = library[:cmos]
        @test (@test_logs add_power_model!(shipped, :dram, library[:dram])) === shipped
        @test_logs (:warn, r"`:dram` replaces") add_power_model!(
            shipped, :dram, library[:dram]
        )
        @test sort!(collect(keys(shipped))) == [:cmos, :default, :dram, :none, :roofline]
        @test build_power(chip, align(catalog, PowerModelType, shipped)) isa ChipPower
    end

    @testset "a library of one concrete model type with no leakage, or no switching, builds" begin
        # One model for both names makes the models' vector concretely typed, where the
        # compiler can prove a family absent from every model.
        no_leakage = PowerModel(library[:cmos].dynamic, NoStatic())
        cool = build_power(
            chip,
            align(catalog, PowerModelType, Dict(:cmos => no_leakage, :dram => no_leakage)),
        )
        @test isempty(cool.s) && !isempty(cool.p)
        no_switching = PowerModel(NoDynamic(), library[:cmos].static)
        idle = build_power(
            chip,
            align(
                catalog, PowerModelType, Dict(:cmos => no_switching, :dram => no_switching)
            ),
        )
        @test isempty(idle.p) && !isempty(idle.s)
    end

    @testset "a ChipPower holds the chip it was built for" begin
        @test build_power(chip, align(catalog, PowerModelType, library)).chip === chip
    end

    @testset "the shipped default runs a chip that names it" begin
        document = replace(_POWER_CHIP, "[cmos, dram]" => "[default]")
        document = replace(
            document,
            "power_model: cmos" => "power_model: default",
            "power_model: dram" => "power_model: default",
        )
        variant = _power_compile(document)
        # The board now has the default's dynamic model, so STORE draws dynamic power on it.
        defaulted = build_power(
            variant.chip, align(variant.catalog, PowerModelType, power_model_library())
        )
        @test 4 in dynamic_channels(defaulted).activity
        @test length(defaulted.models) == 1
        @test only(defaulted.models).dynamic isa CMOSDynamic
    end
end

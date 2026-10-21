# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: compile, nstates, ntiles, power_weights, region, codes
using CalvanaEngine.Catalog: align, tiles
using CalvanaEngine.Geometry: area
using CalvanaEngine.Vocabulary: ClockDomain, VoltageDomain
using CalvanaEngine.Power:
    ChipPower,
    CMOSDynamic,
    ExponentialLeakage,
    NoDynamic,
    PowerModel,
    add_power_model!,
    dynamic_map,
    dynamic_power!,
    power,
    power_models,
    static_map,
    static_power!,
    trace_fields
using Random: Xoshiro
using Test

# Three cores on a die, CORE_0 cut in four, CORE_2 on its own voltage domain; a pad with no
# power model; a heatsink of no Leaf; and a board drawn over the whole ambient, a Leaf held at
# a fixed temperature, whose memory model draws no dynamic power.
const _POWER_CHIP = """
    vocabulary:
      voltage_domains: [VA, VB]
      clock_domains: [CLK]
      power_models: [cmos, dram]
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
          - {block: CORE_0, voltage_domain: VA, clock_domain: CLK, power_model: cmos}
          - {block: CORE_1, voltage_domain: VA, clock_domain: CLK, power_model: cmos}
          - {block: CORE_2, voltage_domain: VB, clock_domain: CLK, power_model: cmos}
          - {block: PAD}
          - {block: BOARD, voltage_domain: VA, power_model: dram}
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
          - {path: /S0/PAD, footprint: [12, 0, 16, 4]}
    """

# The Activities log's example: core 1 and 2 on one operating point, core 3 on another.
const _ACTIVITIES = [
    :COMPUTE => ["/S0/CORE_0", "/S0/CORE_1", "/S0/CORE_2"],
    :MEMORY => ["/S0/CORE_0", "/S0/CORE_1"],
    :IO => ["/S0/CORE_0"],
]

"""The leakage model with one `icc` and the constants the power tests share."""
function _test_leakage(icc)
    return ExponentialLeakage(;
        icc, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0
    )
end

"""The chip of the power tests, compiled from `document` and `plan`."""
function _power_compile(document=_POWER_CHIP, plan=_POWER_FLOORPLAN)
    return compile(parse_config(document), parse_floorplan(plan))
end

@testset "power" begin
    (; chip, catalog) = _power_compile()
    models = Dict(
        :cmos => PowerModel(CMOSDynamic(), _test_leakage(2e4)),
        :dram => PowerModel(NoDynamic(), _test_leakage(5e3)),
    )
    chip_power = power(chip, catalog; activities=_ACTIVITIES, models)
    N = ntiles(chip)
    V = [something(v) for v in align(catalog, VoltageDomain, Dict(:VA => 0.8, :VB => 0.9))]
    F = [something(f) for f in align(catalog, ClockDomain, Dict(:CLK => 2e9))]
    rng = Xoshiro(20261021)
    X = hcat(1e-9 .* rand(rng, 3), 0.1 .* rand(rng, 3), rand(rng, 3))
    T = 300 .+ 40 .* rand(rng, N)
    allocations(f, args...) = (f(args...); @allocated f(args...))

    @testset "the Activities log's example gives four dynamic Channels" begin
        # COMPUTE at (VA, CLK) and at (VB, CLK); MEMORY and IO at (VA, CLK).
        @test size(dynamic_map(chip_power)) == (N, 4)
        @test sprint(show, chip_power) ==
            "ChipPower: 4 dynamic and 7 static Channels, 2 power models"
        @test trace_fields(chip_power) == [:ceq, :coff, :pact]
    end

    @testset "a static Channel per powered Tile, the board held fixed included" begin
        powered = [tiles(catalog, "/S0/CORE_0"); tiles(catalog, "/S0/CORE_1")]
        append!(powered, tiles(catalog, "/S0/CORE_2"))
        append!(powered, tiles(catalog, "/S0/BOARD"))
        @test sort(chip_power.tile) == sort(powered)
        @test any(>(nstates(chip)), chip_power.tile)
        for none in (tiles(catalog, :SINK)..., tiles(catalog, "/S0/PAD")...)
            @test iszero(sum(static_map(chip_power)[none, :]))
            @test iszero(sum(dynamic_map(chip_power)[none, :]))
        end
    end

    @testset "each model's Channels are consecutive, the models in code order" begin
        @test chip_power.dynamic_ranges == [1:4, 5:4]
        @test chip_power.static_ranges == [1:6, 7:7]
        @test chip_power.models[1] isa PowerModel{CMOSDynamic}
        @test chip_power.models[2] isa PowerModel{NoDynamic}
    end

    @testset "dynamic power per Tile through the map, against each Tile by hand" begin
        p = dynamic_power!(chip_power, V, F, X)
        by_tile = dynamic_map(chip_power) * p
        voltage, weights = codes(chip, VoltageDomain), power_weights(chip)
        expected = zeros(N)
        for (i, (_, paths)) in enumerate(_ACTIVITIES),
            path in paths,
            t in tiles(catalog, path)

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

    @testset "static power per Tile through the map, against each Tile by hand" begin
        s = static_power!(chip_power, V, T)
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
        @test allocations(dynamic_power!, chip_power, V, F, X) == 0
        @test allocations(static_power!, chip_power, V, T) == 0
    end

    @testset "a Leaf with no voltage domain is warned about, and reads 0 V" begin
        # Each variant gets names of its own: assigning `chip` here would change the outer one.
        document = replace(_POWER_CHIP, "voltage_domain: VB, " => "")
        variant = _power_compile(document)
        quiet = @test_logs (:warn, r"`/S0/CORE_2` have no voltage domain") power(
            variant.chip, variant.catalog; activities=_ACTIVITIES, models
        )
        s = static_power!(quiet, V, T)
        core_2 = findfirst(==(only(tiles(variant.catalog, "/S0/CORE_2"))), quiet.tile)
        @test s[core_2] == 0.0
    end

    @testset "a driven Leaf with no clock domain is warned about, and reads 0 Hz" begin
        document = replace(_POWER_CHIP, "VB, clock_domain: CLK, " => "VB, ")
        variant = _power_compile(document)
        quiet = @test_logs (:warn, r"`/S0/CORE_2` have no clock domain") power(
            variant.chip, variant.catalog; activities=_ACTIVITIES, models
        )
        p = dynamic_power!(quiet, V, F, zeros(3, 3) .+ [1e-9 0.0 0.0])
        @test count(iszero, p) == 1
    end

    @testset "a Leaf with a dynamic model and no Activity is warned about" begin
        activities = [:COMPUTE => ["/S0/CORE_0", "/S0/CORE_1"]]
        @test_logs (:warn, r"`/S0/CORE_2` have a dynamic power model, but no Activity") power(
            chip, catalog; activities, models
        )
        # The board's memory model draws no dynamic power, and is not warned about.
        @test_logs power(chip, catalog; activities=_ACTIVITIES, models)
    end

    @testset "an Activity driving a Leaf with no power model is refused, naming both" begin
        activities = [:COMPUTE => ["/S0/CORE_0"], :LEAK => ["/S0/PAD"]]
        @test_throws "the Activity `:LEAK` drives `/S0/PAD`, which have no power model" power(
            chip, catalog; activities, models
        )
    end

    @testset "an Activity listed twice is refused, naming it" begin
        activities = [
            :COMPUTE => ["/S0/CORE_0"], :IO => ["/S0/CORE_1"], :COMPUTE => ["/S0/CORE_2"]
        ]
        @test_throws "the Activities `:COMPUTE` are listed more than once" power(
            chip, catalog; activities, models
        )
    end

    @testset "a power model the chip names and the library lacks is refused" begin
        @test_throws "no value for the PowerModelType `:dram`" power(
            chip, catalog; activities=_ACTIVITIES, models=Dict(:cmos => models[:cmos])
        )
    end

    @testset "the shipped library, added to directly or through the API" begin
        library = power_models()
        @test collect(keys(library)) == [:default]
        library[:cmos] = models[:cmos]
        @test (@test_logs add_power_model!(library, :dram, models[:dram])) === library
        @test_logs (:warn, r"`:dram` replaces") add_power_model!(
            library, :dram, models[:dram]
        )
        @test sort!(collect(keys(library))) == [:cmos, :default, :dram]
        @test power(chip, catalog; activities=_ACTIVITIES, models=library) isa ChipPower
    end

    @testset "with no models given, the shipped ones are used" begin
        document = replace(_POWER_CHIP, "[cmos, dram]" => "[default]")
        document = replace(document, "cmos}" => "default}", "dram}" => "default}")
        variant = _power_compile(document)
        # The board now has the default's dynamic model, and no Activity drives it.
        defaulted = @test_logs (:warn, r"`/S0/BOARD` have a dynamic power model") power(
            variant.chip, variant.catalog; activities=_ACTIVITIES
        )
        @test length(defaulted.models) == 1
        @test only(defaulted.models).dynamic isa CMOSDynamic
    end
end

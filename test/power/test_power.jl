# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: codes, compile, nstates, ntiles, power_weights, region
using CalvanaEngine.Catalog: align, tiles
using CalvanaEngine.Geometry: area
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Power:
    AbstractActivity,
    AbstractDynamicModel,
    ChipPower,
    CMOSActivity,
    CMOSDynamic,
    ExponentialLeakageLaw,
    NoActivity,
    NoDynamic,
    NoStatic,
    PowerModel,
    activity_names,
    activity_type,
    add_power_model!,
    dynamic_channels,
    dynamic_map,
    dynamic_power!,
    models,
    power,
    power_models,
    static_map,
    static_power!,
    static_voltage!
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
const _ACTIVITY_PATHS = [
    :COMPUTE => ["/S0/CORE_0", "/S0/CORE_1", "/S0/CORE_2"],
    :MEMORY => ["/S0/CORE_0", "/S0/CORE_1"],
    :IO => ["/S0/CORE_0"],
]

"""The leakage model with one `icc` and the constants the power tests share."""
function _test_leakage(icc)
    return ExponentialLeakageLaw(;
        icc, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0
    )
end

"""The chip of the power tests, compiled from `document` and `plan`."""
function _power_compile(document=_POWER_CHIP, plan=_POWER_FLOORPLAN)
    return compile(parse_config(document), parse_floorplan(plan))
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

"""`activities` by *Path* turned into *Tile* numbers through `catalog`."""
function _by_tile(catalog, activities)
    return [
        name => reduce(vcat, [tiles(catalog, path) for path in paths]) for
        (name, paths) in activities
    ]
end

@testset "power" begin
    (; chip, catalog) = _power_compile()
    library = Dict(
        :cmos => PowerModel(CMOSDynamic(), _test_leakage(2e4)),
        :dram => PowerModel(NoDynamic(), _test_leakage(5e3)),
    )
    power_models_by_code = align(catalog, PowerModelType, library)
    activities = _by_tile(catalog, _ACTIVITY_PATHS)
    chip_power = power(chip, power_models_by_code; activities)
    N = ntiles(chip)
    V = [something(v) for v in align(catalog, VoltageDomain, Dict(:VA => 0.8, :VB => 0.9))]
    F = [something(f) for f in align(catalog, ClockDomain, Dict(:CLK => 2e9))]
    rng = Xoshiro(20261021)
    X = hcat(1e-9 .* rand(rng, 3), 0.1 .* rand(rng, 3), rand(rng, 3))
    values = _values(chip_power, X)
    T = 300 .+ 40 .* rand(rng, N)
    allocations(f, args...) = (f(args...); @allocated f(args...))

    @testset "the Activities log's example gives four dynamic Channels" begin
        # COMPUTE at (VA, CLK) and at (VB, CLK); MEMORY and IO at (VA, CLK).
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
        @test activity_names(chip_power) == [:COMPUTE, :MEMORY, :IO]
    end

    @testset "a static Channel per powered Tile, the board held fixed included" begin
        cores = ("CORE_0", "CORE_1", "CORE_2", "BOARD")
        powered = reduce(vcat, [tiles(catalog, "/S0/$(leaf)") for leaf in cores])
        @test sort(chip_power.tile) == sort(powered)
        @test any(>(nstates(chip)), chip_power.tile)
        for none in (tiles(catalog, :SINK)..., tiles(catalog, "/S0/PAD")...)
            @test iszero(sum(static_map(chip_power)[none, :]))
            @test iszero(sum(dynamic_map(chip_power)[none, :]))
        end
    end

    @testset "a Tile drawing no dynamic power gets no dynamic Channel, though driven" begin
        board = tiles(catalog, "/S0/BOARD")
        stored = power(chip, power_models_by_code; activities=[activities; :STORE => board])
        @test size(dynamic_map(stored)) == size(dynamic_map(chip_power))
        @test iszero(sum(dynamic_map(stored)[board, :]))
        @test stored.dynamic_ranges == chip_power.dynamic_ranges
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
        for (i, (_, driven)) in enumerate(activities), t in driven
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
        quiet = power(chip, align(catalog, PowerModelType, quiet_library); activities)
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
        document = replace(
            document,
            "VB, clock_domain: CLK, power_model: cmos" => "VB, clock_domain: CLK, power_model: lite",
        )
        variant = _power_compile(document)
        both = merge(library, Dict(:lite => PowerModel(_CeqOnly(), _test_leakage(2e4))))
        mixed = power(
            variant.chip,
            align(variant.catalog, PowerModelType, both);
            activities=_by_tile(variant.catalog, _ACTIVITY_PATHS),
        )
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
        @test_throws "the models were not aligned for this chip" power(
            other.chip, power_models_by_code; activities
        )
        @test_throws "the models were not aligned for this chip" power(
            chip, [library[:cmos], library[:dram]]; activities
        )
    end

    @testset "compile warns, by name, of a Leaf with a power model and no voltage domain" begin
        # Each variant gets names of its own: assigning `chip` here would change the outer one.
        document = replace(_POWER_CHIP, "voltage_domain: VB, " => "")
        variant = @test_logs (:warn, r"`/S0/CORE_2` have a power model and no voltage") (_power_compile(
            document
        ))
        quiet = @test_logs power(
            variant.chip,
            align(variant.catalog, PowerModelType, library);
            activities=_by_tile(variant.catalog, _ACTIVITY_PATHS),
        )
        s = static_power!(static_voltage!(quiet, V), T)
        core_2 = findfirst(==(only(tiles(variant.catalog, "/S0/CORE_2"))), quiet.tile)
        @test s[core_2] == 0.0
    end

    @testset "a driven Tile with no clock domain is warned about, and reads 0 Hz" begin
        document = replace(_POWER_CHIP, "VB, clock_domain: CLK, " => "VB, ")
        variant = _power_compile(document)
        core_2 = only(tiles(variant.catalog, "/S0/CORE_2"))
        quiet = @test_logs (:warn, Regex("Tiles $(core_2) are driven but have no clock")) power(
            variant.chip,
            align(variant.catalog, PowerModelType, library);
            activities=_by_tile(variant.catalog, _ACTIVITY_PATHS),
        )
        p = dynamic_power!(quiet, V, F, _values(quiet, zeros(3, 3) .+ [1e-9 0.0 0.0]))
        @test count(iszero, p) == 1
    end

    @testset "Tiles with a dynamic model and no Activity are warned about, by number" begin
        core_2 = only(tiles(catalog, "/S0/CORE_2"))
        some = _by_tile(catalog, [:COMPUTE => ["/S0/CORE_0", "/S0/CORE_1"]])
        @test_logs (:warn, Regex("Tiles $(core_2) have a dynamic power model, but no")) power(
            chip, power_models_by_code; activities=some
        )
        # The board's memory model draws no dynamic power, and is not warned about.
        @test_logs power(chip, power_models_by_code; activities)
    end

    @testset "an Activity driving Tiles with no power model is refused, naming both" begin
        pad = only(tiles(catalog, "/S0/PAD"))
        leak = [:COMPUTE => tiles(catalog, "/S0/CORE_0"), :LEAK => [pad]]
        @test_throws "the Activity `:LEAK` drives Tiles $(pad), which have no power" power(
            chip, power_models_by_code; activities=leak
        )
    end

    @testset "an Activity listed twice is refused, naming it" begin
        twice = _by_tile(
            catalog,
            [:COMPUTE => ["/S0/CORE_0"], :IO => ["/S0/CORE_1"], :COMPUTE => ["/S0/CORE_2"]],
        )
        @test_throws "the Activities `:COMPUTE` are listed more than once" power(
            chip, power_models_by_code; activities=twice
        )
    end

    @testset "the shipped library, added to directly or through the API" begin
        shipped = power_models()
        @test sort!(collect(keys(shipped))) == [:default, :roofline]
        shipped[:cmos] = library[:cmos]
        @test (@test_logs add_power_model!(shipped, :dram, library[:dram])) === shipped
        @test_logs (:warn, r"`:dram` replaces") add_power_model!(
            shipped, :dram, library[:dram]
        )
        @test sort!(collect(keys(shipped))) == [:cmos, :default, :dram, :roofline]
        @test power(chip, align(catalog, PowerModelType, shipped); activities) isa ChipPower
    end

    @testset "the shipped default runs a chip that names it" begin
        document = replace(_POWER_CHIP, "[cmos, dram]" => "[default]")
        document = replace(document, "cmos}" => "default}", "dram}" => "default}")
        variant = _power_compile(document)
        # The board now has the default's dynamic model, and no Activity drives it.
        defaulted = @test_logs (:warn, r"have a dynamic power model") power(
            variant.chip,
            align(variant.catalog, PowerModelType, power_models());
            activities=_by_tile(variant.catalog, _ACTIVITY_PATHS),
        )
        @test length(defaulted.models) == 1
        @test only(defaulted.models).dynamic isa CMOSDynamic
    end
end

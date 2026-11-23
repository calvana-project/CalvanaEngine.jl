# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: activity_map, compile_chip, drive_map, drives, nominal, ntiles
using CalvanaEngine.Vocabulary: ClockDomain, VoltageDomain
using Test

# Four leaves on a die, under a heatsink and the ambient. Every domain is given by attribute,
# so no membership rule conflicts with one. The Activities, coded in sorted order:
# COMPUTE 1, IO 2, MEMORY 3, SPARE 4. CORE_0 runs COMPUTE by inheritance and MEMORY by
# membership; CORE_1, cut in four, adds IO to what it inherits; L2 replaces it with MEMORY, on
# its own power model and clock; PHY replaces it with IO, on its own rail. SPARE runs nowhere.
const _DRIVES_DOCUMENT = """
    vocabulary:
      voltage_domains: [VDD, VDD_IO]
      clock_domains: [CLK, CLK_MEM]
      power_models: [cmos, sram]
      activities: [COMPUTE, IO, MEMORY, SPARE]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      copper: {conductivity: 400, density: 8960, specific_heat: 385}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: SINK, material: copper, thickness: 5, on: DIE}
      - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
    voltage_domains: {VDD: {nominal: 0.8}, VDD_IO: {nominal: 1.2}}
    clock_domains: {CLK: {nominal: 2.0e9}}
    activities: {MEMORY: "/S0/CORE_0"}
    tree:
      - socket: S0
        voltage_domain: VDD
        clock_domain: CLK
        power_model: cmos
        activity: COMPUTE
        contains:
          - block: CORE_0
          - {block: CORE_1, activity: {add: [IO]}}
          - {block: L2, activity: [MEMORY], power_model: sram, clock_domain: CLK_MEM}
          - {block: PHY, activity: [IO], voltage_domain: VDD_IO}
    """

const _DRIVES_FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 20, 5]}
      - {layer: SINK, extent: [0, 0, 20, 5]}
      - layer: DIE
        extent: [0, 0, 20, 5]
        contains:
          - {path: /S0/CORE_0, footprint: [0, 0, 5, 5]}
          - {path: /S0/CORE_1, footprint: [5, 0, 10, 5], subdivision: grid_2x2}
          - {path: /S0/L2, footprint: [10, 0, 15, 5]}
          - {path: /S0/PHY, footprint: [15, 0, 20, 5]}
    """

@testset "activities and drives" begin
    description = parse_config(_DRIVES_DOCUMENT)
    floorplan = parse_floorplan(_DRIVES_FLOORPLAN)
    # Tiles: CORE_0 1, CORE_1 2–5, L2 6, PHY 7, the heatsink 8, the ambient 9.
    chip = (@test_logs (:warn, r"`:SPARE`") compile_chip(description, floorplan)).chip

    @testset "each Tile runs its Leaf's Activities, by attribute and by membership" begin
        A = activity_map(chip)
        @test size(A) == (ntiles(chip), 4)
        @test A[1, :] == [true, false, true, false]
        @test all(A[t, :] == [true, true, false, false] for t in 2:5)
        @test A[6, :] == [false, false, true, false]
        @test A[7, :] == [false, true, false, false]
    end

    @testset "a Tile with no Leaf runs none" begin
        A = activity_map(chip)
        @test !any(A[8, :])
        @test !any(A[9, :])
    end

    @testset "an Activity no Leaf runs keeps its column, empty" begin
        @test !any(activity_map(chip)[:, 4])
    end

    @testset "compile warns of no Activity where every one declared runs" begin
        placed = replace(_DRIVES_DOCUMENT, ", SPARE]" => "]")
        @test_logs min_level = Base.CoreLogging.Warn compile_chip(
            parse_config(placed), floorplan
        )
    end

    @testset "a Drive per Activity, voltage domain, clock domain and power model" begin
        # IO splits by rail, CORE_1's against PHY's; MEMORY by power model and clock,
        # CORE_0's against L2's; COMPUTE holds both cores.
        @test drives(chip) == (;
            activity=Int32[1, 2, 2, 3, 3],
            voltage=Int32[1, 1, 2, 1, 1],
            clock=Int32[1, 1, 1, 1, 2],
            power_model=Int32[1, 1, 1, 1, 2],
        )
        D = drive_map(chip)
        @test findall(D[:, 1]) == 1:5
        @test findall(D[:, 2]) == 2:5
        @test findall(D[:, 3]) == [7]
        @test findall(D[:, 4]) == [1]
        @test findall(D[:, 5]) == [6]
    end

    @testset "the Drives are sorted, so each power model's are consecutive" begin
        (; activity, voltage, clock, power_model) = drives(chip)
        keys = collect(zip(power_model, activity, voltage, clock))
        @test issorted(keys)
        @test allunique(keys)
    end

    @testset "a Tile is in one Drive for each Activity it runs" begin
        A, D = activity_map(chip), drive_map(chip)
        @test vec(sum(D; dims=2)) == vec(sum(A; dims=2))
        (; activity) = drives(chip)
        for a in axes(A, 2)
            @test vec(any(D[:, activity .== a]; dims=2)) == A[:, a]
        end
    end

    @testset "each domain's nominal value, by code; NaN where none is given" begin
        @test nominal(chip, VoltageDomain) == [0.8, 1.2]
        clock = nominal(chip, ClockDomain)
        @test clock[1] == 2.0e9
        @test isnan(clock[2])
    end
end

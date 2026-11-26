# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The fixtures of the simulation's test files, included by each file that uses them.

using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Catalog: align_power_models
using CalvanaEngine.Compile: compile_chip
using CalvanaEngine.Thermal: build_thermal
using CalvanaEngine.Simulation: _boundary_input!, _event_input!

# A die of `k × k` cores, each cut in four, on a copper sink through a paste, the sink cut in
# four, the air above it at a fixed temperature: stiff, the die fast and the sink slow. With
# `spare_clock`, a second clock domain, `AUX`, is declared that no block uses.
function _stacked(k; spare_clock=false)
    blocks = join(
        ("      - {block: C_$(i)_$(j), activity: COMPUTE}" for i in 1:k for j in 1:k), "\n"
    )
    sites = join(
        (
            "      - {path: /S0/C_$(i)_$(j), footprint: [$(2i - 2), $(2j - 2), $(2i), " *
            "$(2j)], subdivision: grid_2x2}" for i in 1:k for j in 1:k
        ),
        "\n",
    )
    description = parse_config("""
        vocabulary:
          voltage_domains: [VDD]
          clock_domains: [$(spare_clock ? "AUX, CLK" : "CLK")]
          power_models: [default]
          activities: [COMPUTE]
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
          paste: {conductivity: 5, density: 2600, specific_heat: 800}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        stack:
          - {layer: AMBIENT, material: air, thickness: 1, on: SINK}
          - layer: SINK
            material: copper
            thickness: 5
            on: DIE
            interface: [{face: bottom, material: paste, thickness: 0.05}]
          - {layer: DIE, material: silicon, thickness: 0.15, datum: true}
        voltage_domains: {VDD: "**"}
        clock_domains: {CLK: "**"}
        power_models: {default: "**"}
        tree:
          - socket: S0
            contains:
        $(blocks)
        """)
    floorplan = parse_floorplan("""
        floorplan:
          - {layer: AMBIENT, extent: [0, 0, $(2k), $(2k)]}
          - {layer: SINK, extent: [0, 0, $(2k), $(2k)], subdivision: grid_2x2}
          - layer: DIE
            extent: [0, 0, $(2k), $(2k)]
            contains:
        $(sites)
        """)
    (; chip, catalog) = compile_chip(description, floorplan)
    models = align_power_models(catalog, power_model_library())
    chip_power = build_power(chip, models)
    return (; chip, catalog, models, thermal=build_thermal(chip), chip_power)
end

"""
The input held through an *Event* of `discrete`, the dynamic power `p` and the *Boundary
Tiles* at `T_b`, written into `u` as a simulation call computes it.
"""
function _held_input!(u, discrete, p, T_b)
    return _event_input!(u, discrete, p, _boundary_input!(similar(u), discrete, T_b))
end

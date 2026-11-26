# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The benchmark suite: what is timed when two versions of the package are compared. Nothing
# here passes or fails; a person reads the times side by side.
#
# Run it on its own:
#
#     julia --project=benchmark -e 'using Pkg; Pkg.develop(path="."); Pkg.instantiate()'
#     julia --project=benchmark -e 'include("benchmark/benchmarks.jl"); display(run(SUITE))'
#
# AirspeedVelocity.jl looks for this file and its `SUITE` by name, runs it on two revisions
# on one machine, and tabulates the times and the memory of each.

using BenchmarkTools
using CalvanaEngine
using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Catalog: align, resolve_workload_streams
using CalvanaEngine.Compile: compile_chip, ntiles
using CalvanaEngine.Geometry: AARect, AARegion, find_adjacency, find_overlap
using CalvanaEngine.Power:
    CMOSActivity,
    dynamic_channels,
    dynamic_power!,
    build_power,
    power_model_library,
    static_power!,
    static_voltage!
using CalvanaEngine.Simulation: SimulationRecord, build_simulator, discretize, simulate!
using CalvanaEngine.Thermal: build_thermal
using CalvanaEngine.Vocabulary: PowerModelType
using CalvanaEngine.Workload:
    SampleLibrary, ShapedGaussian, TraceData, next_input!, build_workload

"""An `n` × `n` grid of unit squares, each its own region, its corner at `offset`."""
function grid(n; offset=0)
    return [
        AARegion(AARect(i + offset, j + offset, i + 1 + offset, j + 1 + offset)) for
        i in 0:(n - 1) for j in 0:(n - 1)
    ]
end

"""`n` × `n` unit squares one apart, so each one's sight crosses gaps."""
sparse(n) = [AARegion(AARect(2i, 2j, 2i + 1, 2j + 1)) for i in 0:(n - 1) for j in 0:(n - 1)]

"""`n` unit squares on a diagonal, none touching, so nothing hides one from another."""
diagonal(n) = [AARegion(AARect(2i, 2i, 2i + 1, 2i + 1)) for i in 0:(n - 1)]

"""
    power_chip(n) -> NamedTuple

An `n` × `n` grid of cores, each cut in four, on two voltage domains by column and one clock
of nominal frequency 2 GHz, with the shipped default power model, set up for power; and
inputs for one step: `(; chip_power, V, F, values, T, chip, catalog, models)`, a voltage per
domain, a frequency, the values of three *Activities* on each dynamic *Channel* and a
temperature per *Tile*, then what the workloads are set up from. `COMPUTE` drives every
core, `IO` the first row, `MEMORY` every other row.
"""
function power_chip(n)
    core(i, j) = "C_$(i)_$(j)"
    runs(i) = join(
        ["COMPUTE"; i == 1 ? ["IO"] : String[]; isodd(i) ? ["MEMORY"] : String[]], ", "
    )
    blocks = join(
        (
            "      - {block: $(core(i, j)), voltage_domain: $(isodd(j) ? "VA" : "VB"), " *
            "clock_domain: CLK, power_model: default, activity: [$(runs(i))]}" for i in 1:n
            for j in 1:n
        ),
        "\n",
    )
    sites = join(
        (
            "      - {path: /S0/$(core(i, j)), footprint: [$(2i - 2), $(2j - 2), $(2i), " *
            "$(2j)], subdivision: grid_2x2}" for i in 1:n for j in 1:n
        ),
        "\n",
    )
    description = parse_config("""
        vocabulary:
          voltage_domains: [VA, VB]
          clock_domains: [CLK]
          power_models: [default]
          activities: [COMPUTE, IO, MEMORY]
        materials:
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          air: {conductivity: 1000, density: .inf, specific_heat: .inf}
        stack:
          - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
          - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
        clock_domains: {CLK: {nominal: 2.0e9}}
        tree:
          - socket: S0
            contains:
        $(blocks)
        """)
    floorplan = parse_floorplan("""
        floorplan:
          - {layer: AMBIENT, extent: [0, 0, $(2n), $(2n)]}
          - layer: DIE
            extent: [0, 0, $(2n), $(2n)]
            contains:
        $(sites)
        """)
    (; chip, catalog) = compile_chip(description, floorplan)
    models = align(catalog, PowerModelType, power_model_library())
    chip_power = build_power(chip, models)
    by_activity = [    # COMPUTE, IO, MEMORY, by code
        CMOSActivity(1e-9, 0.01, 0.1),
        CMOSActivity(2e-10, 0.0, 0.01),
        CMOSActivity(5e-10, 0.02, 0.05),
    ]
    values = (by_activity[dynamic_channels(chip_power).activity],)
    T = 300 .+ 60 .* ((1:ntiles(chip)) .% 7) ./ 7
    return (; chip_power, V=[0.8, 0.9], F=[2e9], values, T, chip, catalog, models)
end

# The power steps are timed on a chip whose step fits the caches, 4,096 Tiles, and on one
# whose static step does not, 262,144 Tiles: about 17 MB read per step against a 16 MB L3 on
# the machine they were first measured on.
const POWER_NOMINAL = power_chip(4)    # 64 Tiles, 64 static Channels: the nominal case
const POWER_SMALL = power_chip(32)
const POWER_LARGE = power_chip(256)

"""
    steady_workload(on) -> ChipWorkload

The workloads of the *Streams* of the chip `on`, as `power_chip` returns it: one trace
holding each at one value for ever, with no history, so that a call with one step left
writes every *Entry* and delivers it to every dynamic *Channel*: a whole event.
"""
function steady_workload(on)
    streams = [:COMPUTE, :IO, :MEMORY]
    idle = CMOSActivity(0.0, 0.0, 0.0)
    trace = TraceData([[Inf => CMOSActivity(1e-9, 0.01, 0.1)] for _ in streams]; idle)
    workloads = resolve_workload_streams(on.catalog, [trace => streams])
    return build_workload(on.chip, on.models, workloads; record=false)
end

"""
    phased_workload(on) -> ChipWorkload

The workloads of the *Streams* of the chip `on`, as `power_chip` returns it: one trace whose
*Streams* restart three phases of 0.3, 0.4 and 0.5 ms, with no history; at steps of 1 ms each
call serves two or three *Quanta* to every *Entry*, each read from the trace. With `labelled`, the trace carries
labels, and each *Quantum*'s value is read from its table.
"""
function phased_workload(on; labelled=false)
    streams = [:COMPUTE, :IO, :MEMORY]
    table = Dict(
        :a => CMOSActivity(1e-9, 0.01, 0.1),
        :b => CMOSActivity(5e-10, 0.02, 0.05),
        :c => CMOSActivity(2e-10, 0.0, 0.01),
    )
    phases = [3e-4 => :a, 4e-4 => :b, 5e-4 => :c]
    idle = CMOSActivity(0.0, 0.0, 0.0)
    trace = if labelled
        TraceData([phases for _ in streams], table; idle)
    else
        TraceData([[d => table[k] for (d, k) in phases] for _ in streams]; idle)
    end
    workloads = resolve_workload_streams(on.catalog, [trace => streams])
    return build_workload(
        on.chip, on.models, workloads; at_end=:restart, until=:limit, record=false
    )
end

"""
    alternating_workload(on, dt) -> ChipWorkload

The workloads of the *Streams* of the chip `on`, as `power_chip` returns it: one trace whose
*Streams* alternate two values in phases of `dt`, restarting for ever, with no history; at
steps of `dt` every step is an event.
"""
function alternating_workload(on, dt)
    streams = [:COMPUTE, :IO, :MEMORY]
    phases = [dt => CMOSActivity(1e-9, 0.01, 0.1), dt => CMOSActivity(5e-10, 0.02, 0.05)]
    idle = CMOSActivity(0.0, 0.0, 0.0)
    trace = TraceData([phases for _ in streams]; idle)
    workloads = resolve_workload_streams(on.catalog, [trace => streams])
    return build_workload(
        on.chip, on.models, workloads; at_end=:restart, until=:limit, record=false
    )
end

"""
    simulation(on, steps; dt=1e-4, wl_manager=steady_workload(on)) -> NamedTuple

A simulation of the chip `on`, as `power_chip` returns it, set up for calls of `steps`
*Steps* of `dt`: its thermal model discretized by the default method, the workload
`wl_manager`, steady by default, so that a call is one *Event* and its cost divided by `steps`
is a *Step*'s, a record with room for the call, reused by each, and a temperature per *Tile*:
`(; sim, record, T, F, V)`.
"""
function simulation(on, steps; dt=1e-4, wl_manager=steady_workload(on))
    discrete = discretize(build_thermal(on.chip), on.chip_power, dt)
    sim = build_simulator(discrete, on.chip_power, wl_manager)
    return (; sim, record=SimulationRecord(sim, steps), T=copy(on.T), on.F, on.V)
end

"""
    stochastic_workload(on) -> ChipWorkload

The workloads of the *Streams* of the chip `on`, as `power_chip` returns it: one stochastic
workload drawing every *Stream*'s sequence from three samples of about 2e5 to 2e6 cycles,
one or two to an event, with no history; at 2 GHz and steps of 1 ms most calls draw events
and mix them into a step.
"""
function stochastic_workload(on)
    streams = [:COMPUTE, :IO, :MEMORY]
    samples = [
        (
            value=CMOSActivity(1e-9, 0.01, 0.1),
            cycles=ShapedGaussian(; mean=2e6, bound=1.5e6, tightness=0.3),
            weight=ShapedGaussian(; mean=2.0, bound=1.0, tightness=0.5),
        ),
        (
            value=CMOSActivity(5e-10, 0.02, 0.05),
            cycles=ShapedGaussian(; mean=1e6, bound=8e5, tightness=0.3),
            weight=ShapedGaussian(; mean=1.0, bound=1.0, tightness=0.5),
        ),
        (
            value=CMOSActivity(2e-10, 0.0, 0.01),
            cycles=ShapedGaussian(; mean=5e5, bound=3e5, tightness=0.3),
            weight=ShapedGaussian(; mean=1.0, bound=1.0, tightness=0.5),
        ),
    ]
    w = SampleLibrary(samples; mix=[1 => 0.8, 2 => 0.2], idle=CMOSActivity(0.0, 0.0, 0.0))
    workloads = resolve_workload_streams(on.catalog, [w => streams])
    return build_workload(on.chip, on.models, workloads; record=false, seed=1)
end

# Each case is a call with its layout built in, made once when this file is loaded, so that
# only the call is measured. `SUITE` times the cases, and `instructions.jl` counts the
# instructions of the same ones.
const CASES = [
    (
        group="find_adjacency",
        name="grid 128², touching",
        call=let regions = grid(128)
            () -> find_adjacency(regions; tolerance=1e-9)
        end,
    ),
    (
        group="find_adjacency",
        name="grid 128², cap 128",
        call=let regions = grid(128)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=128)
        end,
    ),
    (
        group="find_adjacency",
        name="sparse 128², cap 256",
        call=let regions = sparse(128)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=256)
        end,
    ),
    (
        group="find_adjacency",
        name="diagonal 4000, cap 8000",
        call=let regions = diagonal(4000)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=8000)
        end,
    ),
    (
        group="find_overlap",
        name="grids 128², offset by half a cell",
        call=let lower = grid(128), upper = grid(128; offset=0.5)
            () -> find_overlap(lower, upper; tolerance=1e-9)
        end,
    ),
    (
        group="power",
        name="static_power!, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL
            static_voltage!(chip_power, V)
            () -> static_power!(chip_power, T)
        end,
    ),
    (
        group="power",
        name="dynamic_power!, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL
            () -> dynamic_power!(chip_power, V, F, values)
        end,
    ),
    (
        group="simulation",
        name="simulate!, 1,000 steps, 64 tiles, nominal",
        call=let (; sim, record, T, F, V) = simulation(power_chip(4), 1_000)
            () -> simulate!(record, T, sim, F, V, 1_000)
        end,
    ),
    (
        group="simulation",
        name="simulate!, 1,000 steps, an event each, 64 tiles, nominal",
        call=let on = power_chip(4),
            (; sim, record, T, F, V) = simulation(
                on, 1_000; wl_manager=alternating_workload(on, 1e-4)
            )

            () -> simulate!(record, T, sim, F, V, 1_000)
        end,
    ),
    (
        group="workload",
        name="next_input!, an event, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL,
            wl_manager = steady_workload(POWER_NOMINAL)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="workload",
        name="next_input!, trace phases, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL,
            wl_manager = phased_workload(POWER_NOMINAL)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="workload",
        name="next_input!, trace labels, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL,
            wl_manager = phased_workload(POWER_NOMINAL; labelled=true)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="workload",
        name="next_input!, stochastic, 64 tiles, nominal",
        call=let (chip_power, V, F, values, T) = POWER_NOMINAL,
            wl_manager = stochastic_workload(POWER_NOMINAL)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="power",
        name="static_power!, 4,096 tiles",
        call=let (chip_power, V, F, values, T) = POWER_SMALL
            static_voltage!(chip_power, V)
            () -> static_power!(chip_power, T)
        end,
    ),
    (
        group="power",
        name="static_voltage!, 4,096 tiles",
        call=let (chip_power, V, F, values, T) = POWER_SMALL
            () -> static_voltage!(chip_power, V)
        end,
    ),
    (
        group="power",
        name="dynamic_power!, 4,096 tiles",
        call=let (chip_power, V, F, values, T) = POWER_SMALL
            () -> dynamic_power!(chip_power, V, F, values)
        end,
    ),
    (
        group="power",
        name="static_power!, 262,144 tiles",
        call=let (chip_power, V, F, values, T) = POWER_LARGE
            static_voltage!(chip_power, V)
            () -> static_power!(chip_power, T)
        end,
    ),
    (
        group="power",
        name="static_voltage!, 262,144 tiles",
        call=let (chip_power, V, F, values, T) = POWER_LARGE
            () -> static_voltage!(chip_power, V)
        end,
    ),
    (
        group="power",
        name="dynamic_power!, 262,144 tiles",
        call=let (chip_power, V, F, values, T) = POWER_LARGE
            () -> dynamic_power!(chip_power, V, F, values)
        end,
    ),
    (
        group="workload",
        name="next_input!, an event, 4,096 tiles",
        call=let (chip_power, V, F, values, T) = POWER_SMALL,
            wl_manager = steady_workload(POWER_SMALL)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="workload",
        name="next_input!, an event, 262,144 tiles",
        call=let (chip_power, V, F, values, T) = POWER_LARGE,
            wl_manager = steady_workload(POWER_LARGE)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
    (
        group="workload",
        name="next_input!, stochastic, 4,096 tiles",
        call=let (chip_power, V, F, values, T) = POWER_SMALL,
            wl_manager = stochastic_workload(POWER_SMALL)

            () -> next_input!(wl_manager, F, V, 1, 1e-3)
        end,
    ),
]

const SUITE = BenchmarkGroup()
for (; group, name, call) in CASES
    haskey(SUITE, group) || (SUITE[group] = BenchmarkGroup())
    SUITE[group][name] = @benchmarkable $call()
end

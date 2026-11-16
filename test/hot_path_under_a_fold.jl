# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Run by `test_hot_path_under_a_fold.jl`, in a Julia process of its own. It makes each call
# the simulation makes at every step, for every model the package ships, for the first time
# inside a fold over a generator, then prints one line for each, its name and the bytes it
# allocates a call afterwards, separated by a tab.
#
# Nothing here may make one of those calls before its turn: how a call is compiled is settled
# by its first call in a process, so a call made earlier, outside a fold, would hide the very
# thing measured. Calls that share their compiled code with an earlier case are hidden the
# same way, so the model-level calls come before the chip-level ones that call them.

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Catalog: align, tiles
using CalvanaEngine.Compile: compile, ntiles
using CalvanaEngine.Power:
    CMOSActivity,
    CMOSDynamic,
    ExponentialLeakageLaw,
    NoActivity,
    NoDynamic,
    NoStatic,
    PowerModel,
    RooflineActivity,
    RooflineDynamic,
    add_power_model!,
    dynamic_power!,
    models,
    power,
    power_models,
    static_power!,
    static_voltage!
using CalvanaEngine.Vocabulary: PowerModelType
using CalvanaEngine.Workload:
    AllOf,
    AnyOf,
    Cycles,
    Quantum,
    Reroute,
    RooflineKernels,
    SampleLibrary,
    Seconds,
    ShapedGaussian,
    TraceData,
    activity_values,
    next_input!,
    workload

# Two voltage domains and two clock domains, and a block under each kind of power model:
# CORE_0 and CORE_1 under the CMOS model, on the two clocks; ACCEL under the roofline model;
# MEM under the CMOS model on the second clock; SPARE under no dynamic model.
const CHIP = """
    vocabulary:
      voltage_domains: [VA, VB]
      clock_domains: [CA, CB]
      power_models: [default, roofline, none]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
    tree:
      - socket: S0
        contains:
          - {block: CORE_0, voltage_domain: VA, clock_domain: CA, power_model: default}
          - {block: CORE_1, voltage_domain: VA, clock_domain: CB, power_model: default}
          - {block: ACCEL, voltage_domain: VB, clock_domain: CA, power_model: roofline}
          - {block: MEM, voltage_domain: VB, clock_domain: CB, power_model: default}
          - {block: SPARE, voltage_domain: VA, clock_domain: CA, power_model: none}
    """

const FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 20, 4]}
      - layer: DIE
        extent: [0, 0, 20, 4]
        contains:
          - {path: /S0/CORE_0, footprint: [0, 0, 4, 4]}
          - {path: /S0/CORE_1, footprint: [4, 0, 8, 4]}
          - {path: /S0/ACCEL, footprint: [8, 0, 12, 4]}
          - {path: /S0/MEM, footprint: [12, 0, 16, 4]}
          - {path: /S0/SPARE, footprint: [16, 0, 20, 4]}
    """

const V, F = [0.8, 0.9], [2e9, 1e9]          # by voltage and by clock domain code
const NOMINAL = [2e9, 1e9]

const BUSY, QUIET = CMOSActivity(1e-9, 0.01, 0.1), CMOSActivity(1e-10, 0.0, 0.1)
const FAST = RooflineActivity(; ceq=1e-9, ceq_wait=2e-10, coff=0.01, pact=0.1, knee=2.5e10)
const WAITING = RooflineActivity(; ceq=0.0, pact=0.1)

"""
    Chip(chip, catalog, library)

The compiled chip, its catalog and its power models by name, from which each case sets up
its power for the *Activities* it runs.
"""
struct Chip{C,K,L}
    chip::C
    catalog::K
    library::L
end

"""
    built_chip() -> Chip

Compile `CHIP` on `FLOORPLAN`, with the shipped power models and `NoDynamic` as `none`.
"""
function built_chip()
    (; chip, catalog) = compile(parse_config(CHIP), parse_floorplan(FLOORPLAN))
    leakage = ExponentialLeakageLaw(;
        icc=1e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=25.0
    )
    library = add_power_model!(power_models(), :none, PowerModel(NoDynamic(), leakage))
    return Chip(chip, catalog, library)
end

"""
    chip_power(c::Chip, names) -> ChipPower

The power of `c` with the *Activities* of `names` driving their blocks: `:CORE` CORE_0,
`:MEMORY` MEM, `:COMPUTE` CORE_0 and CORE_1 (two clocks), `:ACCEL` ACCEL, and `:MIXED` CORE_0
and ACCEL (two power models, one clock).
"""
function chip_power(c::Chip, names)
    on(blocks...) = reduce(vcat, [tiles(c.catalog, "/S0/$(b)") for b in blocks])
    blocks = Dict(
        :CORE => on("CORE_0"),
        :MEMORY => on("MEM"),
        :COMPUTE => on("CORE_0", "CORE_1"),
        :ACCEL => on("ACCEL"),
        :MIXED => on("CORE_0", "ACCEL"),
    )
    activities = [name => blocks[name] for name in names]
    return power(c.chip, align(c.catalog, PowerModelType, c.library); activities)
end

"""
    workload_call(c::Chip, workloads; settings...) -> Function

A call of `next_input!` on the workload of `workloads`, pairs of a workload and the names of
the *Streams* it runs, set up on `c` with `settings` passed to `workload`, one step a call.
"""
function workload_call(c::Chip, workloads; settings...)
    names = reduce(vcat, [last(pair) for pair in workloads])
    wl = workload(
        chip_power(c, names),
        workloads;
        nominal_frequency=NOMINAL,
        seed=1,
        record=false,
        at_end=:restart,
        settings...,
    )
    return () -> next_input!(wl, F, V, 1, 1e-3)
end

"""
    samples(kinds...) -> Vector{NamedTuple}

Samples of `SampleLibrary`, one of each of `kinds`, `:cycles` or `:seconds`.
"""
function samples(kinds...)
    weight = ShapedGaussian(; mean=1.0, bound=1.0, tightness=0.5)
    return map(enumerate(kinds)) do (i, kind)
        value = isodd(i) ? BUSY : QUIET
        if kind === :cycles
            (
                value=value,
                cycles=ShapedGaussian(; mean=2e6, bound=1.5e6, tightness=0.3),
                weight=weight,
            )
        else
            (
                value=value,
                seconds=ShapedGaussian(; mean=5e-4, bound=3e-4, tightness=0.3),
                weight=weight,
            )
        end
    end
end

"""
    cases(c::Chip) -> Vector{Pair{String,Function}}

Every call measured, by the name it is reported under: the dynamic and static models' own
steps, the chip's power steps, and `next_input!` for each kind of workload and of *Stream*.
"""
function cases(c::Chip)
    phases = [0.0015 => BUSY, 0.0004 => QUIET]
    trace = TraceData([repeat(phases, 1000)]; idle=QUIET)
    library = SampleLibrary(samples(:cycles, :cycles); mix=[1 => 0.8, 2 => 0.2], idle=QUIET)
    kernel = (ops=4e6, bytes=8e6)
    both = chip_power(c, [:CORE, :ACCEL])
    T = fill(330.0, ntiles(c.chip))
    static = models(both)[1].static
    n = length(static.scale)    # the static model's *Channels*
    return [
        # The models' own steps, on four *Channels*.
        "dynamic_power!, CMOSDynamic" =>
            let p = zeros(4), v = fill(0.8, 4), f = fill(2e9, 4), a = fill(BUSY, 4)
                () -> dynamic_power!(p, CMOSDynamic(), v, f, a)
            end,
        "dynamic_power!, RooflineDynamic" =>
            let p = zeros(4), v = fill(0.8, 4), f = fill(2e9, 4), a = fill(FAST, 4)
                () -> dynamic_power!(p, RooflineDynamic(), v, f, a)
            end,
        "dynamic_power!, NoDynamic" =>
            let p = zeros(4), v = fill(0.8, 4), f = fill(2e9, 4), a = fill(NoActivity(), 4)
                () -> dynamic_power!(p, NoDynamic(), v, f, a)
            end,
        "static_power!, NoStatic" => let s = zeros(4), t = fill(330.0, 4)
            () -> static_power!(s, NoStatic(), t)
        end,
        "static_voltage!, ExponentialLeakage" => let v = fill(0.8, n)
            () -> static_voltage!(static, v)
        end,
        "static_power!, ExponentialLeakage" => let s = zeros(n), t = fill(330.0, n)
            () -> static_power!(s, static, t)
        end,
        # The chip's power steps, CMOS and roofline *Channels* together.
        "dynamic_power!, the chip" =>
            let values = activity_values(
                    workload(
                        both,
                        [
                            trace => [:CORE],
                            RooflineKernels(
                                [(kernel..., value=FAST)];
                                per_cycle=4,
                                bandwidth=10e9,
                                idle=WAITING,
                            ) => [:ACCEL],
                        ];
                        nominal_frequency=NOMINAL,
                        record=false,
                    ),
                )
                () -> dynamic_power!(both, V, F, values)
            end,
        "static_voltage!, the chip" => () -> static_voltage!(both, V),
        "static_power!, the chip" => () -> static_power!(both, T),
        # The workloads, each kind of requirement, barrier and Stream.
        "next_input!, TraceData of seconds" => workload_call(c, [trace => [:CORE]]),
        "next_input!, TraceData of cycles and seconds" => workload_call(
            c,
            [
                TraceData(
                    [repeat([BUSY => Cycles(3e6), QUIET => Seconds(4e-4)], 1000)];
                    idle=QUIET,
                ) => [:CORE],
            ],
        ),
        "next_input!, TraceData with barriers" => workload_call(
            c,
            [
                TraceData(
                    [
                        [Quantum(BUSY, Cycles(2e6), (2 => k - 1,)) for k in 1:1000],
                        [
                            Quantum(
                                QUIET,
                                Seconds(8e-4),
                                (AnyOf(1 => k - 1, AllOf(1 => k)),),
                            ) for k in 1:1000
                        ],
                    ];
                    idle=QUIET,
                ) => [:CORE, :MEMORY],
            ],
        ),
        "next_input!, TraceData, Entries linked" =>
            workload_call(c, [trace => [:COMPUTE]]; multiclock=:link),
        "next_input!, TraceData, Entries duplicated" =>
            workload_call(c, [trace => [:COMPUTE]]; multiclock=:duplicate),
        "next_input!, TraceData, restarting together" => workload_call(
            c,
            [
                TraceData(
                    [repeat([0.0015 => BUSY], 3), repeat([0.0007 => QUIET], 5)];
                    idle=QUIET,
                ) => [:CORE, :MEMORY],
            ];
            at_end=:restart_together,
        ),
        "next_input!, Reroute of a TraceData" => workload_call(
            c,
            [
                Reroute(trace, RooflineActivity) do x, _, _
                    return RooflineActivity(; ceq=x.ceq, coff=x.coff, pact=x.pact)
                end => [:MIXED],
            ],
        ),
        "next_input!, SampleLibrary of cycles" => workload_call(c, [library => [:CORE]]),
        "next_input!, SampleLibrary of cycles and seconds" => workload_call(
            c,
            [
                SampleLibrary(
                    samples(:cycles, :seconds, :cycles);
                    mix=[1 => 0.5, 2 => 0.3, 3 => 0.2],
                    idle=QUIET,
                ) => [:CORE],
            ],
        ),
        "next_input!, SampleLibrary, Entries linked" =>
            workload_call(c, [library => [:COMPUTE]]; multiclock=:link),
        "next_input!, RooflineKernels, one piece" => workload_call(
            c,
            [
                RooflineKernels(
                    repeat(
                        [(kernel..., value=FAST), (ops=2e6, bytes=1.6e7, value=FAST)],
                        500,
                    );
                    per_cycle=4,
                    bandwidth=10e9,
                    idle=WAITING,
                ) => [:ACCEL],
            ],
        ),
        "next_input!, RooflineKernels, core and memory apart" => workload_call(
            c,
            [
                RooflineKernels(
                    fill((kernel..., core=BUSY, memory=BUSY), 1000);
                    per_cycle=4,
                    bandwidth=10e9,
                    form=:split,
                    idle=QUIET,
                ) => [:CORE, :MEMORY],
            ],
        ),
        "next_input!, two workloads together" =>
            workload_call(c, [trace => [:CORE], library => [:MEMORY]]),
    ]
end

"""
    repeated(call, n) -> Nothing

Make `call()` `n` times.
"""
function repeated(call, n)
    for _ in 1:n
        call()
    end
    return nothing
end

"""
    bytes_after_a_fold(call) -> Int

The bytes `call()` allocates a call, over 100 calls, rounded up, once its first call has been
made inside a fold over a generator.
"""
function bytes_after_a_fold(call)
    foldl((_, x) -> x, (call() for _ in 1:3))
    repeated(call, 1)
    return cld(@allocated(repeated(call, 100)), 100)
end

for (name, call) in cases(built_chip())
    println(name, '\t', bytes_after_a_fold(call))
end

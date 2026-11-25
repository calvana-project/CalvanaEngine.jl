# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The chip, the test models and the helpers the workload tests share. Each test file that
# uses them includes this file; it is not a test, so the runner never runs it on its own.

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: compile_chip
using CalvanaEngine.Catalog: align, resolve_workload_streams, tiles
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain, declared_symbols
using CalvanaEngine.Power:
    AbstractActivity,
    AbstractDynamicModel,
    CMOSActivity,
    CMOSDynamic,
    ExponentialStaticLaw,
    PowerModel,
    dynamic_channels,
    dynamic_power!,
    instantiate,
    build_power
using CalvanaEngine.Workload:
    AbstractWorkloadModel,
    SampleLibrary,
    ShapedGaussian,
    TraceData,
    ChipWorkload,
    Seconds,
    activity_values,
    dry_run,
    entries,
    history,
    next_input!,
    report,
    reset!,
    build_workload,
    build_workload_models
using Test

# CORE_0 and CORE_1 share a voltage domain and run on two clocks; CORE_2 is on a voltage
# domain of its own, under a second power model. COMPUTE, code 1, drives the first two, so
# it runs on two clocks; MEMORY, code 2, drives CORE_0 and CORE_2, so its one clock feeds
# two power models.
const _WORKLOAD_CHIP = """
    vocabulary:
      voltage_domains: [VA, VB]
      clock_domains: [CA, CB]
      power_models: [cmos, lite]
      activities: [COMPUTE, MEMORY]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
    tree:
      - socket: S0
        contains:
          - block: CORE_0
            voltage_domain: VA
            clock_domain: CA
            power_model: cmos
            activity: [COMPUTE, MEMORY]
          - block: CORE_1
            voltage_domain: VA
            clock_domain: CB
            power_model: cmos
            activity: COMPUTE
          - block: CORE_2
            voltage_domain: VB
            clock_domain: CA
            power_model: lite
            activity: MEMORY
    """

const _WORKLOAD_FLOORPLAN = """
    floorplan:
      - {layer: AMBIENT, extent: [0, 0, 12, 4]}
      - layer: DIE
        extent: [0, 0, 12, 4]
        contains:
          - {path: /S0/CORE_0, footprint: [0, 0, 4, 4]}
          - {path: /S0/CORE_1, footprint: [4, 0, 8, 4]}
          - {path: /S0/CORE_2, footprint: [8, 0, 12, 4]}
    """

"""The *Activity* values of `_Switch`: one capacitance."""
struct _SwitchActivity <: AbstractActivity
    "The capacitance switched per clock cycle, in F."
    ceq::Float64
end

"""A dynamic model of switching alone, `V² F C_eq`, reading `_SwitchActivity`."""
struct _Switch <: AbstractDynamicModel end

CalvanaEngine.Power.activity_type(::_Switch) = _SwitchActivity

function CalvanaEngine.Power.dynamic_power!(
    p, ::_Switch, V, F, a::AbstractVector{_SwitchActivity}
)
    for k in eachindex(p, V, F, a)
        p[k] = V[k]^2 * F[k] * a[k].ceq
    end
    return p
end

"""
A workload giving every *Entry* one value, in *Quanta* of `hold[l]` ms on *Stream* `l`, for
`events` *Quanta* per *Entry*, after which the *Entry*'s *Stream* ends.
"""
struct _Steady <: AbstractWorkloadModel
    value::CMOSActivity
    hold::Vector{Int}
    events::Int
end

"""
`_Steady` built for its *Entries*: each one's *Stream*, the *Quanta* it has given, and the
`setup` it was built with.
"""
struct _SteadyBuilt <: AbstractWorkloadModel
    model::_Steady
    stream::Vector{Int}
    done::Vector{Int}
    setup::NamedTuple
end

CalvanaEngine.Power.activity_type(::Union{_Steady,_SteadyBuilt}) = CMOSActivity
CalvanaEngine.Workload.idle_activity(::_Steady) = CMOSActivity(0.0, 0.0, 0.0)
CalvanaEngine.Workload.requirement_type(::_SteadyBuilt) = Seconds
function CalvanaEngine.Power.instantiate(w::_Steady, setup)
    return _SteadyBuilt(w, setup.sequence, zeros(Int, length(setup.sequence)), setup)
end
CalvanaEngine.Workload.rewind!(w::_SteadyBuilt, e::Int) = (w.done[e]=0; w)
function CalvanaEngine.Workload.next_quantum!(w::_SteadyBuilt, e::Int)
    w.done[e] < w.model.events || return nothing
    w.done[e] += 1
    return w.model.value => Seconds(w.model.hold[w.stream[e]] * 1e-3)
end

"""
    _check_history(h, now::Int; ended::Bool) -> Vector{String}

What breaks, in the history `h` of a run at step `now`, the promise that each *Entry*'s rows
cover every step, one after the other, from step 0, each holding a step or more, its progress
finite and not negative, its events and repetitions never going back, and the last ending at
`now` where the run has `ended`, at or past it where its values still hold; empty where
nothing does.
"""
function _check_history(h, now::Int; ended::Bool)
    broken = String[]
    for e in unique(h.entry)
        rows = findall(==(e), h.entry)
        at = 0
        for (i, r) in enumerate(rows)
            h.start[r] == at ||
                push!(broken, "Entry $e, row $i starts at $(h.start[r]), not $at")
            h.steps_held[r] >= 1 ||
                push!(broken, "Entry $e, row $i holds $(h.steps_held[r])")
            at = h.start[r] + h.steps_held[r]
            (isfinite(h.progress[r]) && h.progress[r] >= 0) ||
                push!(broken, "Entry $e, row $i: progress $(h.progress[r])")
            if i > 1
                h.event[r] > h.event[rows[i - 1]] ||
                    push!(broken, "Entry $e, row $i: event")
                h.repetition[r] >= h.repetition[rows[i - 1]] ||
                    push!(broken, "Entry $e, row $i: repetition")
            end
        end
        (ended ? at == now : at >= now) ||
            push!(broken, "Entry $e's rows end at $at, the run at $now")
    end
    return broken
end

"""
The chip of the workload tests, `(; chip, catalog, models, chip_power)`: its models, by
code, with `lite` as given, and its power set up with them, compiled from `document`.
`nominal` gives the clocks `CA` and `CB` their nominal frequencies, in Hz; left out, they
have none.
"""
function _workload_power(lite=CMOSDynamic(); nominal=nothing, document=_WORKLOAD_CHIP)
    if nominal !== nothing
        CA, CB = nominal
        document *= "clock_domains: {CA: {nominal: $(CA)}, CB: {nominal: $(CB)}}\n"
    end
    (; chip, catalog) = compile_chip(
        parse_config(document), parse_floorplan(_WORKLOAD_FLOORPLAN)
    )
    leakage = ExponentialStaticLaw(;
        icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0
    )
    library = Dict(
        :cmos => PowerModel(CMOSDynamic(), leakage), :lite => PowerModel(lite, leakage)
    )
    models = align(catalog, PowerModelType, library)
    return (; chip, catalog, models, chip_power=build_power(chip, models))
end

"""The *Streams* of `pairs`, by name, aligned for the chip of `fixture`."""
_streams(fixture, pairs) = resolve_workload_streams(fixture.catalog, pairs)

"""The workloads `pairs`, *Streams* by name, set up on the chip of `fixture`."""
function _workload_on(fixture, pairs; kw...)
    return build_workload(fixture.chip, fixture.models, _streams(fixture, pairs); kw...)
end

"""
The workloads `pairs`, *Streams* by name, run on the chip of `fixture` with no power, `F`
one number or each clock domain's frequency by code.
"""
function _dry_run_on(fixture, pairs; F, kw...)
    return dry_run(
        fixture.chip,
        fixture.models,
        _streams(fixture, pairs);
        F=_aligned_clocks(fixture, F),
        kw...,
    )
end

"""
`F`, each clock domain's frequency by code (`CA` 1, `CB` 2), aligned for the chip of
`fixture`, as `dry_run` on a chip takes it; one number as it is.
"""
function _aligned_clocks(fixture, F::AbstractVector)
    names = declared_symbols(fixture.catalog, ClockDomain)
    return align(fixture.catalog, ClockDomain, Dict(zip(names, F)))
end
_aligned_clocks(fixture, F::Real) = F

"""The workloads `pairs`, *Streams* by name, built by hand for `fixture`'s chip."""
function _instantiate_on(fixture, pairs; kw...)
    return build_workload_models(
        fixture.chip, fixture.models, _streams(fixture, pairs); kw...
    )
end

# Three values whose `ceq` reads as a share of the range: busy 1, half 0.4, quiet 0. A step's
# value, read through `ceq`, is then the mix of what it held.
const _BUSY, _HALF, _QUIET = CMOSActivity(1.0, 0.0, 0.0),
CMOSActivity(0.4, 0.0, 0.0),
CMOSActivity(0.0, 0.0, 0.0)

# A step's value checked exactly: to a millionth of the range, below any power model's
# accuracy and above floating-point rounding, so that a correct implementation passes and a
# lost or misplaced piece fails.
const _EXACT = 1e-6

"""Run `sequences` alone, one clock domain each unless `clocks` says, the quiet value idle."""
function _run_alone(sequences; streams=[1], clocks=[[1]], F=[1e9], dt=1e-3, steps=50, kw...)
    trace = TraceData(sequences; idle=_QUIET)
    return dry_run(trace, streams, clocks; F, dt, steps, kw...)
end

"""Each step's value of `entry`, as `ceq`, over the steps the run took."""
function _step_values(run, entry=1)
    h = only(history(run))
    v = fill(NaN, run.now)
    for r in eachindex(h.entry), s in h.start[r] .+ (0:(h.steps_held[r] - 1))
        h.entry[r] == entry && s < run.now && (v[s + 1] = h.ceq[r])
    end
    return v
end

"""
The exact mean over each of `n` steps of `dt` of `pieces`, `duration => ceq`, repeated for
ever from `t0`, `0` before it.
"""
function _exact_means(pieces, n, dt; t0=0.0)
    period = sum(first, pieces)
    return map(1:n) do k
        a, b = (k - 1) * dt, k * dt
        s, total = t0 + max(0, floor((a - t0) / period)) * period, 0.0
        while s < b
            for (d, v) in pieces
                total += max(0.0, min(b, s + d) - max(a, s)) * v
                s += d
            end
        end
        return total / dt
    end
end

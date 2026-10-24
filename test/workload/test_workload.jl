# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: parse_config, parse_floorplan
using CalvanaEngine.Compile: compile
using CalvanaEngine.Catalog: align, tiles
using CalvanaEngine.Vocabulary: ClockDomain, PowerModelType, VoltageDomain
using CalvanaEngine.Power:
    AbstractActivity,
    AbstractDynamicModel,
    CMOSActivity,
    CMOSDynamic,
    ExponentialLeakageLaw,
    PowerModel,
    dynamic_channels,
    dynamic_power!,
    instantiate,
    power
using CalvanaEngine.Workload:
    AbstractWorkloadModel,
    SampleLibrary,
    ShapedGaussian,
    TraceData,
    ChipWorkload,
    Seconds,
    activity_values,
    entries,
    history,
    next_input!,
    report,
    reset!,
    workload
using Test

# CORE_0 and CORE_1 share a voltage domain and run on two clocks; CORE_2 is on a voltage domain
# of its own, under a second power model. COMPUTE drives the first two, so it runs on two
# clocks; MEMORY drives CORE_0 and CORE_2, so its one clock feeds two power models.
const _WORKLOAD_CHIP = """
    vocabulary:
      voltage_domains: [VA, VB]
      clock_domains: [CA, CB]
      power_models: [cmos, lite]
    materials:
      silicon: {conductivity: 150, density: 2330, specific_heat: 700}
      air: {conductivity: 1000, density: .inf, specific_heat: .inf}
    stack:
      - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
      - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
    tree:
      - socket: S0
        contains:
          - {block: CORE_0, voltage_domain: VA, clock_domain: CA, power_model: cmos}
          - {block: CORE_1, voltage_domain: VA, clock_domain: CB, power_model: cmos}
          - {block: CORE_2, voltage_domain: VB, clock_domain: CA, power_model: lite}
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
    return _SteadyBuilt(w, setup.stream, zeros(Int, length(setup.stream)), setup)
end
CalvanaEngine.Workload.rewind!(w::_SteadyBuilt, e::Int) = (w.done[e]=0; w)
function CalvanaEngine.Workload.next_quantum!(w::_SteadyBuilt, e::Int, F, V)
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

"""The chip of the workload tests, its power set up with `lite` as given."""
function _workload_power(lite=CMOSDynamic())
    (; chip, catalog) = compile(
        parse_config(_WORKLOAD_CHIP), parse_floorplan(_WORKLOAD_FLOORPLAN)
    )
    leakage = ExponentialLeakageLaw(;
        icc=2e4, vexp=1.0, vbase=2.0, vnom=0.8, vstep=0.1, tbase=2.0, tnom=318.0, tstep=20.0
    )
    library = Dict(
        :cmos => PowerModel(CMOSDynamic(), leakage), :lite => PowerModel(lite, leakage)
    )
    activities = [
        :COMPUTE => vcat(tiles(catalog, "/S0/CORE_0"), tiles(catalog, "/S0/CORE_1")),
        :MEMORY => vcat(tiles(catalog, "/S0/CORE_0"), tiles(catalog, "/S0/CORE_2")),
    ]
    power_models_by_code = align(catalog, PowerModelType, library)
    return power(chip, power_models_by_code; activities), catalog
end

@testset "workload" begin
    chip_power, catalog = _workload_power()
    V = [something(v) for v in align(catalog, VoltageDomain, Dict(:VA => 0.8, :VB => 0.9))]
    F = [something(f) for f in align(catalog, ClockDomain, Dict(:CA => 2e9, :CB => 1e9))]
    dt = 1e-3
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(2e-10, 0.0, 0.5)

    @testset "the Channels the tests rely on" begin
        @test dynamic_channels(chip_power) == (
            activity=[1, 1, 2, 2],
            voltage=[1, 1, 1, 2],
            clock=[1, 2, 1, 1],
            model=[1, 1, 1, 2],
        )
    end

    @testset "an Entry per Stream and clock; each Entry feeds its Stream's Channels" begin
        steady = _Steady(busy, [5, 5], 10)
        wl = workload(chip_power, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate)
        @test wl isa ChipWorkload
        @test sprint(show, wl) == "ChipWorkload: 1 workload, 2 Streams, 3 Entries"
        b = only(wl.bound)
        @test b.stream == [1, 1, 2] && b.clock == [1, 2, 1]
        @test next_input!(wl, F, V, 100, dt) == 5
        cmos, lite = activity_values(wl)
        @test cmos == [busy, busy, busy] && lite == [busy]
    end

    @testset "values reach power, through each Channel's own model" begin
        two = workload(
            chip_power,
            [
                _Steady(busy, [5], 10) => [:COMPUTE => (multiclock=:duplicate,)],
                _Steady(quiet, [3], 10) => [:MEMORY],
            ],
        )
        next_input!(two, F, V, 100, dt)
        @test activity_values(two) == ([busy, busy, quiet], [quiet])
        p = dynamic_power!(chip_power, V, F, activity_values(two))
        cmos(v, f, a) = v^2 * (f * a.ceq + a.coff) + a.pact
        @test p ≈ [
            cmos(V[1], F[1], busy),
            cmos(V[1], F[2], busy),
            cmos(V[1], F[1], quiet),
            cmos(V[2], F[1], quiet),
        ] rtol = 1e-14
    end

    @testset "the steps returned are the fewest any Entry holds, and at most steps_left" begin
        two = workload(
            chip_power,
            [_Steady(busy, [5], 10) => [:COMPUTE], _Steady(quiet, [3], 10) => [:MEMORY]];
            multiclock=:duplicate,
        )
        @test next_input!(two, F, V, 100, dt) == 3    # MEMORY's 3, COMPUTE's 5
        @test next_input!(two, F, V, 100, dt) == 2    # COMPUTE's last 2; MEMORY rewritten
        @test [b.held for b in two.bound] == [[0, 0], [1]]
        @test next_input!(two, F, V, 2, dt) == 1      # MEMORY's last 1, COMPUTE capped at 2
        @test [b.held for b in two.bound] == [[1, 1], [0]]
    end

    @testset "the history: one row per Entry written, with its event's account and values" begin
        wl = workload(
            chip_power,
            [_Steady(busy, [4, 2], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        next_input!(wl, F, V, 100, dt)
        next_input!(wl, F, V, 100, dt)
        h = only(history(wl))
        @test h.event == [1, 1, 1, 2]
        @test h.entry == [1, 2, 3, 3] && h.state == fill(:run, 4)
        @test only(entries(wl)).stream == [:COMPUTE, :COMPUTE, :MEMORY]
        @test only(entries(wl)).clock == [1, 2, 1]
        @test h.start == [0, 0, 0, 2] && h.steps_held == [4, 4, 2, 2]
        @test h.progress ≈ [4, 4, 2, 2] .* dt && h.nominal_progress == h.progress
        @test h.ceq == fill(1e-9, 4) && h.pact == zeros(4)
    end

    @testset "each Entry's rows cover every step, with no gap, whatever it holds" begin
        trace = TraceData([[0.0025 => busy, 0.001 => quiet], [0.004 => quiet]]; idle=quiet)
        library = SampleLibrary(
            [(
                value=busy,
                cycles=ShapedGaussian(3e6, 0.3, 2e6),
                weight=ShapedGaussian(1, 0, 0),
            )];
            length=4,
            idle=quiet,
        )
        for (w, at_end, multiclock, until) in (
            (trace, :hold, :duplicate, :last),
            (trace, :idle, :link, :last),
            (trace, :restart, :duplicate, 3),
            (trace, :restart_together, :duplicate, :limit),
            (library, :idle, :link, :last),
            (library, :restart, :duplicate, :limit),
        )
            wl = workload(
                chip_power,
                [w => [:COMPUTE, :MEMORY]];
                multiclock,
                at_end,
                until,
                seed=2,
                nominal_frequency=F,
            )
            ended = false
            for _ in 1:40
                ended = iszero(next_input!(wl, F, V, 3, dt))
                ended && break
            end
            @test isempty(_check_history(only(history(wl)), wl.now; ended))
        end
    end

    @testset "the reports are live" begin
        wl = workload(
            chip_power,
            [_Steady(busy, [4, 2], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        live = only(report(wl))
        next_input!(wl, F, V, 100, dt)
        @test live.progress ≈ [4, 4, 2] .* dt && live.nominal_progress == live.progress
        @test isnothing(live.model)
    end

    @testset "until = :first: a Stream's end ends the run, 0 is returned" begin
        wl = workload(
            chip_power,
            [_Steady(busy, [1, 3], 2) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            until=:first,
        )
        @test next_input!(wl, F, V, 100, dt) == 1
        @test next_input!(wl, F, V, 100, dt) == 1
        @test next_input!(wl, F, V, 100, dt) == 0     # COMPUTE has had its 2 events
    end

    @testset "reset! restarts every workload and clears the history" begin
        wl = workload(
            chip_power,
            [_Steady(busy, [1, 3], 2) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
        while next_input!(wl, F, V, 100, dt) > 0
        end
        @test reset!(wl) === wl
        @test all(isempty, only(history(wl)))
        @test next_input!(wl, F, V, 100, dt) == 1
        @test only(history(wl)).entry == [1, 2, 3]
    end

    @testset "no allocation where no history is recorded" begin
        wl = workload(
            chip_power,
            [_Steady(busy, [4, 2], 10^9) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            record=false,
        )
        next_input!(wl, F, V, 100, dt)
        @test (@allocated next_input!(wl, F, V, 100, dt)) == 0
        @test all(isempty, only(history(wl)))
    end

    @testset "a Stream that is no Activity, run twice, or run by none, is refused" begin
        steady = _Steady(busy, [5, 5, 5], 10)
        @test_throws "the Streams `:CACHE` are no Activity" workload(
            chip_power, [steady => [:COMPUTE, :MEMORY, :CACHE]]; multiclock=:duplicate
        )
        @test_throws "the Streams `:MEMORY` are run twice" workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY], steady => [:MEMORY]];
            multiclock=:duplicate,
        )
        @test_throws "the Streams `:MEMORY` are run by no workload" workload(
            chip_power, [steady => [:COMPUTE]]; multiclock=:duplicate
        )
    end

    @testset "a Stream on two clocks needs multiclock" begin
        steady = _Steady(busy, [5, 5], 10)
        @test_throws "the Streams `:COMPUTE` (clock domains 1, 2) run on more than one clock" workload(
            chip_power, [steady => [:COMPUTE, :MEMORY]]
        )
        @test_throws "the default `multiclock` is :spread; give one of :duplicate, :link" workload(
            chip_power, [steady => [:COMPUTE, :MEMORY]]; multiclock=:spread
        )
        @test_throws "`:COMPUTE`'s `multiclock` is :spread" workload(
            chip_power, [steady => [:COMPUTE => (multiclock=:spread,), :MEMORY]]
        )
    end

    @testset "a power model reading another Activity type is refused, naming both" begin
        switched, _ = _workload_power(_Switch())
        @test_throws "the Stream `:MEMORY` drives _Switch, which reads _SwitchActivity; its " *
            "workload writes CMOSActivity" workload(
            switched,
            [_Steady(busy, [5, 5], 10) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        )
    end

    @testset "the manager keeps each Stream's flag and idle value, and each Entry's clock" begin
        steady = _Steady(busy, [5, 5], 10)
        wl = workload(
            chip_power, [steady => [:COMPUTE => (multiclock=:link, idle=quiet), :MEMORY]]
        )
        b = only(wl.bound)
        @test (b.workload.setup.nstreams, b.workload.setup.stream) == (2, [1, 1, 2])
        @test only(entries(wl)).clock == [1, 2, 1]
        @test b.waits.linked == [[1, 2], Int[]]                       # COMPUTE linked
        @test b.idle == [quiet, CMOSActivity(0.0, 0.0, 0.0)]          # the model's default
    end

    @testset "every Stream needs an idle value, its own or its workload's" begin
        bare = TraceData([[0.002 => busy], [0.002 => busy]])
        @test_throws "the Streams `:COMPUTE`, `:MEMORY` have no idle value" workload(
            chip_power, [bare => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        @test_throws "the Streams `:MEMORY` have no idle value" workload(
            chip_power, [bare => [:COMPUTE => (idle=quiet,), :MEMORY]]; multiclock=:link
        )
        trace = TraceData([[0.002 => busy], [0.002 => busy]]; idle=quiet)
        wl = workload(chip_power, [trace => [:COMPUTE, :MEMORY]]; multiclock=:link)
        @test next_input!(wl, F, V, 100, dt) == 2      # open-loop: nothing to wait for
        @test only(wl.bound).workload.trace.idle == quiet
    end

    @testset "an idle value of the wrong type, or a setting of no name, is refused" begin
        steady = _Steady(busy, [5, 5], 10)
        @test_throws "the idle value of `:COMPUTE` is a _SwitchActivity, its workload writes " *
            "CMOSActivity" workload(
            chip_power,
            [steady => [:COMPUTE => (idle=_SwitchActivity(1e-9),), :MEMORY]];
            multiclock=:link,
        )
        @test_throws "the Stream `:COMPUTE` is given `idel`; a Stream's settings are" workload(
            chip_power,
            [steady => [:COMPUTE => (idel=quiet,), :MEMORY]];
            multiclock=:duplicate,
        )
        @test_throws "a Stream is given as \"COMPUTE\"" workload(
            chip_power, [steady => ["COMPUTE", :MEMORY]]; multiclock=:duplicate
        )
    end

    @testset "a workload built by hand is the one the stage builds, given the same seed" begin
        steady = _Steady(busy, [5, 5], 10)
        by_hand = instantiate(steady, chip_power, [:COMPUTE, :MEMORY]; seed=7)
        staged = workload(
            chip_power, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, seed=7
        )
        @test by_hand.setup == only(staged.bound).workload.setup
        # By hand, a workload need not run every Stream.
        @test instantiate(steady, chip_power, [:MEMORY]).setup.stream == [1]
    end

    @testset "a model is told its Entries' Streams and its seed, and nothing of the chip" begin
        # A model was once handed each Entry's clock, nominal frequency, `multiclock` and idle
        # value, the manager's, which no model read.
        steady = _Steady(busy, [5, 5], 10)
        staged = workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            nominal_frequency=[2e9, 1e9],
            seed=3,
        )
        setup = only(staged.bound).workload.setup
        @test keys(setup) == (:nstreams, :stream, :seed)
        @test setup.stream == [1, 1, 2]    # COMPUTE on two clocks: two cursors of Stream 1
    end

    @testset "at_end = :restart: an Entry starts its sequence again, the run going on" begin
        steady = _Steady(busy, [1, 3], 2)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=:limit,
        )
        @test [next_input!(wl, F, V, 100, dt) for _ in 1:3] == [1, 1, 1]
        b = only(wl.bound)
        @test b.repetition == [2, 2, 1] && b.ended == [1, 1, 0]
        h = only(history(wl))
        @test h.repetition[h.event .== 3] == [2, 2]
    end

    @testset "until = n: the run ends once every Stream has reached its end n times" begin
        steady = _Steady(busy, [1, 3], 2)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=2,
        )
        steps = 0
        while (n = next_input!(wl, F, V, 100, dt)) > 0
            steps += n
        end
        @test steps == 12                   # MEMORY's two sequences of 6 steps
        @test only(wl.bound).ended[3] == 2
    end

    @testset "at_end = :hold, until = :last: the first to end holds until the last ends" begin
        steady = _Steady(busy, [1, 3], 2)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:hold,
            until=:last,
        )
        steps = 0
        while (n = next_input!(wl, F, V, 100, dt)) > 0
            steps += n
        end
        @test steps == 6
        @test first(activity_values(wl)) == [busy, busy, busy]
    end

    @testset "at_end = :idle: an ended Stream's Channels take its idle value" begin
        steady = _Steady(busy, [1, 3], 2)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE => (at_end=:idle, idle=quiet), :MEMORY]];
            multiclock=:duplicate,
            until=:last,
        )
        foreach(_ -> next_input!(wl, F, V, 100, dt), 1:3)
        @test activity_values(wl) == ([quiet, quiet, busy], [busy])
    end

    @testset "at_end = :restart_together: ended Streams idle, then all start again at once" begin
        steady = _Steady(busy, [1, 3], 2)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]];
            multiclock=:duplicate,
            at_end=:restart_together,
            until=:limit,
        )
        foreach(_ -> next_input!(wl, F, V, 100, dt), 1:3)
        @test first(activity_values(wl)) == [quiet, quiet, busy]      # COMPUTE waits
        @test next_input!(wl, F, V, 100, dt) == 3                     # MEMORY's last event
        @test next_input!(wl, F, V, 100, dt) == 1                     # all start again
        b = only(wl.bound)
        @test b.repetition == [2, 2, 2] && !any(b.waiting)
        @test first(activity_values(wl)) == [busy, busy, busy]
    end

    @testset "at_end and until: their values refused" begin
        steady = _Steady(busy, [1, 3], 2)
        run(; kw...) = workload(
            chip_power, [steady => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, kw...
        )
        @test_throws "the default `at_end` is :spin" run(; at_end=:spin)
        @test_throws "`until` is 0" run(; until=0)
        @test_throws "`until` is :never" run(; until=:never)
    end

    @testset "reset! rewinds every Entry, restarts the repetitions, and allocates nothing" begin
        steady = _Steady(busy, [1, 3], 10^9)
        wl = workload(
            chip_power,
            [steady => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
            at_end=:restart,
            until=:limit,
            record=false,
        )
        foreach(_ -> next_input!(wl, F, V, 100, dt), 1:5)
        reset!(wl)
        @test only(wl.bound).repetition == [1, 1, 1]
        @test only(wl.bound).workload.done == zeros(Int, 3)
        foreach(_ -> next_input!(wl, F, V, 100, dt), 1:5)
        @test (@allocated reset!(wl)) == 0
    end
end

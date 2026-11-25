# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Uses the chip, `_workload_power` and `_Switch` of `workload_setup.jl`.
include("workload_setup.jl")

using CalvanaEngine.Catalog: Aligned
using CalvanaEngine.Power: CMOSActivity, dynamic_power!, instantiate
using CalvanaEngine.Workload:
    AbstractRequirement,
    AbstractWorkloadModel,
    AllOf,
    AnyOf,
    ChipWorkload,
    Cycles,
    SampleLibrary,
    Seconds,
    ShapedGaussian,
    Quantum,
    TraceData,
    activity_values,
    amount,
    as_trace,
    frozen_trace,
    dry_run,
    entries,
    history,
    next_input!,
    next_quantum!,
    report,
    requirement_type,
    reset!,
    rewind!,
    service_rate,
    validate_workload_model,
    build_workload
using Random: Random, AbstractRNG, MersenneTwister, Xoshiro
using Test

"""A workload model whose *Quanta* are of another *Activity* type than it names."""
struct _Mistyped <: AbstractWorkloadModel end

CalvanaEngine.Power.activity_type(::_Mistyped) = CMOSActivity
CalvanaEngine.Workload.requirement_type(::_Mistyped) = Seconds
CalvanaEngine.Workload.rewind!(w::_Mistyped, e::Int) = w
function CalvanaEngine.Workload.next_quantum!(::_Mistyped, e::Int)
    return _SwitchActivity(1e-9) => Seconds(1e-3)
end

"""A workload model written as models once were, told the frequency and the voltages."""
struct _ToldTheClock <: AbstractWorkloadModel end

CalvanaEngine.Power.activity_type(::_ToldTheClock) = CMOSActivity
CalvanaEngine.Workload.requirement_type(::_ToldTheClock) = Seconds
CalvanaEngine.Workload.rewind!(w::_ToldTheClock, e::Int) = w
function CalvanaEngine.Workload.next_quantum!(::_ToldTheClock, e::Int, F, V)
    return CMOSActivity(1e-9, 0.0, 0.0) => Seconds(F > 1e9 ? 1e-3 : 2e-3)
end

"""A workload model that names no *Activity* type."""
struct _Nameless <: AbstractWorkloadModel end

"""A workload model whose every sequence is of no length."""
struct _Empty <: AbstractWorkloadModel end

CalvanaEngine.Power.activity_type(::_Empty) = CMOSActivity
CalvanaEngine.Workload.requirement_type(::_Empty) = Seconds
CalvanaEngine.Workload.rewind!(w::_Empty, e::Int) = w
CalvanaEngine.Workload.next_quantum!(::_Empty, e::Int) = nothing

"""An *Activity* value holding a reference, not stored inline."""
struct _Boxed <: CalvanaEngine.Power.AbstractActivity
    levels::Vector{Float64}
end

"""An *Activity* value of one power level, which the default mix cannot average."""
struct _Level <: CalvanaEngine.Power.AbstractActivity
    level::Int
end

"""The same, with a mix of its own: the level held longest."""
struct _OwnLevel <: CalvanaEngine.Power.AbstractActivity
    level::Int
end

function CalvanaEngine.Power.combine_activities(
    v::Tuple{Vararg{_OwnLevel}}, w::Tuple, ::Real
)
    return v[argmax(w)]
end

"""An *Activity* value holding a reference, a `String`, with a mix of its own."""
struct _Tagged <: CalvanaEngine.Power.AbstractActivity
    ceq::Float64
    tag::String
end

"""The value held longest, the first of those held as long."""
function CalvanaEngine.Power.combine_activities(v::Tuple{Vararg{_Tagged}}, w::Tuple, ::Real)
    return v[argmax(w)]
end

"""
A workload model of `_Tagged` values: three *Quanta* a sequence, `q1` to `q3`, of 1.5 ms each
on *Stream* 1 and 3 ms each on *Stream* 2.
"""
struct _TaggedSteps <: AbstractWorkloadModel
    done::Vector{Int}
    stream::Vector{Int}
end

_TaggedSteps() = _TaggedSteps(Int[], Int[])
CalvanaEngine.Power.activity_type(::_TaggedSteps) = _Tagged
CalvanaEngine.Workload.idle_activity(::_TaggedSteps) = _Tagged(0.0, "idle")
CalvanaEngine.Workload.requirement_type(::_TaggedSteps) = Seconds
function CalvanaEngine.Power.instantiate(::_TaggedSteps, setup)
    return _TaggedSteps(zeros(Int, length(setup.sequence)), collect(setup.sequence))
end
CalvanaEngine.Workload.rewind!(w::_TaggedSteps, e::Int) = (w.done[e]=0; w)
function CalvanaEngine.Workload.next_quantum!(w::_TaggedSteps, e::Int)
    w.done[e] < 3 || return nothing
    q = w.done[e] += 1
    return _Tagged(Float64(q), "q$(q)") => Seconds(1.5e-3 * w.stream[e])
end

"""A distribution that always draws `x`."""
struct _Exactly
    x::Float64
end

Random.rand(::AbstractRNG, d::Random.SamplerTrivial{_Exactly}) = d[].x
Base.minimum(d::_Exactly) = d.x

"""A distribution that says nothing of the least value it draws."""
struct _Unbounded end

Random.rand(::AbstractRNG, ::Random.SamplerTrivial{_Unbounded}) = 1.0

"""A distribution above `low` with no bound above, drawing through a plain method of `rand`."""
struct _Above
    low::Float64
end

Random.rand(rng::AbstractRNG, d::_Above) = d.low + rand(rng)
Base.minimum(d::_Above) = d.low
Base.maximum(::_Above) = Inf

"""A workload model whose *Quanta* alternate between two values and requirements."""
struct _Alternating{A,B} <: AbstractWorkloadModel
    first::Pair{CMOSActivity,A}
    second::Pair{CMOSActivity,B}
    given::Vector{Int}
end

function _Alternating(a::CMOSActivity, b::CMOSActivity, ra, rb)
    return _Alternating(a => ra, b => rb, zeros(Int, 4))
end

CalvanaEngine.Power.activity_type(::_Alternating) = CMOSActivity
CalvanaEngine.Workload.idle_activity(w::_Alternating) = w.second.first
CalvanaEngine.Workload.requirement_type(::_Alternating{A,B}) where {A,B} = Union{A,B}
CalvanaEngine.Workload.rewind!(w::_Alternating, e::Int) = (w.given[e]=0; w)
function CalvanaEngine.Workload.next_quantum!(w::_Alternating, e::Int)
    w.given[e] += 1
    return isodd(w.given[e]) ? w.first : w.second
end

"""A workload model whose *Entries* of one *Stream* are given different *Quanta*: `odd` to the
odd *Entries*, `even` to the even."""
struct _ByEntry <: AbstractWorkloadModel
    odd::CMOSActivity
    even::CMOSActivity
end

CalvanaEngine.Power.activity_type(::_ByEntry) = CMOSActivity
CalvanaEngine.Workload.idle_activity(w::_ByEntry) = w.even
CalvanaEngine.Workload.requirement_type(::_ByEntry) = Seconds
CalvanaEngine.Workload.rewind!(w::_ByEntry, e::Int) = w
function CalvanaEngine.Workload.next_quantum!(w::_ByEntry, e::Int)
    return (isodd(e) ? w.odd : w.even) => Seconds(1e-3)
end

"""
A workload model of two *Streams*: four *Quanta* of `lead` on the first, and four of `follow`
on the second, the `k`-th of the second waiting for the first to have served `k`. Its barriers
name *Streams*, never *Entries*, as a model written without a chip does.
"""
struct _Follower{L<:AbstractRequirement} <: AbstractWorkloadModel
    lead::Pair{CMOSActivity,L}
    follow::Pair{CMOSActivity,Seconds}
    stream::Vector{Int}
    given::Vector{Int}
end

_Follower(lead, follow) = _Follower(lead, follow, Int[], Int[])

function CalvanaEngine.Power.instantiate(w::_Follower, setup)
    return _Follower(
        w.lead, w.follow, collect(Int, setup.sequence), zeros(Int, length(setup.sequence))
    )
end
CalvanaEngine.Power.activity_type(::_Follower) = CMOSActivity
CalvanaEngine.Workload.idle_activity(w::_Follower) = w.follow.first
CalvanaEngine.Workload.requirement_type(::_Follower{L}) where {L} = Union{L,Seconds}
function CalvanaEngine.Workload.barrier_type(::_Follower)
    return Union{Tuple{},Tuple{Pair{Int,Int}}}
end
CalvanaEngine.Workload.rewind!(w::_Follower, e::Int) = (w.given[e]=0; w)
function CalvanaEngine.Workload.next_quantum!(w::_Follower, e::Int)
    w.given[e] >= 4 && return nothing
    k = (w.given[e] += 1)
    w.stream[e] == 1 && return Quantum(w.lead.first, w.lead.second)
    return Quantum(w.follow.first, w.follow.second, (1 => k,))
end

"""
An *Activity* whose power is `V² min(F, knee) ceq`, its switching capped by a knee: not linear
in its fields, so its values are combined for the frequency they are held at.
"""
struct _Capped <: CalvanaEngine.Power.AbstractActivity
    "The capacitance switched per cycle, in F, up to the knee."
    ceq::Float64
    "The frequency, in Hz, above which no more is switched."
    knee::Float64
end

function CalvanaEngine.Power.combine_activities(
    values::Tuple{Vararg{_Capped}}, weights::Tuple, F::Real
)
    F > 0 || return first(values)
    busy = sum(w * min(F, x.knee) * x.ceq for (x, w) in zip(values, weights))
    return _Capped(busy / sum(weights) / F, F)
end

"""
Serve *Entry* 1 of the built workload model `w` without the manager, in exact time, for `steps`
steps of `dt`, step `k` (from 0) at the frequency `F(k)`; return each step's mean `ceq`, the
progress of the whole run at the nominal frequency `nominal`, and the requirement types drawn.
"""
function _served_exactly(w, F, steps::Int, dt::Float64, nominal::Float64)
    ceq, progress, kinds = zeros(steps), 0.0, Set{Type}()
    value, requirement = next_quantum!(w, 1)
    left = amount(requirement)
    for k in 0:(steps - 1)
        room = dt
        while room > 0
            rate = service_rate(requirement, F(k))
            finish = left / rate
            τ = min(room, finish)
            ceq[k + 1] += τ * value.ceq / dt
            progress += τ * rate / service_rate(requirement, nominal)
            if finish <= room
                push!(kinds, typeof(requirement))
                value, requirement = next_quantum!(w, 1)
                left = amount(requirement)
            else
                left -= τ * rate
            end
            room -= τ
        end
    end
    return ceq, progress, kinds
end

"""
Run `phases` as *Stream* `:MEMORY`, on one clock, `:COMPUTE` holding `quiet` beside it, until
the run ends or `calls` calls; return `:MEMORY`'s rows, `(steps held, value)`, and the run.
"""
function _events(phases; quiet, steps_left=10^6, calls=10^4, at_end=:hold, idle=quiet)
    fixture = _workload_power()
    (; chip_power) = fixture
    trace = TraceData([phases, [Inf => quiet]]; idle)
    wl_manager = _workload_on(
        fixture, [trace => [:MEMORY, :COMPUTE]]; multiclock=:duplicate, at_end, until=:first
    )
    for _ in 1:calls
        iszero(next_input!(wl_manager, [2e9, 1e9], [0.8, 0.9], steps_left, 1e-3)) && break
    end
    h = only(history(wl_manager))
    return [(h.steps_held[r], h.ceq[r]) for r in eachindex(h.entry) if h.entry[r] == 1],
    wl_manager
end

@testset "workload models" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    cmos(v, f, a) = v^2 * (f * a.ceq + a.coff) + a.pact
    events(phases; kw...) = first(_events(phases; quiet, kw...))

    @testset "TraceReplay: phases in order, then the end" begin
        @test events([0.003 => busy, 0.002 => quiet]) == [(3, busy.ceq), (2, quiet.ceq)]
        w = instantiate(TraceData([[0.003 => busy]]), (; nsequences=1, sequence=[1]))
        @test requirement_type(w) === Seconds
    end

    @testset "TraceReplay: ten phases of 2.5 ms at steps of 1 ms take 25 steps" begin
        phases = [0.0025 => (isodd(k) ? busy : quiet) for k in 1:10]
        @test sum(first, events(phases)) == 25
    end

    @testset "TraceReplay: phases shorter than a step are mixed, keeping their energy" begin
        rows, wl_manager = _events([0.0003 => busy, 0.0002 => quiet, 0.0005 => busy]; quiet)
        ((n, ceq),) = rows
        @test n == 1
        # Each piece is weighted by its exact time: what is left is floating-point rounding.
        within = 1e-12
        @test ceq ≈ 0.8e-9 + 0.2e-10 rtol = within
        h = only(history(wl_manager))
        r = findfirst(==(1), h.entry)
        mixed = CMOSActivity(h.ceq[r], h.coff[r], h.pact[r])
        energy = (0.0008 * cmos(0.8, 2e9, busy) + 0.0002 * cmos(0.8, 2e9, quiet))
        @test 1e-3 * cmos(0.8, 2e9, mixed) ≈ energy rtol = within
    end

    @testset "a step mixes its values at its Entry's frequency, alone and where it may wait" begin
        # Half a step each of knees 25 and 0.625 GHz: at 2 GHz they switch at a mean
        # (2 + 0.625) / 2 GHz, at 1 GHz at (1 + 0.625) / 2. Combined field by field instead,
        # the mean knee, 12.8 GHz, caps neither, and the step switches at the whole clock.
        fast, slow = _Capped(1e-9, 25e9), _Capped(1e-9, 0.625e9)
        switching(F) = (min(F, 25e9) + min(F, 0.625e9)) / 2 * 1e-9
        alone = TraceData([[fast => Seconds(5e-4), slow => Seconds(5e-4)]]; idle=slow)
        waits = TraceData(
            [
                [Quantum(fast, Seconds(5e-4), (2 => 0,)), Quantum(slow, Seconds(5e-4))],
                [Quantum(slow, Seconds(1e-3), (1 => 0,))],
            ];
            idle=slow,
        )
        for F in (2e9, 1e9), (w, clocks) in ((alone, [[1]]), (waits, [[1], [1]]))
            h = only(
                history(
                    dry_run(w, [1, 2][1:length(clocks)], clocks; F=[F], dt=1e-3, steps=1)
                ),
            )
            r = findfirst(==(1), h.entry)
            @test min(F, h.knee[r]) * h.ceq[r] ≈ switching(F) rtol = 1e-12
        end
    end

    @testset "TraceReplay: an event cut by steps_left is continued" begin
        rows = events([0.010 => busy, 0.001 => quiet]; steps_left=3)
        @test first.(rows) == [3, 3, 3, 1, 1]
        @test last.(rows) == [busy.ceq, busy.ceq, busy.ceq, busy.ceq, quiet.ceq]
    end

    @testset "TraceReplay: Inf holds for ever, and 0 is served at once" begin
        rows = events([0.0 => quiet, Inf => busy]; steps_left=7, calls=3)
        @test rows == fill((7, busy.ceq), 3)
    end

    @testset "the step a Stream ends within is not filled with its tail alone" begin
        # Half a step of busy, then what at_end gives: its last value, or its idle value.
        @test events([0.0025 => busy]) == [(2, busy.ceq), (1, busy.ceq)]
        rows = events([0.0025 => busy]; at_end=:idle, idle=quiet)
        @test first.(rows) == [2, 1] && last(rows)[2] ≈ (busy.ceq + quiet.ceq) / 2
        rows = events([0.0025 => busy, 0.001 => quiet]; at_end=:restart, calls=4)
        @test last.(rows)[2] ≈ (busy.ceq + quiet.ceq) / 2     # the tail, then the restart
    end

    @testset "TraceReplay: every Entry of a Stream replays it in the same time" begin
        fixture = _workload_power()
        (; chip_power) = fixture
        trace = TraceData([[0.002 => busy, 0.0015 => quiet], [0.004 => quiet]]; idle=quiet)
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        next_input!(wl_manager, [2e9, 1e9], [0.8, 0.9], 100, 1e-3)
        h = only(history(wl_manager))
        @test h.steps_held[1:2] == [2, 2] && h.ceq[1:2] == [busy.ceq, busy.ceq]
        @test only(report(wl_manager)).progress[1:2] ≈ [0.002, 0.002]
    end

    @testset "TraceReplay: an Entry rewound gives its sequence again" begin
        w = instantiate(
            TraceData([[0.002 => busy, 0.001 => quiet]]), (; nsequences=1, sequence=[1])
        )
        draw() = [next_quantum!(w, 1) for _ in 1:3]
        before = draw()
        @test before ==
            [Quantum(busy, Seconds(0.002)), Quantum(quiet, Seconds(0.001)), nothing]
        @test rewind!(w, 1) === w
        @test draw() == before
    end

    @testset "TraceReplay: through the stage, every Stream run to the last one's end" begin
        fixture = _workload_power()
        (; chip_power, catalog) = fixture
        trace = TraceData([[0.004 => busy, 0.0025 => quiet], [0.003 => quiet]]; idle=quiet)
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        steps = 0
        while (n = next_input!(wl_manager, [2e9, 1e9], [0.8, 0.9], 100, 1e-3)) > 0
            steps += n
        end
        @test steps == 7                    # COMPUTE's 6.5 ms, the last to end
        h = only(history(wl_manager))
        memory = h.entry .== 3
        @test sum(h.steps_held[memory .& (h.state .== :run)]) == 3      # then idle
        @test sum(h.steps_held[memory]) == steps                       # every step a row
    end

    @testset "no row is written for a repetition that never ran" begin
        fixture = _workload_power()
        (; chip_power) = fixture
        trace = TraceData([[0.002 => busy, 0.001 => quiet], [0.004 => quiet]]; idle=quiet)
        wl_manager = _workload_on(
            fixture,
            [trace => [:MEMORY, :COMPUTE]];
            multiclock=:duplicate,
            at_end=:restart,
            until=3,
        )
        while next_input!(wl_manager, [2e9, 1e9], [0.8, 0.9], 100, 1e-3) > 0
        end
        h = only(history(wl_manager))
        @test maximum(h.start .+ h.steps_held) == wl_manager.now
    end

    @testset "a Stream that gives nothing holds its idle value" begin
        fixture = _workload_power()
        (; chip_power) = fixture
        quiet_power = _workload_on(
            fixture,
            [_Empty() => [:COMPUTE => (idle=quiet,), :MEMORY => (idle=quiet,)]];
            multiclock=:duplicate,
            until=:limit,
        )
        next_input!(quiet_power, [2e9, 1e9], [0.8, 0.9], 100, 1e-3)
        @test all(==(quiet), first(activity_values(quiet_power)))
        @test_throws "the Streams of Activity 1, Activity 2 have no idle value" _workload_on(
            fixture, [_Empty() => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
    end

    @testset "after its end, an Entry's live account is 0, not its last event's" begin
        rows, wl_manager = _events([0.002 => busy]; at_end=:idle, idle=quiet, quiet)
        account = only(report(wl_manager))
        @test account.progress[1] == 0 && account.nominal_progress[1] == 0
    end

    @testset "TraceReplay: no allocation, whole steps and mixed ones alike" begin
        fixture = _workload_power()
        (; chip_power) = fixture
        trace = TraceData(
            [repeat([0.0015 => busy, 0.0004 => quiet], 1000) for _ in 1:2]; idle=quiet
        )
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
        )
        F, V = [2e9, 1e9], [0.8, 0.9]
        call() = next_input!(wl_manager, F, V, 100, 1e-3)
        call()
        @test all(_ -> (@allocated call()) == 0, 1:20)
    end

    @testset "TraceData: a literal mixing phases and pairs, widened to Pair{Any,Any}, is taken" begin
        # `[0.002 => busy, busy => Cycles(2e6)]` is a `Vector{Pair{Any,Any}}`, which was
        # refused with a MethodError though a sequence may mix the forms.
        mixed = [0.002 => busy, busy => Cycles(2e6)]
        @test eltype(mixed) == Pair{Any,Any}
        trace = TraceData([mixed]; idle=quiet)
        @test trace.keys ==
            TraceData([Any[0.002 => busy, busy => Cycles(2e6)]]; idle=quiet).keys
        labelled = TraceData(
            [[0.002 => :busy, :quiet => Cycles(2e6)]], Dict(:busy => busy, :quiet => quiet)
        )
        @test labelled.keys == [Int32[1, 2]]
    end

    @testset "two Streams reading one sequence each replay it; an unread one is warned about" begin
        trace = TraceData([[0.002 => busy, 0.001 => quiet], [0.003 => quiet]]; idle=quiet)
        given = (; F=[2e9], dt=1e-3, steps=6)
        run = @test_logs (:warn, r"sequence 2 of 2 is read by no Stream") dry_run(
            trace, [1 => (sequence=1,), 2 => (sequence=1,)], [[1], [1]]; given...
        )
        h = only(history(run))
        @test h.ceq[h.entry .== 1] == h.ceq[h.entry .== 2] == [busy.ceq, quiet.ceq]
        @test_throws "the Stream of Activity 2 reads sequence 3, and its workload has 2" dry_run(
            trace, [1, 2 => (sequence=3,)], [[1], [1]]; given...
        )
        @test_throws "the `sequence` of the Stream of Activity 1 is 0" dry_run(
            trace, [1 => (sequence=0,), 2], [[1], [1]]; given...
        )
    end

    @testset "two Streams reading one sequence keep their own settings" begin
        # Settings are the Stream's, the sequence the workload's: one Stream starts it again,
        # the other holds its own idle value after it.
        trace = TraceData([[0.002 => busy]]; idle=quiet)
        resting = CMOSActivity(0.0, 0.0, 0.2)
        run = dry_run(
            trace,
            [1 => (sequence=1, at_end=:restart), 2 => (sequence=1, idle=resting)],
            [[1], [1]];
            F=[2e9],
            dt=1e-3,
            steps=4,
            until=:limit,
        )
        h = only(history(run))
        @test h.ceq[h.entry .== 1] == [busy.ceq, busy.ceq]
        @test h.pact[h.entry .== 2] == [busy.pact, resting.pact]
    end

    @testset "a run whose Streams read sequences out of order is traced and replayed" begin
        # The run's barriers name the model's sequences; the trace has one per Stream, so a
        # barrier is rewritten onto the Streams that read the sequence it named, and the
        # replay, in the trace's own order, waits as the run did.
        loads = TraceData(
            [
                [Quantum(busy, Seconds(0.002)), Quantum(busy, Seconds(0.002))],
                [
                    Quantum(quiet, Seconds(0.001), (1 => 1,)),
                    Quantum(quiet, Seconds(0.001), (1 => 2,)),
                ],
            ];
            idle=quiet,
        )
        given = (; F=[2e9], dt=1e-3, steps=20)
        first_run = dry_run(
            loads, [1 => (sequence=2,), 2 => (sequence=1,)], [[1], [1]]; given...
        )
        (trace,) = as_trace(first_run)
        @test only(history(dry_run(trace, [1, 2], [[1], [1]]; given...))) ==
            only(history(first_run))
    end

    @testset "a `sequence` that is not a whole number from 1 is refused" begin
        trace = TraceData([[0.002 => busy]]; idle=quiet)
        @test_throws "the `sequence` of the Stream of Activity 1 is 1.5" dry_run(
            trace, [1 => (sequence=1.5,)], [[1]]; F=[2e9], dt=1e-3, steps=2
        )
    end

    @testset "TraceData: a negative or NaN duration is refused" begin
        @test_throws "phase 2 of sequence 1 of the trace lasts -0.001 s" TraceData([[
            0.001 => busy, -0.001 => quiet
        ]])
        @test_throws "lasts NaN s" TraceData([[NaN => busy]])
    end

    @testset "TraceData: a Stream reading a sequence the trace lacks is refused" begin
        fixture = _workload_power()
        (; chip_power) = fixture
        trace = TraceData([[0.004 => busy]]; idle=quiet)
        @test_throws "the Stream of Activity 2 reads sequence 2, and its workload has 1" _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
    end
end

@testset "writing and checking a workload" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    fixture = _workload_power()
    (; chip_power, catalog) = fixture
    F, V = [2e9, 1e9], [0.8, 0.9]

    @testset "validate_workload_model passes a workload the stage can run" begin
        trace = TraceData([[0.0015 => busy, 0.0004 => quiet]])
        @test validate_workload_model(trace) === trace
        two = TraceData([[0.002 => busy], [0.001 => quiet]])
        @test validate_workload_model(two, 2) === two
    end

    @testset "a model is not told the frequency: one written to read it is outside the interface" begin
        # A model was once given `F` and `V`, and could choose its Quanta by them, which made
        # its trace no longer the same as itself at another frequency.
        @test_throws MethodError validate_workload_model(_ToldTheClock())
    end

    @testset "validate_workload_model refuses a model outside the interface" begin
        @test_throws "`_Mistyped`: `next_quantum!` gave" validate_workload_model(
            _Mistyped()
        )
        @test_throws "`_Nameless`: add a method of `CalvanaEngine.Power.activity_type`" validate_workload_model(
            _Nameless()
        )
    end

    @testset "dry_run runs a workload alone, and stops at its steps" begin
        trace = TraceData([repeat([0.0015 => busy, 0.0004 => quiet], 10)]; idle=quiet)
        wl_manager = _dry_run_on(fixture, [trace => [:MEMORY]]; F, dt=1e-3, steps=10)
        h = only(history(wl_manager))
        @test sum(h.steps_held) == 10 && wl_manager.now == 10
        @test only(entries(wl_manager)).stream == [2]
    end

    @testset "dry_run needs no chip: the Streams' clocks are given, the same run comes out" begin
        trace = TraceData(
            [repeat([0.0015 => busy, 0.0004 => quiet], 4), [0.003 => busy]]; idle=quiet
        )
        given = (; F, dt=1e-3, steps=12, multiclock=:duplicate)
        on_chip = _dry_run_on(fixture, [trace => [:COMPUTE, :MEMORY]]; given...)
        alone = dry_run(trace, [1, 2], [[1, 2], [1]]; given...)
        @test only(history(alone)) == only(history(on_chip))
        @test only(entries(alone)).clock == [1, 2, 1]
        @test_throws DimensionMismatch dry_run(trace, [1, 2], [[1]]; given...)
    end

    @testset "dry_run refuses a clock domain code outside F, 0 included" begin
        # The manager reads an Entry's frequency with no check of its code, as on a chip; a
        # code of 0 was read as 0 Hz, and one past F failed in the run.
        trace = TraceData([[0.002 => busy]]; idle=quiet)
        @test_throws (
            "Stream 1 runs on the clock domain 0, and `F` gives 1; give each Stream clock " *
            "domain codes from 1 to 1"
        ) dry_run(trace, [1], [[0]]; F=[2e9], dt=1e-3, steps=3)
        @test_throws "Stream 1 runs on the clock domain 3, and `F` gives 2" dry_run(
            trace, [1], [[1, 3]]; F=[2e9, 1e9], dt=1e-3, steps=3, multiclock=:duplicate
        )
    end

    @testset "dry_run on a chip takes F by name or as one number, never by code" begin
        # The same chip, its clocks declared CB then CA; the codes number the names sorted,
        # CA 1 and CB 2, so a vector written in declared order would swap them.
        # Both have nominal frequencies, so that a Quantum of cycles records its progress.
        document = replace(
            _WORKLOAD_CHIP, "clock_domains: [CA, CB]" => "clock_domains: [CB, CA]"
        )
        sorted = _workload_power(; nominal=(2e9, 1e9))
        swapped = _workload_power(; nominal=(2e9, 1e9), document)
        cycles = TraceData([[busy => Cycles(2e6), quiet => Cycles(1e6)]]; idle=quiet)
        run(setup, F) = only(
            history(
                dry_run(
                    setup.chip,
                    setup.models,
                    _streams(setup, [cycles => [:COMPUTE]]);
                    F,
                    dt=1e-4,
                    steps=40,
                    multiclock=:duplicate,
                ),
            ),
        )
        by_name = (CA=2e9, CB=1e9)
        h = run(sorted, align(sorted.catalog, ClockDomain, by_name))
        # By name, the order the chip declares its clocks in makes no difference ...
        @test run(swapped, align(swapped.catalog, ClockDomain, by_name)) == h
        # ... and the frequencies reach their own clocks: swapped, the run differs.
        @test run(sorted, align(sorted.catalog, ClockDomain, (CA=1e9, CB=2e9))) != h
        # One number is every clock domain's frequency.
        @test run(sorted, 2e9) ==
            run(sorted, align(sorted.catalog, ClockDomain, (CA=2e9, CB=2e9)))
        # A plain vector is refused, in declared order or in any other.
        @test_throws "a vector by code is taken only by the form with no chip" run(
            swapped, [1e9, 2e9]
        )
        @test_throws "a vector by code is taken only by the form with no chip" run(
            sorted, [2e9, 1e9]
        )
        @test_throws "`F` was aligned for another chip" run(
            sorted, align(swapped.catalog, ClockDomain, by_name)
        )
        @test_throws "`F` was aligned for the VoltageDomain names" run(
            sorted, align(sorted.catalog, VoltageDomain, (VA=0.8, VB=0.9))
        )
        for f in (-1e9, Inf, NaN)
            @test_throws "every clock domain's frequency, `F`, is finite and 0 or more" run(
                sorted, f
            )
        end
        # At 0 Hz, one number for every clock, a Quantum of cycles is held and not served.
        @test all(iszero, run(sorted, 0.0).progress)
        # A clock domain no block uses is left out of the names, and the run goes on.
        spare = _workload_power(;
            nominal=(2e9, 1e9),
            document=replace(
                _WORKLOAD_CHIP, "clock_domains: [CA, CB]" => "clock_domains: [CA, CB, CC]"
            ),
        )
        given = align(spare.catalog, ClockDomain, by_name)
        @test isnothing(given[3])
        @test run(spare, given) == h
        @test_throws "clock domain 2's frequency is finite and 0 or more" run(
            sorted, align(sorted.catalog, ClockDomain, (CA=2e9, CB=NaN))
        )
        # An aligned vector built by hand, short of the chip's clock domains, is still
        # caught before the run, where it failed with a BoundsError.
        @test_throws (
            "runs on the clock domain 2, and `F` gives 1; give a frequency for each of the " *
            "chip's clock domains, by code"
        ) run(
            sorted, Aligned{ClockDomain,Float64}(sorted.chip, Union{Float64,Nothing}[2e9])
        )
    end

    @testset "dry_run refuses a frequency not finite or below 0, naming its clock" begin
        # A frequency of NaN threw a bare InexactError during the run; one of Inf or below 0
        # ended every Quantum of cycles at once, leaving the history no row.
        cycles = TraceData([[busy => Cycles(2e6), quiet => Cycles(2e6)]]; idle=quiet)
        run(f) =
            dry_run(cycles, [1], [[1]]; F=[f], dt=1e-4, steps=20, nominal_frequency=[2e9])
        for f in (NaN, Inf, -1e9)
            @test_throws ArgumentError run(f)
        end
        @test_throws "clock domain 1's frequency is finite and 0 or more; -1.0e9 Hz" run(
            -1e9
        )
        # At 0 Hz a Quantum of cycles is held and not served; at 1 GHz the first is served in
        # the 20 steps.
        @test only(history(run(0.0))).progress == [0.0]
        @test only(history(run(1e9))).progress ≈ [1e-3]
    end

    @testset "a frozen trace writes the run's values at the same steps, at any frequency" begin
        trace = TraceData([repeat([0.0015 => busy, 0.0004 => quiet], 10)]; idle=quiet)
        first_run = _dry_run_on(fixture, [trace => [:MEMORY]]; F, dt=1e-3, steps=15)
        (replay,) = frozen_trace(first_run, 1e-3)
        a = only(history(first_run))
        for F2 in (F, [0.5e9, 0.7e9])
            b = only(
                history(
                    _dry_run_on(fixture, [replay => [:MEMORY]]; F=F2, dt=1e-3, steps=15)
                ),
            )
            @test b.start == a.start && b.steps_held == a.steps_held
            @test b.ceq ≈ a.ceq rtol = 1e-12
            @test b.pact ≈ a.pact rtol = 1e-12
        end
    end

    @testset "a frozen trace refuses a Stream on two clocks" begin
        trace = TraceData([[0.002 => busy], [0.001 => quiet]]; idle=quiet)
        run = _dry_run_on(
            fixture,
            [trace => [:COMPUTE, :MEMORY]];
            F,
            dt=1e-3,
            steps=3,
            multiclock=:duplicate,
        )
        @test_throws "the Stream 1 runs on 2 clock domains" frozen_trace(run, 1e-3)
    end

    @testset "a frozen trace refuses a step that is not finite and above 0" begin
        # A step of 0 or Inf once gave phases of 0 s or Inf s with nothing said, and one below 0
        # or NaN a message about a phase's duration rather than the step.
        run = dry_run(
            TraceData([[0.002 => busy]]; idle=quiet), [1], [[1]]; F=[1e9], dt=1e-3, steps=3
        )
        for dt in (0.0, -1e-3, NaN, Inf)
            @test_throws "`dt`, the run's step, is $(dt) s" frozen_trace(run, dt)
        end
    end

    @testset "an Activity type the default mix cannot average is refused at setup" begin
        # A step mixing Level(1) and Level(2) threw InexactError at that step of the run, and a
        # mix averaging to a whole level did not, so the failure hung on the data.
        trace = TraceData([[0.0015 => _Level(1), 0.001 => _Level(2)]]; idle=_Level(0))
        @test_throws "the Activity type `_Level` has the field `level`, a `Int64`" dry_run(
            trace, [1], [[1]]; F=[1e9], dt=1e-3, steps=3
        )
        own = TraceData(
            [[0.0015 => _OwnLevel(1), 0.001 => _OwnLevel(2)]]; idle=_OwnLevel(0)
        )
        h = only(history(dry_run(own, [1], [[1]]; F=[1e9], dt=1e-3, steps=3)))
        @test h.level[2] == 1    # the step held 1 for 0.5 ms and 2 for 0.5 ms: argmax gives 1
    end

    @testset "a library that may blend refuses values it cannot average" begin
        # Such values passed, and a Quantum blending two threw InexactError when drawn, as a
        # type with its own `combine_activities` did, the blend not being the step's mix.
        samples = [
            (value=_OwnLevel(1), cycles=_Exactly(1e6), weight=_Exactly(1.0)),
            (value=_OwnLevel(2), cycles=_Exactly(2e6), weight=_Exactly(1.0)),
        ]
        @test_throws "have the field `level`, a `Int64`, which a Quantum blending" SampleLibrary(
            samples; mix=[1 => 0.5, 2 => 0.5]
        )
        @test SampleLibrary(samples; mix=[1 => 1.0, 2 => 0.0]) isa SampleLibrary
    end

    @testset "a Stream on no clock domain is warned about, not left silent" begin
        # It got no Entry with nothing said: its values reached no power, and a barrier on it
        # passed at once.
        trace = TraceData([[0.002 => busy], [0.001 => quiet]]; idle=quiet)
        no_entry = r"the Streams of Activity 2 are on no clock domain and get no Entry"
        @test_logs (:warn, no_entry) dry_run(
            trace, [1, 2], [[1], Int[]]; F=[1e9], dt=1e-3, steps=3
        )
        @test_logs dry_run(trace, [1, 2], [[1], [1]]; F=[1e9], dt=1e-3, steps=3)
    end

    @testset "dry_run refuses a step that is not finite and above 0" begin
        # A step of 0 held a 2 ms Quantum for 3 steps, one below 0 wrote negative progress,
        # NaN wrote NaN progress and Inf no row, each with nothing said.
        trace = TraceData([[0.002 => busy]]; idle=quiet)
        for dt in (0.0, -1e-3, NaN, Inf)
            @test_throws "`dt`, the run's step, is $(dt) s" dry_run(
                trace, [1], [[1]]; F=[1e9], dt, steps=3
            )
        end
    end

    @testset "a trace of its Quanta replays a run on two clocks, one sequence for both" begin
        # Once, `as_trace` wrote each Entry's run in seconds, and a Stream on two clocks came
        # out as two sequences, which its one Stream could not replay.
        library = SampleLibrary(
            [
                (
                    value=busy,
                    cycles=ShapedGaussian(; mean=2e6, bound=1e6, tightness=0.3),
                    weight=ShapedGaussian(; mean=2, bound=1, tightness=0.5),
                ),
                (
                    value=quiet,
                    seconds=ShapedGaussian(; mean=1e-3, bound=5e-4, tightness=0.3),
                    weight=ShapedGaussian(; mean=1, bound=0.5, tightness=0.5),
                ),
            ];
            mix=[1 => 0.7, 2 => 0.3],
            length=12,
            idle=quiet,
            seed=7,
        )
        given = (; dt=1e-3, steps=60, multiclock=:duplicate, nominal_frequency=[2e9, 2e9])
        run(w, F) = only(history(dry_run(w, [1], [[1, 2]]; F, given...)))
        first_run = dry_run(library, [1], [[1, 2]]; F, given...)
        (trace,) = as_trace(first_run)
        @test length(trace.keys) == 1 &&
            requirement_type(instantiate(trace, (; nsequences=1, sequence=[1, 1]))) ==
              Union{Cycles,Seconds}
        @test run(trace, F) == only(history(first_run))
        # At other frequencies its cycles are retimed, as the library's own would be.
        @test run(trace, [0.8e9, 1.6e9]) == run(library, [0.8e9, 1.6e9])
    end

    @testset "a trace of its Quanta refuses a Stream whose Entries were given different ones" begin
        run = dry_run(
            _ByEntry(busy, quiet), [1], [[1, 2]]; F, dt=1e-3, steps=3, multiclock=:duplicate
        )
        @test_throws "the Entries of the Stream 1 were given different Quanta" as_trace(run)
    end

    @testset "a barrier waits for every Entry of the Stream it names, and ends with its sequence" begin
        # 5e6 cycles: 2.5 ms at 2 GHz, 5 ms at 1 GHz. The second Stream's k-th Quantum waits for
        # both Entries of the first to have served k. Its last Quantum waits as the others do:
        # once, a barrier was asked for the Quantum after the last, and the run deadlocked.
        model = _Follower(busy => Cycles(5e6), quiet => Seconds(1e-3))
        run = dry_run(
            model,
            [1, 2],
            [[1, 2], [1]];
            F,
            dt=1e-3,
            steps=100,
            multiclock=:duplicate,
            nominal_frequency=[2e9, 2e9],
        )
        h = only(history(run))
        states, starts = h.state[h.entry .== 3], h.start[h.entry .== 3]
        running = findfirst(==(:run), states)
        @test starts[running] == 5 && all(==(:wait), states[1:(running - 1)])
        @test run.now == 21     # the slower Entry's 4 Quanta, 20 ms, then the last 1 ms
        @test validate_workload_model(model, 2) === model
    end

    @testset "a trace keeps its Quanta's barriers, on any clocks its Streams are given" begin
        model = _Follower(busy => Seconds(2.5e-3), quiet => Seconds(1e-3))
        given = (; F, dt=1e-3, steps=20)
        first_run = dry_run(model, [1, 2], [[1], [1]]; given...)
        a = only(history(first_run))
        @test :wait in a.state                       # the second Stream waited
        (trace,) = as_trace(first_run)
        @test trace.afters[2] == [(1 => k,) for k in 1:4]
        @test only(history(dry_run(trace, [1, 2], [[1], [1]]; given...))) == a
        # The first Stream on two clocks: the second is now Entry 3, and waits as it did.
        moved = only(
            history(dry_run(trace, [1, 2], [[1, 2], [1]]; given..., multiclock=:duplicate))
        )
        rows(h, e) = [
            (h.start[r], h.steps_held[r], h.state[r], h.ceq[r]) for
            r in eachindex(h.entry) if h.entry[r] == e
        ]
        @test rows(moved, 3) == rows(a, 2)
        # Without them, the second Stream would run ahead.
        unbound = TraceData(
            [fill(busy => Seconds(2.5e-3), 4), fill(quiet => Seconds(1e-3), 4)]; idle=quiet
        )
        @test !(
            :wait in only(history(dry_run(unbound, [1, 2], [[1], [1]]; given...))).state
        )
    end

    @testset "a trace's type follows its Quanta's type, and is narrowed only from untyped input" begin
        # The types were once read off the values whatever the input, so that no trace's type
        # was known before it was built.
        typed = [[Quantum(busy, Seconds(1e-3)), Quantum(busy, Seconds(2e-3))]]
        @test @inferred(TraceData(typed)) isa TraceData{CMOSActivity,Seconds,Tuple{}}
        @test @inferred(TraceData([[0.001 => busy]])) isa
            TraceData{CMOSActivity,Seconds,Tuple{}}
        U = Quantum{CMOSActivity,Union{Cycles,Seconds},Tuple{}}
        @test TraceData([U[U(busy, Seconds(1e-3), ())]]) isa
            TraceData{CMOSActivity,Union{Cycles,Seconds},Tuple{}}    # as declared
        @test TraceData([[busy => Seconds(1e-3), busy => Cycles(1e6)]]) isa
            TraceData{CMOSActivity,Union{Cycles,Seconds},Tuple{}}
        @test TraceData([[busy => Seconds(1e-3)], [0.001 => quiet]]) isa
            TraceData{CMOSActivity,Seconds,Tuple{}}
        @test TraceData{CMOSActivity,Union{Cycles,Seconds},Tuple{}}([[
            busy => Cycles(1e6)
        ]]) isa TraceData{CMOSActivity,Union{Cycles,Seconds},Tuple{}}
        @test TraceData(Vector{Any}[]; idle=quiet) isa
            TraceData{CMOSActivity,Seconds,Tuple{}}
    end

    @testset "a trace refuses a kind not stored inline, and keeps values and barriers not so" begin
        # Kept as declared, an abstract kind fails the run on an undefined reference: an Entry
        # that waits for no other reads its kind before its first Quantum is drawn.
        A = Quantum{CMOSActivity,AbstractRequirement,Tuple{}}
        @test_throws "requirements are of the type AbstractRequirement" TraceData([
            A[A(busy, Seconds(1e-3), ())]
        ])
        # Values and barriers start from values every Entry has, or are read only once
        # written, so any type of them is kept.
        @test TraceData{CMOSActivity,Seconds,Tuple}([[busy => Seconds(1e-3)]]) isa
            TraceData{CMOSActivity,Seconds,Tuple}
        @test TraceData([[0.001 => _Boxed([1.0])]]) isa TraceData{_Boxed}
        @test_throws "values are of the type AbstractActivity, which is not concrete" TraceData{
            CalvanaEngine.Power.AbstractActivity,Seconds,Tuple{}
        }([[busy => Seconds(1e-3)]])
    end

    @testset "values holding a reference run alone and restarting together, not undefined" begin
        # An Entry that waits for no other read its value before it was first written, which
        # failed on an undefined reference for a type not stored inline.
        tags(run) = begin
            h = only(history(run))
            [
                h.tag[r] for r in eachindex(h.entry) for
                _ in 1:h.steps_held[r] if h.entry[r] == 1
            ]
        end
        run = dry_run(_TaggedSteps(), [1, 2], [[1], [1]]; F=[1e9], dt=1e-3, steps=12)
        # 1.5 ms Quanta: each step holds the Quantum it holds longest, the first of two halves.
        @test run.now == 9
        @test tags(run)[1:6] == ["q1", "q1", "q2", "q3", "q3", "idle"]
        together = dry_run(
            _TaggedSteps(),
            [1, 2],
            [[1], [1]];
            F=[1e9],
            dt=1e-3,
            steps=12,
            at_end=:restart_together,
            until=:limit,
        )
        # The first Stream idles from 4.5 ms until the second ends at 9 ms, then starts again.
        @test tags(together)[1:12] == [
            "q1", "q1", "q2", "q3", "q3", "idle", "idle", "idle", "idle", "q1", "q1", "q2"
        ]
    end

    @testset "the values the power models read start as the idle values, and again at reset!" begin
        # They were left undefined until the first call, and kept the last values after reset!.
        fixture = _workload_power()
        (; chip_power) = fixture
        idle = CMOSActivity(1e-11, 0.0, 0.05)
        trace = TraceData([[0.002 => busy], [0.002 => busy]]; idle)
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate
        )
        @test all(v -> all(==(idle), v), activity_values(wl_manager))
        next_input!(wl_manager, [1e9, 1e9], [0.8, 0.9], 1, 1e-3)
        @test all(v -> all(==(busy), v), activity_values(wl_manager))
        reset!(wl_manager)
        @test all(v -> all(==(idle), v), activity_values(wl_manager))
    end

    @testset "as_trace types its trace by the Quanta given, not by what the model could give" begin
        U = Quantum{CMOSActivity,Union{Cycles,Seconds},Tuple{}}
        declared = TraceData([U[U(busy, Seconds(1e-3), ())]]; idle=quiet)
        run = dry_run(declared, [1], [[1]]; F=[1e9], dt=1e-3, steps=2)
        @test only(as_trace(run)) isa TraceData{CMOSActivity,Seconds,Tuple{}}
    end

    @testset "a trace whose barrier names a Stream it does not have is refused, not run" begin
        # It was accepted, and the run failed on an index once the barrier was read.
        waits(after) = TraceData([[Quantum(busy, Seconds(1e-3), after)], [0.001 => quiet]])
        @test_throws "Quantum 1 of sequence 1 of the trace waits for sequence 3" waits((
            3 => 1,
        ))
        @test_throws "waits for sequence 0" waits((AnyOf(2 => 1, AllOf(0 => 1)),))
        @test waits((AnyOf(2 => 1, AllOf(1 => 1)),)) isa TraceData
    end

    @testset "a barrier waits for all its conditions, or any one where it says so" begin
        # Stream 1 serves a Quantum every 1 ms, Stream 2 every 3 ms; Stream 3's one Quantum
        # waits for both to have served 1, for either, or for Stream 2 or both 1 and 2.
        heavy = CMOSActivity(2e-9, 0.0, 0.0)
        start(after) = begin
            trace = TraceData(
                [
                    fill(Quantum(busy, Seconds(1e-3)), 4),
                    fill(Quantum(busy, Seconds(3e-3)), 4),
                    [Quantum(heavy, Seconds(1e-3), after)],
                ];
                idle=quiet,
            )
            h = only(
                history(dry_run(trace, [1, 2, 3], [[1], [1], [1]]; F, dt=1e-3, steps=20)),
            )
            third = h.entry .== 3
            h.start[third][findfirst(==(heavy.ceq), h.ceq[third])]
        end
        @test start((1 => 1, 2 => 1)) == 3
        @test start((AllOf(1 => 1, 2 => 1),)) == 3
        @test start((AnyOf(1 => 1, 2 => 1),)) == 1
        @test start((AnyOf(2 => 1, AllOf(1 => 2, 2 => 1)),)) == 3
        @test start((AnyOf(2 => 1, AllOf(1 => 2, 1 => 1)),)) == 2
    end

    @testset "a barrier on a Stream a repetition ahead has passed" begin
        # Stream 1 starts again every 2 ms. Stream 2's second Quantum, due at 6.5 ms, waits for
        # Stream 1 to have served 2 in its own first repetition: Stream 1 is in its fourth, so it
        # starts at once, and the step from 6 ms is all of it, with no idle mixed in.
        heavy = CMOSActivity(2e-9, 0.0, 0.0)
        trace = TraceData(
            [
                fill(Quantum(busy, Seconds(1e-3)), 2),
                [
                    Quantum(heavy, Seconds(5.5e-3), (1 => 1,)),
                    Quantum(heavy, Seconds(5.5e-3), (1 => 2,)),
                ],
            ];
            idle=quiet,
        )
        h = only(
            history(
                dry_run(
                    trace, [1 => (at_end=:restart,), 2], [[1], [1]]; F, dt=1e-3, steps=20
                ),
            ),
        )
        second = findall(
            r -> h.entry[r] == 2 && h.start[r] <= 6 < h.start[r] + h.steps_held[r],
            eachindex(h.entry),
        )
        @test h.ceq[only(second)] == heavy.ceq
    end

    @testset "a barrier counts from the start of its repetition, so a restart waits again" begin
        model = _Follower(busy => Seconds(2.5e-3), quiet => Seconds(1e-3))
        run = dry_run(
            model,
            [1, 2],
            [[1], [1]];
            F,
            dt=1e-3,
            steps=40,
            at_end=:restart_together,
            until=2,
        )
        h = only(history(run))
        second = (h.entry .== 2) .& (h.repetition .== 2)
        @test :wait in h.state[second]
    end

    @testset "an Entry that may wait, holding whole steps, is not recorded as running" begin
        # The rows of a workload whose Entries may wait once kept the state of the row before
        # them, `:run`, through a barrier, a link and the idle value after the end.
        model = _Follower(busy => Seconds(2.5e-3), quiet => Seconds(1e-3))
        h = only(history(dry_run(model, [1, 2], [[1], [1]]; F, dt=1e-3, steps=20)))
        follower = findfirst(==(2), h.entry)
        @test (h.start[follower], h.steps_held[follower], h.state[follower]) ==
            (0, 2, :wait)
        @test h.state[findlast(==(1), h.entry)] === :idle    # after its end
        # 3e6 cycles: 1.5 ms at 2 GHz, 3 ms at 1 GHz; the faster then waits for its partner.
        linked = TraceData([[busy => Cycles(3e6)]]; idle=quiet)
        run = dry_run(
            linked,
            [1],
            [[1, 2]];
            F=[2e9, 1e9],
            dt=1e-3,
            steps=5,
            multiclock=:link,
            until=:limit,
            nominal_frequency=[2e9, 2e9],
        )
        h = only(history(run))
        @test h.state[h.entry .== 1] == [:run, :run, :wait, :idle]
        @test h.state[h.entry .== 2] == [:run, :idle]
    end

    @testset "TraceData of Quanta asks for the kinds it holds; a bad amount is refused" begin
        kinds(streams) = requirement_type(
            instantiate(TraceData(streams), (; nsequences=length(streams), sequence=[1])),
        )
        @test kinds([[busy => Cycles(1e6)]]) === Cycles
        @test kinds([[busy => Seconds(1e-3)]]) === Seconds
        @test kinds([[busy => Cycles(1e6), quiet => Seconds(1e-3)]]) ==
            Union{Cycles,Seconds}
        @test_throws "Quantum 2 of sequence 1 of the trace asks for -1.0" TraceData([[
            busy => Cycles(1e6), quiet => Cycles(-1.0)
        ]])
        @test_throws "asks for NaN" TraceData([[busy => Seconds(NaN)]])
    end

    @testset "the manager allocates nothing over a mixing trace, with no history" begin
        seconds = TraceData(
            [repeat([0.0015 => busy, 0.0004 => quiet], 1000) for _ in 1:2]; idle=quiet
        )
        both = TraceData(
            [repeat([busy => Cycles(3e6), quiet => Seconds(4e-4)], 1000) for _ in 1:2];
            idle=quiet,
        )
        timed = _workload_power(; nominal=(2e9, 2e9))
        for trace in (seconds, both)
            wl_manager = _workload_on(
                timed, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
            )
            call() = next_input!(wl_manager, F, V, 100, 1e-3)
            call()
            @test all(_ -> (@allocated call()) == 0, 1:20)
        end
    end

    @testset "as_trace and frozen_trace refuse a run that kept no history" begin
        trace = TraceData([[0.002 => busy], [0.001 => quiet]]; idle=quiet)
        wl_manager = _workload_on(
            fixture, [trace => [:COMPUTE, :MEMORY]]; multiclock=:duplicate, record=false
        )
        @test_throws "built with `record=false`" as_trace(wl_manager)
        @test_throws "built with `record=false`" frozen_trace(wl_manager, 1e-3)
    end
end

@testset "ShapedGaussian" begin
    rng = Xoshiro(20261023)
    draws(t) =
        [rand(rng, ShapedGaussian(; mean=10.0, bound=2.0, tightness=t)) for _ in 1:20_000]
    @testset "no value leaves mean ± bound, at any tightness; minimum and maximum say so" begin
        @test all(t -> all(v -> 8 <= v <= 12, draws(t)), (0.0, 0.3, 0.7, 1.0))
        d = ShapedGaussian(; mean=10.0, bound=-2.0, tightness=0.5)
        @test minimum(d) == 8.0 && maximum(d) == 12.0
    end
    @testset "tightness gathers the values: the spread falls as tightness grows" begin
        # The formula once divided by the spread it had multiplied by, so shape changed nothing.
        spread(x) = sqrt(sum(abs2, x .- sum(x) / length(x)) / length(x))
        spreads = [spread(draws(t)) for t in (0.0, 0.5, 1.0)]
        @test spreads[1] > spreads[2] > spreads[3]
        @test spreads[3] < spreads[1] / 20
    end
    @testset "bound = 0 gives mean; a seeded generator repeats the values" begin
        @test rand(Xoshiro(1), ShapedGaussian(; mean=3.0, bound=0.0, tightness=0.5)) == 3.0
        d = ShapedGaussian(; mean=0.0, bound=1.0, tightness=0.2)
        @test rand(Xoshiro(5), d) == rand(Xoshiro(5), d)
    end
    @testset "a NaN tightness or bound is refused, where it once drew for ever" begin
        @test_throws "are 1.0, 1.0 and NaN" ShapedGaussian(;
            mean=1.0, bound=1.0, tightness=NaN
        )
        @test_throws "are 1.0, NaN and 0.5" ShapedGaussian(;
            mean=1.0, bound=NaN, tightness=0.5
        )
        # A NaN m was accepted, and its draws, all NaN, made every choice of a library uniform.
        @test_throws "are NaN, 1.0 and 0.5" ShapedGaussian(;
            mean=NaN, bound=1.0, tightness=0.5
        )
    end
    @testset "by keywords only: the positional form is gone" begin
        @test_throws MethodError ShapedGaussian(10.0, 0.5, 2.0)
    end
end

@testset "StochasticWorkload" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    fixture = _workload_power()
    (; chip_power, catalog) = fixture
    V = [0.8, 0.9]
    # The same chip, its two clocks given a nominal frequency of 2 GHz.
    timed = _workload_power(; nominal=(2e9, 2e9))
    exactly(x) = ShapedGaussian(; mean=x, bound=0.0, tightness=0.0)
    # One sample of exactly `cycles` cycles: every event alike.
    fixed(cycles; kw...) = SampleLibrary(
        [(value=busy, cycles=exactly(cycles), weight=exactly(1.0))]; idle=quiet, kw...
    )
    library = [
        (
            value=busy,
            cycles=ShapedGaussian(; mean=2e6, bound=1.5e6, tightness=0.3),
            weight=ShapedGaussian(; mean=2, bound=1, tightness=0.5),
        ),
        (
            value=quiet,
            cycles=ShapedGaussian(; mean=1e6, bound=8e5, tightness=0.3),
            weight=ShapedGaussian(; mean=1, bound=1, tightness=0.5),
        ),
    ]
    rows(h, e) = [
        (h.start[r], h.steps_held[r], h.ceq[r], h.pact[r]) for
        r in eachindex(h.entry) if h.entry[r] == e
    ]
    # `w` run as `:MEMORY`, on one clock; `:COMPUTE` holds `quiet` beside it.
    function on_memory(w; until)
        beside = TraceData([[Inf => quiet]]; idle=quiet)
        return _workload_on(
            timed, [w => [:MEMORY], beside => [:COMPUTE]]; multiclock=:duplicate, until
        )
    end

    @testset "progress is the work's time at the nominal frequency, nominal progress the time served" begin
        run = _dry_run_on(
            timed,
            [fixed(2e6) => [:COMPUTE]];
            F=[2e9, 1e9],
            dt=1e-3,
            steps=4,
            multiclock=:duplicate,
        )
        h = only(history(run))
        fast, slow = h.entry .== 1, h.entry .== 2
        @test h.steps_held[fast] == [1, 1, 1, 1] && h.steps_held[slow] == [2, 2]
        @test all(≈(1e-3), h.progress)    # 2e6 cycles at 2 GHz, at either clock
        @test h.nominal_progress[fast] == fill(1e-3, 4) &&
            h.nominal_progress[slow] == fill(2e-3, 2)
    end

    @testset "a step of cycles and seconds counts each at its time at the nominal frequency" begin
        # The account once added the seconds to the cycles, as if both were cycles. At 1 GHz,
        # nominal 2 GHz: 0.5 ms of 5e5 cycles, which would take 0.25 ms, then 0.5 ms of seconds.
        model = _Alternating(busy, quiet, Cycles(5e5), Seconds(5e-4))
        run = _dry_run_on(timed, [model => [:MEMORY]]; F=[1e9, 1e9], dt=1e-3, steps=4)
        h = only(history(run))
        @test all(≈(7.5e-4), h.progress) && all(≈(1e-3), h.nominal_progress)
    end

    @testset "a sample of seconds lasts the same at any clock, one of cycles does not" begin
        waits = SampleLibrary(
            [(value=busy, seconds=exactly(2e-3), weight=exactly(1.0))]; idle=quiet
        )
        for (w, held) in ((waits, [2, 2]), (fixed(2e6), [1, 2]))
            run = _dry_run_on(
                timed,
                [w => [:COMPUTE]];
                F=[2e9, 1e9],
                dt=1e-3,
                steps=4,
                multiclock=:duplicate,
            )
            h = only(history(run))
            @test [h.steps_held[findfirst(==(e), h.entry)] for e in 1:2] == held
        end
    end

    @testset "a sample that may never end, or a mix probability of Inf, is refused" begin
        # A sample of m = Inf cycles was accepted and stalled its Stream on one draw for the
        # whole run; a mix probability of Inf normalised to NaN and blended at random.
        quanta(d) = [(value=busy, cycles=d, weight=exactly(1.0))]
        @test_throws "can be Inf" SampleLibrary(
            quanta(ShapedGaussian(; mean=Inf, bound=1e6, tightness=0.5))
        )
        @test_throws "can be Inf" SampleLibrary(quanta(_Exactly(Inf)))
        two = [
            quanta(exactly(1e6));
            (value=quiet, cycles=exactly(1e6), weight=exactly(1.0))
        ]
        @test_throws "a probability of Inf" SampleLibrary(two; mix=[1 => Inf, 2 => 0.2])
        @test SampleLibrary(quanta(exactly(1e6))) isa SampleLibrary
    end

    @testset "weights that all draw 0 or below choose uniformly, as documented" begin
        # Each draw below 0 is read as 0, and a Quantum whose draws are all 0 chooses among
        # the samples uniformly, which its docstring did not say.
        two = [
            (value=busy, seconds=exactly(1e-3), weight=exactly(-2.0)),
            (value=quiet, seconds=exactly(1e-3), weight=exactly(-1.0)),
        ]
        unweighted = SampleLibrary(two; length=400, seed=3, idle=quiet)
        h = only(history(dry_run(unweighted, [1], [[1]]; F=[2e9], dt=1e-3, steps=400)))
        @test length(h.ceq) == 400
        @test 0.4 < count(==(busy.ceq), h.ceq) / 400 < 0.6
    end

    @testset "a Quantum cut at a control instant is finished at the new frequency" begin
        # 4e7 cycles take 20 steps at 2 GHz. F changes after 8, and the 2.4e7 cycles left take
        # 30 steps at 0.8 GHz, or 26⅔ at 0.9 GHz, the last step two thirds busy, then idle.
        # 0.02 s take 20 steps at any clock.
        once(sample) = SampleLibrary([sample]; length=1, idle=quiet)
        cycles = once((value=busy, cycles=exactly(4e7), weight=exactly(1.0)))
        seconds = once((value=busy, seconds=exactly(0.02), weight=exactly(1.0)))
        cases = (
            (cycles, 0.8e9, [8, 30], 2.4e7 / 0.8e9),
            (cycles, 0.9e9, [8, 26, 1], 2.4e7 / 0.9e9),
            (seconds, 0.8e9, [8, 12], 0.012),
            (seconds, 0.9e9, [8, 12], 0.012),
        )
        for (w, F2, calls, after) in cases
            wl_manager = on_memory(w; until=:first)
            held = [next_input!(wl_manager, [2e9, 1e9], V, 8, 1e-3)]
            while (n = next_input!(wl_manager, [F2, 1e9], V, 1000, 1e-3)) > 0
                push!(held, n)
            end
            h = first(history(wl_manager))
            @test held == calls
            @test sum(h.progress) ≈ 0.02          # the work's time at the nominal 2 GHz
            @test sum(h.nominal_progress) ≈ 0.008 + after
        end
        wl_manager = on_memory(cycles; until=:first)
        next_input!(wl_manager, [2e9, 1e9], V, 8, 1e-3)
        next_input!(wl_manager, [0.9e9, 1e9], V, 1000, 1e-3)
        next_input!(wl_manager, [0.9e9, 1e9], V, 1000, 1e-3)
        @test first(history(wl_manager)).ceq[end] ≈ (2 * busy.ceq + quiet.ceq) / 3 rtol =
            1e-12
    end

    @testset "cycles and seconds under a changing clock: each step's exact mean, however cut" begin
        both = SampleLibrary(
            [
                (
                    value=busy,
                    cycles=ShapedGaussian(; mean=3e6, bound=2e6, tightness=0.3),
                    weight=ShapedGaussian(; mean=2, bound=1, tightness=0.5),
                ),
                (
                    value=quiet,
                    seconds=ShapedGaussian(; mean=1.2e-3, bound=9e-4, tightness=0.3),
                    weight=ShapedGaussian(; mean=1, bound=0.5, tightness=0.5),
                ),
            ];
            mix=[1 => 0.7, 2 => 0.3],
            idle=quiet,
            seed=5,
        )
        steps, period = 600, 7
        F(k) = (0.6e9, 1.0e9, 2.0e9, 1.3e9)[mod(k ÷ period, 4) + 1]
        exact, progress, kinds = _served_exactly(
            instantiate(both, (; nsequences=1, sequence=[1], seed=UInt64(0))),
            F,
            steps,
            1e-3,
            2e9,
        )
        @test kinds == Set([Cycles, Seconds])
        # Cut where the clock changes, then at every step: the same steps either way.
        for cut_every_step in (false, true)
            wl_manager = on_memory(both; until=:limit)
            k = 0
            while k < steps
                to_change = cut_every_step ? 1 : period - k % period
                k += next_input!(
                    wl_manager, [F(k), 1e9], V, min(to_change, steps - k), 1e-3
                )
            end
            h = first(history(wl_manager))
            ceq = zeros(steps)
            for r in eachindex(h.start), s in h.start[r] .+ (0:(h.steps_held[r] - 1))
                ceq[s + 1] = h.ceq[r]
            end
            # Each Quantum is weighted by its exact time, and no end here falls on a step
            # boundary: what is left is floating-point rounding.
            @test maximum(abs.(ceq .- exact)) <= 1e-12 * busy.ceq
            @test sum(h.progress) ≈ progress rtol = 1e-12
        end
    end

    @testset "a blended Quantum is of one kind, its first sample's" begin
        mixed = SampleLibrary(
            [
                (value=busy, cycles=exactly(1e6), weight=exactly(1.0)),
                (value=quiet, seconds=exactly(1e-3), weight=exactly(1.0)),
            ];
            mix=[2 => 1.0],
        )
        built = instantiate(mixed, (; nsequences=1, sequence=[1], seed=UInt64(3)))
        quanta = [next_quantum!(built, 1) for _ in 1:200]
        @test all(quanta) do (value, requirement)
            if requirement isa Cycles
                requirement == Cycles(2e6) && value.ceq ≈ busy.ceq
            else
                requirement == Seconds(2e-3) && value.pact ≈ quiet.pact
            end
        end
        @test any(q -> q.second isa Cycles, quanta) &&
            any(q -> q.second isa Seconds, quanta)
    end

    @testset "a library asks for the kinds its samples ask for, and no other" begin
        kinds(samples) = requirement_type(
            instantiate(
                SampleLibrary(samples), (; nsequences=1, sequence=[1], seed=UInt64(1))
            ),
        )
        cycles = (value=busy, cycles=exactly(1e6), weight=exactly(1.0))
        seconds = (value=quiet, seconds=exactly(1e-3), weight=exactly(1.0))
        @test kinds([cycles]) === Cycles && kinds([seconds]) === Seconds
        @test kinds([cycles, seconds]) == Union{Cycles,Seconds}
    end

    @testset "a linked Entry ends an event, idles until the others end it, and they go on together" begin
        run = _dry_run_on(
            timed,
            [fixed(3e6) => [:COMPUTE => (multiclock=:link, idle=quiet)]];
            F=[2e9, 1e9],
            dt=1e-3,
            steps=6,
        )
        h = only(history(run))
        fast = rows(h, 1)
        @test [r[1:2] for r in fast[1:3]] == [(0, 1), (1, 1), (2, 1)]
        @test fast[1][3] == busy.ceq                              # 2e6 cycles of work
        @test fast[2][3] ≈ (busy.ceq + quiet.ceq) / 2 rtol = 1e-12  # its last 1e6, then idle
        @test fast[3][3] == quiet.ceq                             # waiting
        @test fast[4][1] == 3 && rows(h, 2)[2][1] == 3            # the next event, together
    end

    @testset "every Entry of a duplicated Stream runs the same sequence" begin
        run = _dry_run_on(
            timed,
            [SampleLibrary(library; mix=[1 => 0.7, 2 => 0.3], idle=quiet) => [:COMPUTE]];
            F=[2e9, 2e9],
            dt=1e-3,
            steps=40,
            multiclock=:duplicate,
            seed=3,
        )
        h = only(history(run))
        @test rows(h, 1) == rows(h, 2)
    end

    @testset "a seed repeats the run; a rewound Entry draws its sequence again" begin
        w = SampleLibrary(library; length=5, idle=quiet)
        run(seed) = only(
            history(
                _dry_run_on(
                    timed, [w => [:MEMORY]]; F=[2e9, 1e9], dt=1e-3, steps=10^6, seed
                ),
            ),
        )
        @test rows(run(9), 1) == rows(run(9), 1)
        @test rows(run(9), 1) != rows(run(10), 1)
        built = instantiate(w, (; nsequences=1, sequence=[1, 1], seed=UInt64(9)))
        draw() = [next_quantum!(built, 1) for _ in 1:6]
        first_pass = draw()
        @test isnothing(last(first_pass)) && all(!isnothing, first_pass[1:5])
        @test rewind!(built, 1) === built
        @test draw() == first_pass
        @test [next_quantum!(built, 2) for _ in 1:6] == first_pass   # a duplicate
    end

    @testset "a library's own seed and generator are kept, the stage's seed set aside" begin
        rows_of(w; seed) = rows(
            only(
                history(
                    _dry_run_on(
                        timed, [w => [:MEMORY]]; F=[2e9, 1e9], dt=1e-3, steps=30, seed
                    ),
                ),
            ),
            1,
        )
        own = SampleLibrary(library; idle=quiet, seed=4)
        @test rows_of(own; seed=1) == rows_of(own; seed=2)        # its own seed wins
        free = SampleLibrary(library; idle=quiet)
        @test rows_of(free; seed=1) != rows_of(free; seed=2)
        twister = SampleLibrary(library; idle=quiet, seed=4, generator=MersenneTwister)
        built = instantiate(twister, (; nsequences=1, sequence=[1], seed=UInt64(1)))
        @test built.rng isa Vector{MersenneTwister}
        @test rows_of(twister; seed=1) == rows_of(twister; seed=2)
    end

    @testset "a sequence of `length` Quanta ends its Stream" begin
        run = _dry_run_on(
            timed, [fixed(2e6; length=3) => [:MEMORY]]; F=[2e9, 1e9], dt=1e-3, steps=100
        )
        @test run.now == 3
    end

    @testset "at 0 Hz an Entry makes no progress, and holds for every step left" begin
        run = _dry_run_on(timed, [fixed(2e6) => [:MEMORY]]; F=[0.0, 1e9], dt=1e-3, steps=7)
        h = only(history(run))
        @test h.steps_held == [7] && h.progress == [0.0] && h.nominal_progress ≈ [7e-3]
    end

    @testset "the manager allocates nothing over a stochastic workload, with no history" begin
        both = [library; [(value=quiet, seconds=exactly(3e-4), weight=exactly(1.0))]]
        for samples in (library, both)
            w = SampleLibrary(samples; mix=[1 => 0.7, 2 => 0.3], idle=quiet)
            wl_manager = _workload_on(
                timed,
                [w => [:COMPUTE, :MEMORY]];
                multiclock=:duplicate,
                record=false,
                seed=1,
            )
            F = [2e9, 1e9]
            call() = next_input!(wl_manager, F, V, 100, 1e-3)
            call()
            @test all(_ -> (@allocated call()) == 0, 1:50)
        end
    end

    @testset "validate_workload_model passes it, for one Stream or three" begin
        w = SampleLibrary(library)
        @test validate_workload_model(w) === w
        # The check once gave two frequencies however many Entries it built.
        @test validate_workload_model(w, 3) === w
    end

    @testset "any distribution `rand` draws from and `minimum` bounds is taken" begin
        w = SampleLibrary([(value=busy, cycles=_Exactly(2e6), weight=_Exactly(1.0))])
        built = instantiate(w, (; nsequences=1, sequence=[1], seed=UInt64(1)))
        @test next_quantum!(built, 1) == (busy => Cycles(2e6))
    end

    @testset "a workload of cycles with no nominal frequency runs, its progress NaN" begin
        # It was once refused at setup, though the nominal frequency changes no timing and
        # only the account of progress reads it.
        @test _workload_on(
            fixture,
            [SampleLibrary(library; idle=quiet) => [:COMPUTE, :MEMORY]];
            multiclock=:duplicate,
        ) isa ChipWorkload
        run = _dry_run_on(
            fixture, [fixed(2e6) => [:MEMORY]]; F=[2e9, 1e9], dt=1e-3, steps=4
        )
        h = only(history(run))
        @test all(isnan, h.progress) && h.nominal_progress ≈ h.steps_held .* 1e-3
        @test all(isnan, entries(run)[1].nominal_frequency)
        waits = SampleLibrary(
            [(value=busy, seconds=exactly(1e-3), weight=exactly(1.0))]; idle=quiet
        )
        h = only(
            history(
                _dry_run_on(fixture, [waits => [:MEMORY]]; F=[2e9, 1e9], dt=1e-3, steps=3)
            ),
        )
        @test all(≈(1e-3), h.progress) && h.nominal_progress == h.progress    # seconds count their time
    end

    @testset "a library that could ask for no cycles is refused, where it once drew for ever" begin
        never(d) = [(value=busy, cycles=d, weight=exactly(1.0))]
        @test_throws "sample 1's `cycles` can be 0.0" SampleLibrary(never(exactly(0.0)))
        @test_throws "can be -500000.0" SampleLibrary(
            never(ShapedGaussian(; mean=1e6, bound=1.5e6, tightness=0.5))
        )
        @test_throws "can be NaN" SampleLibrary(never(_Exactly(NaN)))
        @test_throws "has no method of `minimum`" SampleLibrary(never(_Unbounded()))
    end

    @testset "a weight needs only `rand`, an amount also a finite `minimum` and `maximum`" begin
        w = SampleLibrary([(value=busy, cycles=exactly(2e6), weight=_Unbounded())])
        built = instantiate(w, (; nsequences=1, sequence=[1], seed=UInt64(1)))
        @test next_quantum!(built, 1) == (busy => Cycles(2e6))
        w = SampleLibrary([(value=busy, cycles=exactly(2e6), weight=_Above(1.0))])
        built = instantiate(w, (; nsequences=1, sequence=[1], seed=UInt64(1)))
        @test next_quantum!(built, 1) == (busy => Cycles(2e6))
        @test_throws "can be Inf" SampleLibrary([(
            value=busy, cycles=_Above(1e6), weight=exactly(1.0)
        )])
    end

    @testset "a weight written as a number failed in the run; a number is now a draw of itself" begin
        # A weight written as a number was taken at build and failed in the run, `rand` not
        # drawing from a number; a number of cycles or seconds was refused, having no
        # `minimum`; and beside a ShapedGaussian it would have been a second type.
        fixed = SampleLibrary([(value=busy, seconds=1e-3, weight=1.0)])
        built = instantiate(fixed, (; nsequences=1, sequence=[1], seed=UInt64(1)))
        @test next_quantum!(built, 1) == (busy => Seconds(1e-3))
        around = ShapedGaussian(; mean=2e6, bound=1e6, tightness=0.5)
        mixed = SampleLibrary(
            [
                (value=busy, cycles=around, weight=1.0),
                (value=quiet, cycles=1e6, weight=3.0),
            ];
            idle=quiet,
        )
        run = dry_run(
            mixed, [1], [[1]]; F=[2e9], dt=1e-3, steps=20, nominal_frequency=[2e9]
        )
        @test sum(only(history(run)).steps_held) == 20
    end

    @testset "a sample of both kinds, of neither, or of a missing field, refused" begin
        d = exactly(1.0)
        @test_throws "gives both `cycles` and `seconds`" SampleLibrary([(
            value=busy, cycles=d, seconds=d, weight=d
        )])
        @test_throws "gives neither `cycles` nor `seconds`" SampleLibrary([(
            value=busy, cycle=d, weight=d
        )])
        @test_throws "sample 1 has no `weight`" SampleLibrary([(value=busy, cycles=d)])
        @test_throws "sample 1 has no `value`" SampleLibrary([(cycles=d, weight=d)])
    end

    @testset "a tuple where a distribution is due is refused, not drawn an element of" begin
        @test_throws "which `rand` draws an element of" SampleLibrary([(
            value=busy, cycles=(2e6, 0.5, 1e6), weight=exactly(1.0)
        )])
        @test_throws "sample 1's `weight` is (1.0, 0.0, 0.0)" SampleLibrary([(
            value=busy, cycles=exactly(1e6), weight=(1.0, 0.0, 0.0)
        )])
    end

    @testset "distributions of two types in one role are refused" begin
        @test_throws "the samples' `cycles` and `seconds` are of the types ShapedGaussian, _Exactly" SampleLibrary([
            (value=busy, cycles=exactly(1e6), weight=exactly(1.0)),
            (value=busy, seconds=_Exactly(1e-3), weight=exactly(1.0)),
        ])
        @test_throws "the samples' weights are of the types" SampleLibrary([
            (value=busy, cycles=exactly(1e6), weight=exactly(1.0)),
            (value=busy, cycles=exactly(1e6), weight=_Exactly(1.0)),
        ])
    end

    @testset "an empty library, a mix that cannot be drawn, or a length below 1, refused" begin
        @test_throws "needs at least one sample" SampleLibrary(NamedTuple[])
        @test_throws "`mix` blends 0 samples" SampleLibrary(library; mix=[0 => 1.0])
        @test_throws "`mix`'s probabilities sum to 0" SampleLibrary(library; mix=[1 => 0.0])
        @test_throws "`length` is 0" SampleLibrary(library; length=0)
    end
end

@testset "time inside a step" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    heavy = CMOSActivity(2e-9, 0.0, 0.0)
    alone(sequences, streams=[1], clocks=[[1]]; kw...) =
        dry_run(TraceData(sequences; idle=quiet), streams, clocks; F=[1e9], kw...)
    function rows(r; entry=1)
        h = only(history(r))
        return [
            (h.start[i], h.steps_held[i], h.state[i], h.ceq[i]) for
            i in eachindex(h.entry) if h.entry[i] == entry
        ]
    end

    @testset "Quanta far shorter than a step are weighted by their exact time, not lost" begin
        # A quarter and three quarters of 2^-20 of a step: rounded to a grid of 2^-20 of a
        # step, every busy Quantum fell between two marks, and the step read as quiet.
        dt = 1.0
        r = alone(
            [[dt / 2^22 => busy, 3dt / 2^22 => quiet]];
            dt,
            steps=1,
            at_end=:restart,
            until=:limit,
        )
        ((_, _, _, ceq),) = rows(r)
        @test ceq ≈ 0.25 * busy.ceq + 0.75 * quiet.ceq rtol = 1e-9
    end

    @testset "a Quantum cut at every call ends on its own step, not drifting off it" begin
        # What was left of it was counted down in seconds at every call, a rounding each time:
        # after 2 × 10^5 calls its end was a step early, and the next Quantum's first step held
        # a sliver of it.
        n, dt = 2 * 10^5, 1e-3
        r = alone([[n * dt => busy, 2dt => heavy]]; dt, steps=0)
        now = 0
        while now < n + 2
            now += next_input!(r, [1e9], (), 1, dt)
        end
        h = only(history(r))
        last_busy = findlast(==(busy.ceq), h.ceq)
        @test h.start[last_busy] == n - 1
        @test (h.start[last_busy + 1], h.ceq[last_busy + 1]) == (n, heavy.ceq)
    end

    @testset "Quanta far shorter than a step do not push the run's end later" begin
        # Read as on a step boundary, an end is moved by rounding only: 100.5 steps of them
        # end in the 101st.
        r = alone([repeat([30e-6 => busy, 20e-6 => heavy], 2010)]; dt=1e-3, steps=200)
        @test sum(n for (_, n, state, _) in rows(r) if state === :run) == 101
    end

    @testset "an end half a µs short of a step boundary is not moved onto it" begin
        # 0.0429995 s: 42 whole steps, then one of 0.9995 busy and the idle value.
        r = alone([[0.0429995 => busy]]; dt=1e-3, steps=50)
        @test rows(r)[1][1:2] == (0, 42)
        @test rows(r)[2][4] ≈ 0.9995 * busy.ceq + 0.0005 * quiet.ceq rtol = 1e-9
    end

    @testset "a length written as a decimal holds its whole steps" begin
        # 0.043 / 0.001 is 42.99999999999999 in Float64.
        r = alone([[0.043 => busy]]; dt=1e-3, steps=50)
        @test first(rows(r)) == (0, 43, :run, busy.ceq)
    end

    @testset "a short barrier wait holds the idle value" begin
        # Stream A works 2 µs, then waits for Stream B, whose repetition lasts 2.5 µs: A idles
        # 0.5 µs of every 2.5, a fifth of the time. Waits shorter than a thousandth of a step,
        # 1 µs here, were once skipped, and A showed as running the whole step.
        sequences = [
            [Quantum(busy, Seconds(2e-6), (2 => 1,))], [Quantum(heavy, Seconds(2.5e-6))]
        ]
        r = alone(
            sequences, [1, 2], [[1], [1]]; dt=1e-3, steps=3, at_end=:restart, until=:limit
        )
        # The first step holds A's first wait, 2.5 µs; the second, 400 whole repetitions.
        second = only(s for s in rows(r) if s[1] == 1)
        @test second[4] ≈ 0.8 * busy.ceq + 0.2 * quiet.ceq rtol = 1e-12
    end
end

@testset "repetitions that take no time" begin
    busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1)
    given = (; F=[1e9, 0.5e9], dt=1e-3, steps=10, nominal_frequency=[1e9, 1e9])
    run(sequences, streams, clocks; kw...) =
        dry_run(TraceData(sequences; idle=quiet), streams, clocks; given..., kw...)

    @testset "a sequence of no length under :restart once started again for ever" begin
        # Each restart ended at once, inside one step, for ever. As the limit of ever shorter
        # repetitions, it has made all of them at once: the run ends there, at any count.
        r = run([[0.0 => busy]], [1], [[1]]; at_end=:restart, until=3)
        @test r.now == 0 && isempty(only(history(r)).entry)
        # One a thousandth of a step long takes time: it repeats as asked, its three
        # repetitions inside the first step.
        r = run([[1e-6 => busy]], [1], [[1]]; at_end=:restart, until=3)
        @test r.now == 1
        # One that takes time repeats as asked.
        r = run([[0.0 => busy, 0.001 => quiet]], [1], [[1]]; at_end=:restart, until=3)
        @test r.now == 3
    end

    @testset "Entries that may wait, of no length, once started again for ever" begin
        linked = run(
            [[busy => Cycles(0.0)]],
            [1],
            [[1, 2]];
            at_end=:restart,
            until=3,
            multiclock=:link,
        )
        @test linked.now == 0
        # A group restarting together, every repetition of no time, once threw a deadlock.
        together = run(
            [[0.0 => busy], [0.0 => quiet]],
            [1, 2],
            [[1], [1]];
            at_end=:restart_together,
            until=3,
        )
        @test together.now == 0
    end

    @testset "a number of ends waits only for the Streams that repeat" begin
        # A Stream that is not started again once kept `until = 3` from ever being reached,
        # and the run went on to the simulation's limit.
        r = run(
            [[0.001 => busy], [0.002 => quiet]],
            [1 => (at_end=:restart,), 2],
            [[1], [1]];
            until=3,
        )
        @test r.now == 3
        @test run([[0.0 => busy]], [1], [[1]]; at_end=:idle, until=3).now == 0
    end

    @testset "a model that gives nothing under :restart reaches every end" begin
        r = dry_run(
            _Empty(), [1 => (idle=quiet,)], [[1]]; given..., at_end=:restart, until=2
        )
        @test r.now == 0
    end

    @testset "an empty Stream, once refused, is a sequence of no length" begin
        # `[[]]` was refused while `[[0.0 => a]]`, the same under the limit, was taken.
        empty_beside = TraceData(
            [[0.001 => busy], Pair{Float64,CMOSActivity}[]]; idle=quiet
        )
        r = dry_run(empty_beside, [1, 2], [[1], [1]]; given..., until=:last)
        @test r.now == 1                       # the first Stream's 1 ms, the second's none
        @test only(history(r)).ceq[only(history(r)).entry .== 2] == [quiet.ceq]
        untyped = TraceData([[0.001 => busy], []]; idle=quiet)
        @test untyped.keys == empty_beside.keys
        @test run([[]], [1], [[1]]; at_end=:restart, until=3).now == 0
        @test requirement_type(
            instantiate(TraceData([[]]; idle=quiet), (; nsequences=1, sequence=[1]))
        ) === Seconds
        @test_throws "the trace holds no Quantum and no idle value" TraceData([[]])
    end

    @testset "a barrier on a Stream that will not start again passes" begin
        # Waiting on a Stream for a repetition or a count it never reaches once threw that
        # the Entries waited for each other with none able to go on.
        heavy = CMOSActivity(2e-9, 0.0, 0.0)
        again = dry_run(
            TraceData(
                [fill(0.001 => busy, 2), [Quantum(heavy, Seconds(1e-3), (1 => 1,))]];
                idle=quiet,
            ),
            [1, 2 => (at_end=:restart,)],
            [[1], [1]];
            given...,
            until=:limit,
        )
        h = only(history(again))
        second = (h.entry .== 2) .& (h.repetition .== 3)
        @test any(second) && all(==(:run), h.state[second])
        beyond = dry_run(
            TraceData(
                [fill(0.001 => busy, 2), [Quantum(heavy, Seconds(1e-3), (1 => 5,))]];
                idle=quiet,
            ),
            [1, 2],
            [[1], [1]];
            given...,
        )
        h = only(history(beyond))
        b = h.entry .== 2
        @test h.start[b][findfirst(==(heavy.ceq), h.ceq[b])] == 2     # once A has ended
    end

    @testset "a Stream's restart lets go of a barrier at once, not at its next Quantum" begin
        # Stream 1 serves 2 Quanta of 1 ms and starts again; Stream 2 waits for it to serve 3.
        # At 2 ms it is a repetition ahead, and the barrier holds then: the release once waited
        # for the next Quantum's end, at 3 ms.
        heavy = CMOSActivity(2e-9, 0.0, 0.0)
        trace = TraceData(
            [fill(0.001 => busy, 2), [Quantum(heavy, Seconds(1e-3), (1 => 3,))]]; idle=quiet
        )
        h = only(
            history(
                dry_run(
                    trace, [1 => (at_end=:restart,), 2], [[1], [1]]; given..., until=:limit
                ),
            ),
        )
        b = h.entry .== 2
        @test h.start[b][findfirst(==(heavy.ceq), h.ceq[b])] == 2
    end
end

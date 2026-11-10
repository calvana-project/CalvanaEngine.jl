```@meta
CurrentModule = CalvanaEngine
```

# How the workload is built, and why

This page is for someone extending the workload, writing a model of their own, or reading the
results of a run as a scientist would: what the [`Workload`](@ref CalvanaEngine.Workload)
module computes, stated precisely, and the reasons behind each part of its design. The
[developer page](../developer.md) says what each value is and
which call makes it; the docstrings say how to call each name. This page says why it is built
the way it is.

The words in italics are the [glossary](@ref glossary-workload)'s.

## What the workload is for

A chip's dynamic power depends on what the chip is doing. The power models
([`Power`](@ref CalvanaEngine.Power)) compute it from a few numbers per *Channel*, such as the
switched capacitance `C_eq` of [`CMOSActivity`](@ref CalvanaEngine.Power.CMOSActivity), and the
workload is what writes those numbers: for each [*Activity*](@ref glossary-power), at each step
of the simulation, the values that hold there.

The simulation advances in **control intervals**: stretches of many steps, hundreds to
thousands, over which the frequency of each clock domain, `F`, and the voltage of each voltage
domain, `V`, are fixed. A controller may change them only between two intervals. Within an
interval the simulation runs this loop:

```julia
# One control interval of N steps of dt, at the frequencies F and voltages V.
k = 0
while k < N
    n = next_input!(wl, F, V, N - k, dt)     # the steps the values now written hold
    n == 0 && break                          # the run has ended
    dynamic_power!(chip_power, V, F, activity_values(wl))
    for _ in 1:n
        static_power!(chip_power, T)         # and one step of the thermal model
    end
    k += n
end
```

[`next_input!`](@ref CalvanaEngine.Workload.next_input!) is called **once per event**, each
time some values change, not once per step: it writes the values and returns how many steps
they hold. Dynamic power is recomputed only then, because between two events nothing it reads
changes.

Three properties shape the rest of the design:

- **The workload's timing is closed-loop.** A piece of work bound by the clock takes longer at
  a lower frequency: each *Quantum* carries the law of its time, which the manager evaluates at
  the frequency in force, so the steps cannot be computed ahead of the simulation. What the work
  is does not depend on the run: a model is told neither the frequency nor the voltage, and a
  decision that depends on how the run goes is the simulation's.
- **It runs inside the simulation's loop.** Every call allocates nothing, and checks nothing that
  setup could check once.
- **Its result is an account, not a metric.** A run keeps what was served, when and at what
  speed; utilisation, slowdown or throughput are computed from that afterwards.

## The objects: *Streams*, *Entries*, *Channels*

```text
 Activity  COMPUTE ──► Stream  (the sequence of COMPUTE's values a workload runs)
                         │
                         ├─► Entry (COMPUTE, clock A) ──► every dynamic Channel of COMPUTE on clock A
                         └─► Entry (COMPUTE, clock B) ──► every dynamic Channel of COMPUTE on clock B
```

- A **[*Stream*](@ref glossary-workload)** is the sequence of values one *Activity* is given.
  A workload runs one or more *Streams*; [`workload`](@ref CalvanaEngine.Workload.workload)
  pairs each workload with the *Activities* it runs, by name, and refuses an *Activity* run by
  two workloads or by none.
- An **[*Entry*](@ref glossary-workload)** is one *Stream* on one clock domain. The *Tiles* an
  *Activity* drives may sit in several clock domains, and work bound by the clock progresses at
  each domain's own rate: the same *Stream* is at different points of its sequence on two
  clocks. Each *Entry* therefore has its own position in the sequence. `multiclock` says how the
  *Entries* of one *Stream* relate. With `:duplicate`, each runs the sequence at its own pace.
  With `:link`, they wait for each other at the end of each *Quantum*, the faster holding an
  idle value meanwhile.
- A **dynamic [*Channel*](@ref glossary-power)** is split by *Activity*, voltage domain, clock
  domain and power model ([`dynamic_channels`](@ref CalvanaEngine.Power.dynamic_channels)). An
  *Entry* ``(s, c)`` feeds every dynamic *Channel* of its *Activity* on clock ``c``, whatever its
  voltage domain and power model. The voltage does not split an *Entry*, because nothing in the
  workload's progress depends on it.

Formally, with ``C(s)`` the clock domains of the *Tiles* of *Stream* ``s``'s *Activity*:

```math
\mathcal{E} = \{ (s, c) : c \in C(s) \}, \qquad
(s, c) \;\longrightarrow\; \{ \text{Channels } (a(s), v, c, j) \text{ for every } v, j \}.
```

The routes from *Entries* to *Channels* are worked out once, at setup, and the manager copies
each *Entry*'s value to its *Channels* when it changes (`_fan_out!` in
`src/workload/chip_workload.jl`).

## The division of labour: a model gives *Quanta*, the manager makes the steps

A workload model says what happens. It does not deal with steps at all. Its one hot-path method
is [`next_quantum!`](@ref CalvanaEngine.Workload.next_quantum!), which gives *Entry* `e`'s next
**[*Quantum*](@ref glossary-workload)**: one *Activity* value and how much work it holds,

```julia
next_quantum!(w, e) -> value => requirement   # or nothing, at the sequence's end
                          -> Quantum(value, requirement, after)   # one that waits: see below
```

for example `busy => Cycles(2.6e6)`, 2.6 million cycles of a busy core, or
`quiet => Seconds(5e-4)`, half a millisecond of a measured trace. A model adds
[`rewind!`](@ref CalvanaEngine.Workload.rewind!), to go back to the start of a sequence, and
names the types it gives, [`activity_type`](@ref CalvanaEngine.Power.activity_type) and
[`requirement_type`](@ref CalvanaEngine.Workload.requirement_type). Everything about time is the
manager's, [`ChipWorkload`](@ref CalvanaEngine.Workload.ChipWorkload):

| Done once, by the manager, for every model | Where |
|---|---|
| reading a *Quantum*'s end within the [*Quantum boundary snap*](@ref glossary-workload) of a step boundary as on it, the time moved carried to the next *Quantum* | `_ending`, `_snapped`, `stepping.jl` |
| holding the [*Long-run average*](@ref glossary-workload) of a sequence that repeats many times a step, in place of serving every repetition | `_average!`, `_fill_mean!`, `averaging.jl` |
| mixing the *Quanta* that fall within one step into one value | `_mixed`, [`combine_activities`](@ref CalvanaEngine.Power.combine_activities) |
| serving each *Quantum* at its *Entry*'s frequency, and serving what is left at a new one | `_serve_alone!`, `_left_after` |
| cutting at the end of a control interval, and resuming in the next | the `steps_left` cap, `_serve_alone!`, `_fill!` |
| what a *Stream* does at its end, inside the step it ends in | `_end!`, `_after` |
| waiting at barriers, exactly within a step | `_ready`, `_finish!`, `_hold_waiting!` |
| the account of progress | `_account` |
| the history | `_record!` |

**Why.** These jobs are functions of the *Quanta* alone, never of what produces them: a trace
and a stochastic model round, mix, cut and wait in the same way. Written into each model, they
would be written once per model and get their own defects at the seams: the step a *Stream*
ends in, a restart rounded up to the whole step, a rounding error drifting over a long run,
a barrier that ends the step for every partner. Written once in the manager, every model gets
them right, and a new model is a short file. The costs, accepted on purpose:

- A model cannot round to the step in its own way.
- A value cannot change inside a *Quantum*: a ramp is a sequence of short *Quanta*.
- A model cannot wait on a condition of its own that is not expressed as other *Streams*'
  progress (see [waiting](@ref workload-waiting)).

## Requirements, service and the *Entry*'s state

A *Quantum* ``q`` is a pair ``(x_q, R_q)``: an *Activity* value ``x_q`` and a **requirement** ``R_q``,
an [`AbstractRequirement`](@ref CalvanaEngine.Workload.AbstractRequirement). A requirement has
a kind ``\kappa`` and an **amount** ``r_q \ge 0`` in that kind's unit
([`amount`](@ref CalvanaEngine.Workload.amount)); a *Quantum* of amount ``0`` is served at once.
Each kind defines one function, its **service rate** ``\mu_\kappa(F)``: how much of its unit
is served per second at frequency ``F`` ([`service_rate`](@ref CalvanaEngine.Workload.service_rate)).

| Kind | Amount ``r`` | Service rate ``\mu(F)`` | Time at a fixed ``F`` |
|---|---|---|---|
| [`Seconds`](@ref CalvanaEngine.Workload.Seconds) | seconds | ``1`` | ``r``, whatever ``F`` |
| [`Cycles`](@ref CalvanaEngine.Workload.Cycles) | cycles | ``F`` | ``r / F`` |
| a caller's own, e.g. cycles each stalling ``s`` seconds on memory | cycles | ``F / (1 + s F)`` | ``r (1/F + s)`` |

A kind of the engine's own is built the same way: the roofline, an add-on, bound by the clock up
to a knee and by memory above it ([The roofline](roofline.md)).

These are the terms of queueing theory for a job in a time-shared system (Kleinrock and
Coffman, 1967): a *service requirement* served at a *service rate*, the service received so far
the *attained service*, and what is still owed the *residual*.

A *Quantum* started at time ``t_0`` ends at the first ``t_1`` by which it has been served its whole
amount:

```math
\int_{t_0}^{t_1} \mu_\kappa\big(F(t)\big)\,\mathrm{d}t = r_q .
```

Since ``F`` is constant over each control interval, the integral is a sum of pieces, each served
at one frequency.

**The *Entry*'s state is its residual, in the requirement's own unit.** The manager keeps, for
each *Entry*, the value ``x`` and the kind of its current *Quantum*, and the residual ``\rho``:
cycles still owed for `Cycles`, seconds still owed for `Seconds` (the field `left` of
`_Bound`, in `src/workload/chip_workload.jl`). The residual does not depend on the frequency.
Time is derived from it whenever the *Entry* is served, at the frequency in force:

```math
t_\text{left} = \frac{\rho}{\mu_\kappa(F)} .
```

A *Quantum* of cycles cut at the end of an interval, with ``\rho`` cycles left, takes
``\rho / F'`` seconds at the next interval's frequency ``F'``; one of seconds takes ``\rho`` seconds,
whatever ``F'``. A model is never told that the frequency changed and never retimes anything.

**Why this unit.** Work bound by the clock (instructions issued at the core's rate) is counted
in cycles. Work whose time the core's clock does not set (a memory access, a device, a measured
trace) is counted in seconds. Any other kind that has a rate fits as a new subtype with two
methods; the manager runs it unchanged. A model may give *Quanta* of several kinds,
`requirement_type(w) = Union{Cycles,Seconds}`. Julia stores such a small union inline and
branches on it without dynamic dispatch. A model of one kind names that kind alone, so it pays
nothing for the possibility.

## Time inside a step: the *Quantum boundary snap*

The simulation's time is discrete, steps of ``\Delta t``; a *Quantum*'s end is not. Within a
step, the manager keeps instants as fractions of the step, and weights each *Quantum* by its
exact time in the step. What is left of a *Quantum* is kept as the steps ``\rho`` it still
takes at the pace ``p = \mu_\kappa(F)\,\Delta t`` it was last counted at, the service one step
gives it. While the pace holds, ``\rho`` is never touched but to take whole steps off it,

```math
\rho \leftarrow \rho - h \quad \text{after a hold of } h \text{ steps},
```

which is exact in floating point. At a new pace ``p'``, from a new ``F`` or ``\Delta t``, it is
converted once, ``\rho \leftarrow \rho\, p / p'`` (`_retimed`). A *Quantum* held over many
calls therefore ends where it should, however often the simulation calls: counted down in
seconds instead, with a rounding at every call, a *Quantum* of ``2 \times 10^5`` steps of
1 ms cut at every call ends a whole step early.

**The snap.** Floating point puts an end meant to fall on a step boundary just off it:
``0.043 / 0.001`` is ``42.99999999999999``, and ``0.1 + 0.2`` lands an ulp past ``0.3``. Read
as it is, such an end holds 42 whole steps and mixes a sliver of the next *Quantum* into a
43rd. The manager reads an end within ``s`` of a step boundary as on it, ``s`` the
[*Quantum boundary snap*](@ref glossary-workload) (the `quantum_boundary_snap` keyword of
[`workload`](@ref CalvanaEngine.Workload.workload), ``10^{-3}`` of a step unless given), and
never less than two units in the last place of the boundary, the most a duration over a step,
both written as decimals, can be off by. The snap applies at step boundaries only: a *Quantum*
that ends inside a step is weighted by its exact time, however short.

**The carry.** A snapped end moves by ``\sigma``, with ``|\sigma| \le s``. That time is
carried to the *Entry*'s next *Quantum*, which ends at ``f + \rho + \sigma`` from the step's
start, ``f`` the fraction of the step already filled (`_ending`), so an *Entry*'s timeline is
never more than ``s`` off, however many of its ends are snapped. Without the carry, *Quanta* shorter than ``s`` are stretched at nearly every step boundary, and a run of
them falls later by up to ``s`` a step: 100.5 steps of *Quanta* of 0.03 and 0.02 of a step ran
for 112 at ``s = 0.1``.

**A wait at a barrier is never snapped.** Only two instants within floating-point rounding of
each other, ends meant to coincide that sums of decimals in a different order put a few ulps
apart, are read as one. A wait shorter than ``s`` still holds the idle value: waits fall
anywhere in a step, not once a boundary as ends do, so skipping them would show an *Entry* that
works 2 µs and waits 0.5 µs, at the default ``s`` of 1 µs in steps of 1 ms, as running the
whole step where it runs four fifths of it.

**The snap is also the length under which a sequence that repeats is averaged.** One that
starts again in less than ``s`` of a step is not served repetition by repetition: its *Entry*
holds its [*Long-run average*](@ref glossary-workload), which differs from serving it by less
than one repetition's worth of value a step, under the same ``s`` (see *A Stream's end, and the
run's*, below).

**What the snap costs.** Each snapped end moves at most ``s`` of a step of time from one
*Quantum* to the next, beside the boundary, and nothing accumulates. At the default, a
thousandth of a step.

**Why the carry is kept.** Carrying the moved time costs about 47 instructions a call of
[`next_input!`](@ref CalvanaEngine.Workload.next_input!) on the nominal chip of 64 *Tiles*,
2.2 % of an event that writes every *Entry*, and allocates nothing (Julia 1.12.7, counted by
the CPU's counters). That is cheap against what it prevents: without it, a workload whose
*Quanta* are shorter than the snap runs late by up to ``s`` a step, with no error to say so.
Where absorbing a user's poor choice would cost the hot loop dearly, the limit would be
documented instead.

**Why the weights are exact.** Rounding every end to a grid of ``m`` points a step rounds each
*Quantum*'s weight with it: a *Quantum* shorter than ``\Delta t / m`` can vanish from the mix,
and *Quanta* of a quarter and three quarters of a grid interval read as the second alone,
whatever ``m`` is, so no fixed ``m`` suits every workload. With exact weights, only an end close
to a step boundary is moved, where missing it by a rounding would cost a row of the history and
a sliver of a step.

## A step's value: the mix of its *Quanta*

When several *Quanta* fall within step ``k``, the *Entry*'s value for that step is their
combination, each weighted by the fraction ``k_q`` of the step it holds:

```math
\bar{x}_k = \operatorname{combine}\big(\{x_q\}, \{k_q\}, F\big), \qquad
\sum_q k_q = 1 ,
```

through [`combine_activities`](@ref CalvanaEngine.Power.combine_activities), at the *Entry*'s
frequency ``F``, which is constant within a step: an *Entry* runs on one clock domain, and a
step never crosses a control instant. It defaults to the field-wise weighted mean,
``\bar{x}_k = \sum_q k_q\, x_q``, whatever ``F``.

**Why the mean is right for the CMOS model.** At a fixed ``V`` and ``F``, the CMOS power

```math
P(x) = V^2 \big(F\, C_\text{eq} + C_\text{off}\big) + P_\text{act}
```

is linear in the fields ``x = (C_\text{eq}, C_\text{off}, P_\text{act})``, so the power of the
mean is the mean of the powers, ``P(\bar{x}_k) = \sum_q k_q\, P(x_q)``. The step's energy,
``\Delta t \cdot P(\bar{x}_k)``, is exactly the energy of its *Quanta*. Holding one
value per step therefore loses nothing for the thermal model, which takes one power per step.

**Where the mean is wrong.** An *Activity* type with an integer field adds a method of
`combine_activities`. So does a type whose power is not linear in its fields, since then the
power of the mean is not the mean of the powers: a value whose switching is capped by a knee,
``P(x) = V^2 \min(F, \kappa)\, C_\text{eq}``, held half a step each with knees of 25 and
0.625 GHz at 2 GHz, switches at a mean rate of 1.31 GHz, while the mean knee, 12.8 GHz, caps
nothing and gives 2 GHz, +52 %. Combined for ``F``, its features evaluated there, such a type
is exact again whenever its power is linear in those features at ``F``, here
``\min(F, \kappa)\, C_\text{eq}``. The function lives in
[`Power`](@ref CalvanaEngine.Power), beside the *Activity* types, because only the type's
author knows how its values combine; the manager gives it the frequency, which only the manager
knows. The mix is not told ``V``, since one *Entry*'s *Channels* may sit on several voltage
domains: a type whose power is not linear in its fields and depends on ``V`` other than through
a factor common to its values is mixed with an error in energy, which a smaller step does not
remove once its *Quanta* are shorter than a step.

## Events and holds

Each call to [`next_input!`](@ref CalvanaEngine.Workload.next_input!) writes only the *Entries*
whose values have run out, and returns the steps until the first next one does.

- **A step covered by one *Quantum*.** If the current *Quantum* covers the step from its start,
  its end, snapped, at ``a \ge 1`` steps, the *Entry* is given a **hold** of whole steps,
  ``h_e = \min(\lfloor a \rfloor, L)``, where ``L`` is `steps_left`. Its work for those ``h_e``
  steps is taken off its residual at once.
- **A step that mixes.** Otherwise the step is filled *Quantum* by *Quantum*, ending one and
  starting the next, and holds for ``h_e = 1``.
- **The call returns** ``n = \min_e h_e \le L``. It then takes ``n`` off every *Entry*'s hold;
  the *Entries* left at ``0`` are the ones the next call writes.

**Why events.** The number of calls is the number of instants at which some *Entry*'s values
change, which is what the power models need, and no more. An *Entry* whose *Quantum* spans
hundreds of steps costs one call. A call costs a pass over the *Entries* in integers, plus the
serving of the due ones; at the nominal size of 8 to 64 *Channels*, that pass is small.

## Control intervals: `steps_left`

`steps_left` is the number of steps left in the current control interval. A hold never
reaches past it, so no hold crosses into the next interval. At the first call of each interval,
every *Entry* is written again, and the time of its current *Quantum* is recomputed from its
residual at the new frequency, ``\rho/\mu_\kappa(F')``. The contract with the simulation is:

- **`F` and `V` stay the same between two calls**, except at the start of a new interval, which
  the previous calls' `steps_left` reached exactly.
- **The simulation runs exactly the ``n`` steps returned** before calling again.
- **`steps_left` is at least 1.** `next_input!` returns ``0`` only at the run's end.

**Cut invariance.** Where the run is cut does not change it: the same values, progress and end
come out whether the simulation stops at every step or only where the frequency changes. The
manager's state at a cut is its residuals in steps, their pace, the carried time and the integer
step count, and all resume exactly, since a cut takes whole steps off a residual.

**Why holds are paid for when written, not kept revocable.** An alternative keeps every hold
open past the end of the interval and, at each call, takes back the holds of the *Entries*
whose clock changed. It pays only when control instants come every few steps, or at moments
not known in advance. In the intervals the engine is built for, hundreds to thousands of steps
long, serving every *Entry* once per interval is a small cost against the interval's steps, and
needs no branch on whether `F` changed. Recomputing every *Entry* at every call instead would
redo the division for all of them at each workload event, where now only the due ones are
served. `V` is not tracked at all. A *Quantum*'s value is fixed when it is drawn, and its
duration depends on `F` alone. `V` is read only by a
[`Reroute`](@ref CalvanaEngine.Workload.Reroute)'s delivery, and every *Entry* is delivered
again at each interval.

## The account of progress

For each event the manager records two numbers per *Entry*, in seconds. With ``F_i`` the frequency
of each piece ``i`` of ``\tau_i`` seconds served in the event, and ``\hat{F}`` the *Entry*'s nominal
frequency:

```math
\text{progress} = \sum_i \tau_i \, \frac{\mu_{\kappa_i}(F_i)}{\mu_{\kappa_i}(\hat{F})},
\qquad
\text{nominal progress} = \sum_i \tau_i .
```

**progress** is the time the work served would take at the nominal frequency. **nominal
progress** is the time it was served. For `Cycles` a piece counts ``\tau F / \hat{F}``, and for
`Seconds` ``\tau`` at any frequency. Their ratio is the speed relative to nominal: ``F/\hat{F}``
for work bound by the clock, ``1`` for work that is not, and in between for a mix.

- **The nominal frequency** is a property of each clock domain, given once at setup
  (`nominal_frequency` in [`workload`](@ref CalvanaEngine.Workload.workload)), and never the
  frequency the run starts at. It changes no timing: only the account reads it. A workload
  asking only for `Seconds` needs none; any other is refused at setup without one.
- **Why time, and not cycles.** Within one step an *Entry* may serve a *Quantum* of cycles and
  then one of seconds; counting each as its time at the nominal frequency puts both in one unit.
  Take one step of 1 ms at 1 GHz, nominal 2 GHz: 0.5 ms serves ``5\times10^5`` cycles, which take
  0.25 ms at 2 GHz, and 0.5 ms serves 0.5 ms of seconds. The progress is 0.75 ms; counting the
  seconds as the cycles that passed, or as nothing, would both give 0.5 ms. The same scaling is
  Linux's frequency invariance, which scales the time a task runs by the current frequency over
  a reference one, so that load measured at a low clock compares with load at a high one.
- **At 0 Hz** a *Quantum* of cycles is not served: its time counts in the nominal progress and
  nothing in the progress.

[`report`](@ref CalvanaEngine.Workload.report) gives the current event's account while the run
goes on, which is what a governor would read. [`history`](@ref CalvanaEngine.Workload.history)
keeps every event's.

## A *Stream*'s end, and the run's

When an *Entry*'s sequence ends, which [`next_quantum!`](@ref
CalvanaEngine.Workload.next_quantum!) signals with `nothing`, what follows is decided by its
*Stream*'s `at_end`, **at the instant the sequence ended**, not at the next step:

| `at_end` | the rest of the step, and after |
|---|---|
| `:idle` (default) | the *Stream*'s idle value |
| `:hold` | the last value |
| `:restart` | the sequence again from its start ([`rewind!`](@ref CalvanaEngine.Workload.rewind!)), inside the same step |
| `:restart_together` | the idle value, until every such *Stream* of the workload has ended; then all start again at that moment |

`until` decides when the whole run ends: at the first *Stream*'s end, once every *Stream* has
ended (the default), once each has ended ``n`` times, or never. The run ends with the step the
deciding end falls in, and the history is cut there. A *Stream* that is not started again,
under `:idle` or `:hold`, has reached every number of ends once it ends, so that ``n`` waits
only for the *Streams* that repeat.

**A repetition that takes no time** ends at the instant it started: every *Quantum* of length
zero, or a model that gives nothing. Started again, it would end
again at once, for ever, inside one step. The manager takes the limit of ever shorter
repetitions instead: at that instant the sequence has made all of them, so it is not started
again, under `:restart` or `:restart_together`, and it counts as every end `until` can ask for.
"Took time" means any time at all, running or waiting. Every *Stream* has an idle value, its own
or its workload's ([`idle_activity`](@ref CalvanaEngine.Workload.idle_activity)); setup refuses
one without, so nothing can fail mid-run for the lack of it.

**A repetition far shorter than a step** would be served a great many times a step, each
repetition at the cost of a long one: a sequence of a billionth of a step, a billion times a
step, and one shorter than Float64 can place in the step would never fill it. Where a
sequence starts again a second time in a step, less than the
[*Quantum boundary snap*](@ref glossary-workload) of a step after the first (or, at a snap of
`0`, less than the few units in the last place the snap never goes below), its *Entry* holds
its [*Long-run average*](@ref glossary-workload) instead. With ``\lambda`` the long-run time
from one repetition to the next, ``\tau_q`` the time of each of its *Quanta* at its frequency
and ``T = \sum_q \tau_q``,

```math
\bar{x} = \operatorname{combine}\big(\{x_q\} \cup \{x_\text{idle}\},\;
\{\tau_q\} \cup \{\lambda - T\},\; F\big),
```

the same mix a step makes of the *Quanta* in it, taken over one repetition: what is not its
*Quanta* is its waits, which hold its idle value. Its progress is one repetition's every
``\lambda``, and its ends and its repetition are counted at ``1/\lambda`` by the time that
passes. Where `until` asks for a number of ends, the hold stops before the step that end falls
in, which is written on its own with the end where it falls; the run ends there as it would
have, served. The difference from serving every repetition is where in a repetition a step
starts, less than one repetition's worth of value a step, which is less than the snap.

*An *Entry* that waits for no other* repeats as often as its own *Quanta* let it,
``\lambda = T``, and its sequence drawn once gives everything. *Entries that wait for each
other*, by `link`, a barrier or `:restart_together`, stretch each other's repetitions: a
waiter faster than what it waits for repeats at that one's pace, an `AnyOf` at the fastest of
its conditions. The manager computes these times from the lengths of the *Quanta*, with
nothing run and no model copied. Each sequence that repeated within the snap in the call,
and each already averaged, is drawn once, as its average needs anyway; their repetitions are
then stepped on those lengths alone, by the rules the manager waits by: a *Quantum* starts
once the one before it has ended, its `link`ed *Entries* have served the *Quanta* before it,
and its barrier holds, the latest of an `AllOf`, the earliest of an `AnyOf`; a
`:restart_together` *Entry* starts again once every such *Entry* has ended. The stepping goes
on until each *Entry*'s ends come evenly, or until their mean spacing over the first half of
them agrees with that over all of them to within the snap; ``\lambda`` is that spacing.
Every *Entry* found to repeat in less than the snap is averaged, and the others go on being
served: one that waits for an averaged *Entry*, and repeats far less often, finds it
repetitions ahead, so its barrier holds. *Entries* that wait for each other with none able to
go on raise the same error from the computation as the run would on reaching that point.

When an averaged *Entry*'s frequency or `dt` changes, it is served again from the start of its
sequence, with every *Entry* averaged with it; where it still repeats within the snap, its
second end averages it again, at the new pace. Where in its repetition it was is lost, once,
which is less than the snap. The sequences are drawn, and so memory allocated, only at that moment
and only where *Entries* may wait for each other; a call that holds an average allocates
nothing.

**Why inside the step.** A *Stream* of 2.5 ms at steps of 1 ms has a third step that is half
work and half what follows. Only a manager that knows both where the sequence ends and what
`at_end` says can fill that step, and only if time inside a step belongs to one place.

## [Waiting: barriers within a step](@id workload-waiting)

Some *Entries* wait for others before starting a *Quantum*:

- **`multiclock = :link`.** Before starting its ``q``-th *Quantum*, an *Entry* waits until every
  other *Entry* of its *Stream* has served ``q-1``. A *Stream* on a fast and a slow clock then
  stays in step, the faster idling.
- **A barrier**, carried by a *Quantum*: `Quantum(value, requirement, after)`, with `after` a
  tuple of conditions, all of which must hold. A condition is ``s \Rightarrow c``, met once
  every *Entry* of the workload's *Stream* ``s`` has served ``c`` *Quanta* in the waiting
  *Entry*'s repetition, has gone on to a later one, or will not start again; or
  [`AllOf`](@ref CalvanaEngine.Workload.AllOf) or [`AnyOf`](@ref CalvanaEngine.Workload.AnyOf)
  of conditions, nested as deep as wanted.
- **`:restart_together`**, above.

**Why a barrier is part of the *Quantum*, and names *Streams*.** A model is written without a
chip: it knows its own *Streams*, the roles it defines, in its own order, as a trace knows its
sequences. It does not know the *Entries* or the clocks the chip gives them, so a barrier
names a *Stream*, and the manager waits for each of its *Entries*. Carried by the *Quantum*,
the barrier exists only where the *Quantum* does: no barrier can be asked for a *Quantum*
after the last. It also travels with the *Quantum* into a trace. A *Quantum* waits for the same
repetition of the *Streams* it names as its own: a sequence that starts again waits again as
the first time, and one already a repetition ahead has passed. Uses:

- **load, then compute**: compute block ``k``, on *Stream* 2, waits for *Stream* 1 to have
  loaded ``k``;
- **rounds in step**: no core starts round ``k + 1`` before every core's *Stream* has served
  round ``k``;
- **a launch**: an accelerator's kernel waits for the host's *Stream* to have prepared it;
- **the first to finish**: a reduction starts on whichever of two producers gives its result
  first, `(AnyOf(2 => k, 3 => k),)`.

Formally, with ``r(e)`` *Entry* ``e``'s repetition and ``d(k)`` the *Quanta* *Entry* ``k`` has
served in its own, a condition ``s \Rightarrow c`` holds for ``e`` where, for every *Entry* ``k``
of ``s``, ``r(k) > r(e)``, or ``r(k) = r(e)`` and ``d(k) \ge c``, or ``k`` will not start
again: it has done all it ever will, as `until` reads it, and waiting on it for more could
only wait for ever. Waiting *Entries* are written
again whenever an *Entry* their barrier names is, the soonest the barrier can change, whether
its conditions are all needed or any one.

A *Quantum* that waits is drawn when it falls due, at the end of the one before it, not when it
starts; a model is told no frequency, so the moment changes nothing it gives. `link` holds an *Entry* back before its next *Quantum* is drawn, so that every linked *Entry*
reaches its sequence's end together.

A waiting *Entry* holds its *Stream*'s idle value and starts at the instant the last condition is
met, inside a step if it falls there. Its hold across whole steps is that of the *Entry* it
waits for, so that both are written again at the same call. *Entries* that wait for each other
with none able to go on are a deadlock, and the call throws, naming them.

**Coupled or not, decided at setup.** A workload whose *Entries* can never wait (no `link`, no
`:restart_together`, a [`barrier_type`](@ref CalvanaEngine.Workload.barrier_type) of `Tuple{}`)
is served one *Entry* at a time, its state held
in local variables for the call (`_serve_alone!`). A workload whose *Entries* may wait is served
in the order its events fall within the step (`_next_event`). Both paths share the arithmetic,
written as pure functions on scalars. The faster path is taken whenever it is correct, at no
cost to the other.

## A power model and a workload are locked by a type

A dynamic power model names the *Activity* type it reads, `activity_type(::CMOSDynamic) =
CMOSActivity`, and a workload names the type it writes. Setup accepts a pairing only where the
two are the same type, and refuses it otherwise, naming both.

- **Why a type and not field names.** Two models may both have a field called `ceq` with
  different meanings. Matching by type means a model is only ever given values made for it, and
  no field is merged across models.
- **Bridging two types** is the caller's, through [`Reroute`](@ref
  CalvanaEngine.Workload.Reroute)`(w, T) do x, V, F … end`. It wraps a workload so that its
  values reach models reading `T` converted, at the voltage and frequency of each *Channel*
  they reach. No model is edited.

## What a caller writes, and what runs

A caller writes a workload without a chip: a [`TraceData`](@ref CalvanaEngine.Workload.TraceData),
phases in seconds per *Stream*, or a [`SampleLibrary`](@ref CalvanaEngine.Workload.SampleLibrary),
samples to draw from. Neither is itself a model. [`workload`](@ref
CalvanaEngine.Workload.workload) builds each into the model for one chip's *Entries*, by
[`instantiate`](@ref CalvanaEngine.Power.instantiate)`(w, setup)`. It passes `setup`, which
holds the number of *Streams*, each *Entry*'s *Stream* and a seed, and nothing else: to a model
an *Entry* is a cursor, a reader of one *Stream*'s sequence that keeps its own position in it.
Its clock, nominal frequency, how it waits for its *Stream*'s other *Entries* and its idle value
are the manager's, so a model never sees the chip:

| Written | Built | Loop | Requirements |
|---|---|---|---|
| [`TraceData`](@ref CalvanaEngine.Workload.TraceData) | [`TraceReplay`](@ref CalvanaEngine.Workload.TraceReplay) | open where it holds `Seconds` alone, closed where it holds `Cycles` | the kinds it holds |
| [`SampleLibrary`](@ref CalvanaEngine.Workload.SampleLibrary) | [`StochasticWorkload`](@ref CalvanaEngine.Workload.StochasticWorkload) | closed | `Cycles`, `Seconds`, or both, as its samples ask |

The roofline's [`RooflineKernels`](@ref CalvanaEngine.Workload.RooflineKernels), an add-on, is
written the same way and built into a `TraceReplay` of its kernels ([The roofline](roofline.md)).

**Why two halves.** What the caller writes is a formula and its parameters, reusable on any
chip. The built form holds everything that can be computed for one chip before the first step:
each *Entry*'s position, generators and buffers. This is the engine's rule for every model:
work is done once, at setup.

**The stochastic model.** Each *Quantum* blends a number of samples drawn from `mix`, chosen by
weights drawn afresh at each *Quantum*. Its value is their combination, weighted by the amount
each asks for, and its requirement is their sum. A *Quantum* is of its first sample's kind, and
blends samples of that kind only, so its amount is in one unit. The amounts are drawn from any
distribution `rand(rng, d)` accepts, such as [`ShapedGaussian`](@ref
CalvanaEngine.Workload.ShapedGaussian) or one from Distributions.jl. Every draw must be above 0,
which the constructor checks through `minimum(d)`, so a draw is never repeated. A library's
requirement type is the union of the kinds its samples ask for: only a library that mixes kinds
carries the union.

**Random numbers.** One `seed` given to [`workload`](@ref CalvanaEngine.Workload.workload)
derives a seed for each workload, and each workload a generator per *Stream*. Every *Entry* of
a *Stream* starts from a copy of the same generator, so a duplicated *Stream* draws the same
sequence on each clock, each at its own pace. A rewind restores the copy, so a restart draws the
sequence again.

## The history

[`history`](@ref CalvanaEngine.Workload.history) is a `NamedTuple` of `Vector`s, one row per
event and *Entry*. Its columns are `event`, `entry`, `state`, `repetition`, `start`,
`steps_held`, `progress` and `nominal_progress`, then one per field of the *Activity* type.

- **Each *Entry*'s rows cover every step run, with no gap**, and `state` says what wrote each
  row: `:run` for the model's *Quanta*, `:hold` or `:idle` after the end, `:wait` at a
  barrier. Every step of a run can be accounted for from the history alone, without running the
  model again.
- **A `NamedTuple` of `Vector`s is a table** to every package reading Tables.jl tables, such as
  DataFrames, CSV and Arrow, while the engine depends on none of them. Long form, one row per
  (event, *Entry*), keeps a run of any shape in one table.
- **`record = false`** keeps none, and then `next_input!` allocates nothing at all.

## A run as a trace

[`as_trace`](@ref CalvanaEngine.Workload.as_trace) turns a recorded run into a
[`TraceData`](@ref CalvanaEngine.Workload.TraceData), in one of two forms.

- **The *Quanta* the run was given** (the default). While recording, the manager logs each
  *Quantum* as the model gave it, in each sequence's first repetition, since a rewind gives the
  same sequence again, with its barrier where it has one. The trace holds one sequence per
  *Stream*, its requirements and barriers as given, so a trace with `Cycles` is closed-loop. Replayed with the run's settings and
  frequencies, it writes the same steps (cut invariance). Replayed at other frequencies, its
  cycles are retimed, as the model's own would be, wherever the model's *Quanta* do not depend on
  the frequency.
- **The steps the run wrote** (`frozen = true`): one phase of `Seconds` per history row, the
  run's frequencies built into its timing, and its mixed steps, waits and ends into its values.
  It replays the run exactly at any frequency, open-loop, with no frequency schedule needed.

**Why the *Quanta* are the default.** A trace in requirements holds strictly more than one in
seconds. Replayed closed-loop, it is retimed at any `F`. Replayed at a fixed `F`, it is the
open-loop trace of that `F`. A trace in seconds cannot be turned back into cycles: the history
gives a row's split only through its `progress` and `nominal_progress` and the row's `F`, which
the history does not keep, and never at the nominal frequency itself.

**Why one sequence per *Stream*.** The *Entries* of a *Stream* are clones of its one sequence,
each with its own position. In cycles, two *Entries* on two clocks were given the same *Quanta*
at two speeds, and their trace is one sequence. In seconds, the same *Quanta* last `[1 ms, 1
ms]` at 2 GHz and `[2 ms, 2 ms]` at 1 GHz, and no one sequence in seconds replays both. So:

- `as_trace` refuses a *Stream* whose *Entries* were given different *Quanta*, as a model that
  reads the frequency gives them.
- A frozen trace refuses a *Stream* on more than one clock domain.

**Barriers travel with their *Quanta*.** They name the trace's own *Streams*, so a trace replays
its barriers on any clocks its *Streams* are given. `link` is a *Stream* setting, given again
at replay, and needs nothing stored.

## Rules the code keeps

- **Nothing allocates in the loop.** Every buffer is allocated at setup and typed concretely:
  the *Activity* values as a vector of `isbits` structs, the requirements as a vector of one
  kind or of a small union, stored inline. At the nominal size of 8 to 64 *Channels*, a vector
  of structs was measured faster than a struct of vectors.
- **The loop checks nothing.** What can be wrong with a workload is refused at setup, naming the
  *Stream*: an *Activity* run twice or by none, a type mismatch, a *Stream* on two clocks with no
  `multiclock`, a missing idle value, a missing nominal frequency. The inputs `F`, `V` and
  `steps_left` are the simulation's to check, once, at its entry.
- **An interface has a validator that checks the interface only.**
  [`validate_workload_model`](@ref CalvanaEngine.Workload.validate_workload_model) builds a
  model for made-up *Entries* and calls each method once. Whether the values are right is for
  the model's tests and for [`dry_run`](@ref CalvanaEngine.Workload.dry_run), which runs a
  workload alone, with no chip needed.

## Where the code is

| File | Holds |
|---|---|
| `src/workload/interface.jl` | the model interface: `next_quantum!`, `rewind!`, `requirement_type`, and the optional `barrier_type`, `idle_activity`, `default_report` |
| `src/workload/quantum.jl` | `Quantum`, a *Quantum* that carries a barrier |
| `src/workload/requirement.jl` | `AbstractRequirement`, `Seconds`, `Cycles`, `amount`, `service_rate` |
| `src/workload/workload_setup.jl` | the stage `workload`: *Entries* from the chip's *Channels*, the routes, every refusal, `instantiate` and `_bind` |
| `src/workload/chip_workload.jl` | `ChipWorkload` and `_Bound`, the state kept per *Entry*; `next_input!`, holds, the run's end, delivery, the history |
| `src/workload/stepping.jl` | the stepping: instants in a step, the snap and its carry, mixing, service, the account, ends, waiting |
| `src/workload/averaging.jl` | the *Long-run average* of a sequence that repeats many times a step: finding it, timing its repetitions from the lengths of their *Quanta*, holding it, counting its ends |
| `src/workload/reroute.jl` | `Reroute` |
| `src/workload/tools.jl` | `validate_workload_model`, `dry_run`, `as_trace` |
| `src/workload/sampling.jl` | `ShapedGaussian` |
| `src/workload/models/` | `TraceData` and `TraceReplay`; `SampleLibrary` and `StochasticWorkload`; in `roofline/`, the roofline's `Roofline`, `knee` and `RooflineKernels` |
| `src/power/models/roofline_dynamic.jl` | the roofline's power, `RooflineDynamic` and `RooflineActivity` |
| `src/power/activity.jl` | `AbstractActivity`, `activity_type`, `combine_activities` |

## References

- L. Kleinrock and E. G. Coffman, *Distribution of attained service in time-shared systems*,
  Journal of Computer and System Sciences 1(3), 1967: service requirement, service rate,
  attained service.
- The Linux kernel, `Documentation/scheduler/sched-capacity.rst`, *Frequency invariance*: time
  scaled by the current frequency over a reference, `arch_scale_freq_capacity()`.

```@meta
CurrentModule = CalvanaEngine
DocTestSetup = quote
    using CalvanaEngine
    using CalvanaEngine.Vocabulary: ClockDomain, VoltageDomain
end
```

# The simulation

This page is for someone running a chip: how a simulation is set up and called, what one call
does and records, how its two layers differ, how the static power is coupled to the
temperatures, how a steady state is found, and what each part costs. The
[Discretizations](discretizations.md) page gives the numerics of the step itself; the
docstrings say how to call each name.

A [*Simulation*](@ref glossary-simulation) is one call of
[`simulate!`](@ref CalvanaEngine.Simulation.simulate!): a chip and its workload advanced some
*Steps* at the frequencies and voltages the call is given, held through it. A *Step* is one
step of the thermal model, of the fixed length `dt`; the static power is taken once a *Step*.
An *Event* is an instant at which at least one *Entry*'s values change: the dynamic power is
computed once an *Event* and holds for the *Steps* until the next. A *Run* is *Simulations* in
turn from one starting state.

The simulation has two layers:

- **The run**, [`ChipRun`](@ref CalvanaEngine.ChipRun), for a script: it is built from the
  files a run is set up from, takes the frequencies and voltages by name, checks what it is
  given, and keeps every call's record.
- **The base layer**, in [`Simulation`](@ref CalvanaEngine.Simulation), for a controller or a
  study that calls it in a loop: it takes plain vectors by code or by number, checks nothing,
  and its second form allocates nothing.

## A run

[`load_run`](@ref CalvanaEngine.load_run) builds a run from the three files of
[The files of a run](../run/files.md), at the settings of the scenario's `run:` block: the
length of a *Step*, the starting temperature, in K, how long a call runs when given no length,
the frequencies and voltages by name, the *Discretization* and the *Coupling*. A keyword of the
same name replaces any of them; the length of a *Step* and the starting temperature are
required, from the file or a keyword, and the frequencies and voltages left out are each
domain's nominal value. The thermal model is built and discretized here, once:

```jldoctest simulation
julia> using CalvanaEngine.Simulation: tile_temperatures, times

julia> study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]);

julia> run = load_run(files...)   # dt = 1e-4 s, 318.15 K and 0.12 s, from the scenario
ChipRun: 0 Simulations, 0 Steps, dt = 0.0001 s

julia> run.F, run.V   # CLK_CORE, CLK_MEM; VDD_CORE, VDD_MEM, the names sorted
([1.5e9, 1.0e9], [0.8, 0.75])
```

[`build_run`](@ref CalvanaEngine.build_run) builds the same run from what
[`load_setup`](@ref) returns and the length of a *Step*, for a setup built or changed in code;
its keywords are `load_run`'s.

`simulate!(run, duration)` runs the next *Simulation* for a duration in s, rounded up to whole
*Steps* by [`time_to_steps`](@ref CalvanaEngine.Simulation.time_to_steps), or for
`steps=` *Steps*, or, given neither, for the run's own duration; it returns its record, which
the run keeps. `F` and `V` given to a call change the values in force and stay in force for the
calls after. A call goes on from where the last left the temperatures and the workload, and ends
early where the workload ends, as its `until` says:

```jldoctest simulation
julia> simulate!(run, 0.05)
SimulationRecord: 500 Steps, 64 Events, dt = 0.0001 s

julia> simulate!(run; V=(VDD_CORE=0.9,))   # 0.12 s, but the workloads end at 0.12 s
SimulationRecord: 700 Steps, 56 Events, dt = 0.0001 s

julia> run
ChipRun: 2 Simulations, 1200 Steps, dt = 0.0001 s

julia> size(tile_temperatures(run)), times(run)[end]   # every Tile, every Step
((6, 1200), 0.12)
```

The readers of a record take the run as well, and join its calls in order:
[`temperatures`](@ref CalvanaEngine.Simulation.temperatures) (the states every *Step*),
[`tile_temperatures`](@ref CalvanaEngine.Simulation.tile_temperatures) (every *Tile*),
[`static_power_per_step`](@ref CalvanaEngine.Simulation.static_power_per_step),
[`dynamic_power_per_event`](@ref CalvanaEngine.Simulation.dynamic_power_per_event) and
[`dynamic_power_per_step`](@ref CalvanaEngine.Simulation.dynamic_power_per_step),
[`steps_per_event`](@ref CalvanaEngine.Simulation.steps_per_event),
[`event_numbers`](@ref CalvanaEngine.Simulation.event_numbers),
[`event_per_step`](@ref CalvanaEngine.Simulation.event_per_step) and
[`times`](@ref CalvanaEngine.Simulation.times). [`records`](@ref CalvanaEngine.records) gives
each call's own record. [`reset!`](@ref CalvanaEngine.reset!) puts the run back at its start,
the temperatures, the workload and `F` and `V` as they were, with no record.

Note that the readers are reached through `Simulation`, as above; `load_run`, `build_run` and
`simulate!` are exported.

## What one call does

One call runs *Events*, and each *Event* its *Steps*:

1. **An *Event*.** The workload says how many *Steps* its values hold, at the frequencies in
   force ([`next_input!`](@ref CalvanaEngine.Workload.next_input!)); the dynamic power is
   computed once from them
   ([`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!)), and with the *Boundary
   Tiles*' temperatures it becomes the input held through the *Event*. Where the workload has
   ended, the call stops.
2. **Each *Step* of it.** The static power is taken at the temperatures, as the
   [*Coupling*](@ref The-coupling) says
   ([`static_power!`](@ref CalvanaEngine.Power.static_power!)); the discretized model advances
   the states one *Step* under the held input and that power; the record keeps the states and
   the static power.

The *Boundary Tiles* are held at their temperatures through a call. The temperatures are the
caller's: the run holds them and passes them to each call; the base layer advances the vector
it is given, in place.

## The base layer

The run is built on three calls, each of which a controller or a study can make itself:

```jldoctest simulation
julia> using CalvanaEngine.Simulation: build_simulator, discretize

julia> using CalvanaEngine.Compile: ntiles

julia> base = load_setup(files...);

julia> discrete = discretize(build_thermal(base.chip), base.chip_power, 1e-4)
DiscreteThermal: 5 states, dt = 0.0001 s, ZeroOrderHold(mask=true, rtol=1.0e-7, atol=1.0e-9)

julia> sim = build_simulator(discrete, base.chip_power, base.wl_manager);

julia> T = fill(318.15, ntiles(base.chip));

julia> simulate!(T, sim, [1.5e9, 1.0e9], [0.8, 0.75], 500)   # F and V by code
SimulationRecord: 500 Steps, 64 Events, dt = 0.0001 s
```

- **[`discretize`](@ref CalvanaEngine.Simulation.discretize)**, once per `dt`: the heavy
  part, a [`DiscreteThermal`](@ref CalvanaEngine.Simulation.DiscreteThermal) read by every
  simulator built on it. Its method is a *Discretization*, below.
- **[`build_simulator`](@ref CalvanaEngine.Simulation.build_simulator)**, once per run: cheap,
  the bundle a call runs on, with its *Coupling*. It takes the chip's power and workload as its
  own: each call writes the one and advances the other.
- **`simulate!(T, sim, F, V, steps)`** returns a new record;
  **`simulate!(record, T, sim, F, V, steps)`** fills one built by
  [`SimulationRecord`](@ref CalvanaEngine.Simulation.SimulationRecord)`(sim, capacity)`, and
  allocates nothing.

**The base layer checks nothing.** `T` must hold one temperature per *Tile*; `F` and `V`, one
value per domain by code, which numbers the names sorted, whatever order the chip document
declares them in; `steps` and the record must fit. A wrong vector runs on, with wrong
temperatures or an error part way. What the base layer is given is checked once by whoever
produces it; the run is that checker for a script.

| Checked | By the run, once | By the base layer |
|---|---|---|
| the starting temperatures: their length, finite, above 0 K | when the run is built, and at `reset!` | never |
| `F` and `V`: the names, finite and not negative, every domain a *Tile* has given | at each call that gives them | never |
| a duration or a number of *Steps* | at each call | never |
| the pieces built for one chip | when the run is built | at `discretize` and `build_simulator` |

## What a call records

A [`SimulationRecord`](@ref CalvanaEngine.Simulation.SimulationRecord) holds raw data, as the
call computed it: the temperatures before the first *Step* (`start`, every *Tile*), the states'
temperatures every *Step*, the static power of every static *Channel* every *Step*, the dynamic
power of every dynamic *Channel* every *Event* and each *Event*'s *Steps*, the call's `F`, `V`
and `dt`, where the call began in the workload's history (`first_step`, `first_event`), and the
*Discretization*, the *Coupling* and the fingerprint of what was discretized. The power on each
*Tile*, domain and *Node* is read through the reports, below. The readers above give each
part; the rows,
[`temperature_rows`](@ref CalvanaEngine.Simulation.temperature_rows),
[`static_power_rows`](@ref CalvanaEngine.Simulation.static_power_rows) and
[`dynamic_power_rows`](@ref CalvanaEngine.Simulation.dynamic_power_rows), give them as tables,
with Tables.jl.

**Its size.** A record holds, each *Step*, one number per state and one per static *Channel*,
8 bytes each: on the 64 states and 64 static *Channels* of a small benchmark chip, 1 KB a
*Step*, 1 GB for 10⁶ *Steps*. A new record's memory is given to it by the operating system as
the call first writes it, which on Linux costs about 40 % of a long call on top of the
stepping (see [What it costs](@ref What-it-costs)); the second form of `simulate!`, filling a
record already used, does not pay it. A run builds a new record at each call and keeps them
all.

## The power reports

A *Channel*'s power is the power of one *Leaf*: the dynamic *Channel* of a
[*Drive*](@ref glossary-compile) that several *Leaves* share is drawn by each of them, and
each *Tile* of a *Leaf* takes its share by *Area*. So the record's *Channels* do not sum to
the chip's power; the reports carry them to the *Tiles*, through the maps, and sum them by
name:

- [`tile_power`](@ref CalvanaEngine.Power.tile_power), the power on every *Tile*, returned as a
  [`TilePower`](@ref CalvanaEngine.Power.TilePower), its parts `dynamic`, `static` and
  `total`; and [`power_density`](@ref CalvanaEngine.Power.power_density), per square metre;
- [`domain_power`](@ref CalvanaEngine.domain_power), the power of each voltage domain, clock
  domain, power model or *Class*, with a last row, `nothing`, for the *Tiles* in none;
  [`component_power`](@ref CalvanaEngine.component_power), by *Class*;
- [`node_power`](@ref CalvanaEngine.node_power), the power of one *Node*, or of every *Node*.

Each reads a run, a record with the simulator that filled it, or the power on every *Tile*,
and returns a table, a `NamedTuple` of vectors, one row a name, which Tables.jl reads as is:

```jldoctest simulation
julia> using CalvanaEngine: domain_power, tile_power

julia> tile_power(run)
TilePower: 6 Tiles, 1200 Steps

julia> r = domain_power(run, VoltageDomain);   # each row a vector over the run's Steps

julia> r.domain
3-element Vector{Union{Nothing, Symbol}}:
 :VDD_CORE
 :VDD_MEM
 nothing

julia> round.(last.(r.total); digits=2)   # W, at the run's last Step
3-element Vector{Float64}:
 20.24
  2.16
  0.0

julia> round(sum(r.total[1]) * 1e-4; digits=3)   # J: VDD_CORE's energy over the run
1.954
```

A record holds each power through its *Step*, so a domain's energy is its power summed over
the *Steps*, times `dt`, exactly. The reports allocate what they return, and over a record
fold the names into the maps, so `domain_power` and `node_power` build no *Tiles* × *Steps*
matrix; `tile_power` does, two of them, 8 bytes a *Tile* a *Step* each.

## [The coupling](@id The-coupling)

The static power depends on the temperatures, which a *Step* changes. A *Coupling* says where
in the *Step* it is taken:

- **[`ExplicitCoupling`](@ref CalvanaEngine.Simulation.ExplicitCoupling)**, the default: at
  the temperatures at the *Step*'s start, held through it. One evaluation a *Step*; its error
  over a given time is proportional to `dt`.
- **[`ThetaCoupling`](@ref CalvanaEngine.Simulation.ThetaCoupling)`(θ; passes, tol)`**: at a
  temperature `θ` of the way from the *Step*'s start to its end, which depends on that power
  in turn, so the *Step* is taken again for each corrector pass. `θ = 1/2`, the midpoint, errs
  in proportion to `dt²` from one pass on, under an exact or a second-order *Discretization*;
  each pass costs one more evaluation of the static power and one more step.

With little leakage the two agree closely; with a steep leakage at a long `dt`, the midpoint
is the more accurate.

## The steady state

Where the temperatures settle, at fixed inputs. Two questions have two answers:

- **At a fixed power**,
  [`steady_state`](@ref CalvanaEngine.Thermal.steady_state)`(thermal, P, T_boundary)`: one
  solve of the continuous model, the power `P` on every *Tile* held as given. A static power
  that rises with temperature is not followed.
- **With the static power following the temperatures**, two methods of the same function,
  which take `chip_power`: `steady_state(thermal, chip_power, F, V, values, T_boundary)`, the
  dynamic power from the frequencies, the voltages and the *Activity* values, or
  `steady_state(thermal, chip_power, p_dynamic, V, T_boundary)`, the dynamic power given. They
  iterate: the static power at the temperatures, then the steady state at that power, until no
  *Tile* moves by `tol` K.

The iteration starts from the steady state of the dynamic power alone. Where the static power
is never negative and never falls as its *Tile* warms, it climbs from there to the coolest
steady state, the one a chip warming up reaches. A leakage that outruns the cooling has no
steady state: the result says so in its `status`, and no error is thrown, so that a sweep can
map where it begins:

```jldoctest simulation
julia> using CalvanaEngine.Workload: activity_values

julia> using CalvanaEngine.Catalog: align

julia> using CalvanaEngine.Thermal: steady_state

julia> thermal = build_thermal(base.chip);

julia> F = align(base.catalog, ClockDomain, (CLK_CORE=1.5e9, CLK_MEM=1.0e9));

julia> values = activity_values(base.wl_manager);   # as the call above left them

julia> for v in (0.8, 1.2, 1.4, 1.6)
           V = align(base.catalog, VoltageDomain, (VDD_CORE=v, VDD_MEM=0.75))
           r = steady_state(thermal, base.chip_power, F, V, values, 318.15)
           settled = r.status === :converged
           println(v, " V: ", r.status, settled ? ", hottest $(round(maximum(r.T); digits=1)) " *
               "K, leakage $(round(sum(r.static); digits=1)) W" : "")
       end
0.8 V: converged, hottest 318.3 K, leakage 8.6 W
1.2 V: converged, hottest 320.3 K, leakage 167.9 W
1.4 V: converged, hottest 332.0 K, leakage 1156.7 W
1.6 V: runaway
```

The result holds `T`, every *Tile*'s temperature, `static`, the static power of every static
*Channel* at `T`, `status` and `iterations`. Only a `:converged` `T` is a steady state;
`:runaway` is certain, a power or a temperature having become infinite; `:max_iterations` and
`:oscillating` say only that the temperatures still moved after `maxiter` passes. A static model
that falls as its *Tile* warms can make the passes overshoot, which `relaxation` damps. A power
that is `NaN` is an error, naming its *Channel*, never a result. Note that the call leaves
`chip_power` at the voltages `V`, as a simulation call does.

## Discretizations, in brief

A *Discretization* turns the continuous thermal model into steps of `dt`, once per `dt`, by
[`discretize`](@ref CalvanaEngine.Simulation.discretize). The engine ships an exact step,
[`ZeroOrderHold`](@ref CalvanaEngine.Simulation.ZeroOrderHold), whose dense matrices it can
mask to keep them sparse, and three approximate ones,
[`ForwardEuler`](@ref CalvanaEngine.Simulation.ForwardEuler),
[`BackwardEuler`](@ref CalvanaEngine.Simulation.BackwardEuler) and
[`CrankNicolson`](@ref CalvanaEngine.Simulation.CrankNicolson). The default,
[`AutoDiscretization`](@ref CalvanaEngine.Simulation.AutoDiscretization), takes masked
`ZeroOrderHold` up to about 2,000 states, where building it is cheap enough; above, it takes
forward Euler where `dt` is short against the model's fastest rate, Crank–Nicolson below that
bound, and backward Euler beyond. Each step matrix is stored dense or sparse, whichever steps
faster at its fill. [Discretizations](discretizations.md) gives each method's formula, what it
does to the model's modes, what it keeps exactly, the mask, and the reasons for the default.

## [What it costs](@id What-it-costs)

Orders of magnitude, measured on one laptop (an AMD Ryzen AI 7 350 under WSL, Julia 1.12.7,
BLAS on one thread): a benchmark chip of 16 cores, each cut in four, under air, 64 states, 64
static and 6 dynamic *Channels*, at `dt = 1e-4` s under the default. Cycles count the
processor's own clock, about 4 GHz here.

| What | Cost |
|---|---|
| a *Step* | about 4,000 cycles, about 1 µs: two dense products of 64 × 64 (60 %), 64 evaluations of the leakage (27 %), copies |
| an *Event* | about a quarter of a *Step*, about half of it the workload's own call; a call whose every *Step* is an *Event* costs about 1.25 times a steady one |
| recording, in memory already in use | about 10 % of a *Step* |
| recording into a new record | about 40 % more, on a call of 10⁶ *Steps*: the operating system mapping its 1 GB as the call first writes it |
| a larger chip | about 80 cycles a state a *Step* under masked `ZeroOrderHold`, from 256 to 2,000 states; about 1.6 times that under Crank–Nicolson, past 2,000 |
| BLAS threads | nothing up to a few hundred states, where a product stays on one thread; past that, the default's step matrices are sparse. A user's exact `ZeroOrderHold` on a large chip gains time on a few threads, for more cycles |

A call of 10⁶ *Steps* on that chip takes about a second, and about 1.4 s through a new record.
A call allocates nothing in the base layer's second form, whatever the *Discretization* and the
*Coupling*.

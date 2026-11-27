# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The user's form of a simulation: a run holds the temperatures, the frequencies and
# voltages in force, and the record of every call, and checks what a caller gives it, once
# at setup and once a call. It is built on the base layer (`build_simulator`, `simulate!`,
# the records), which checks nothing per call; a controller drives the base layer directly.

"""
    ChipRun

A *Run*: *Simulations* in turn from one starting state, each going on where the last left
the temperatures and the workload, until [`reset!`](@ref). [`build_run`](@ref) builds one,
checking its settings once; [`simulate!`](@ref)`(run, duration)` runs the next *Simulation*,
checking its own; every call's [`SimulationRecord`](@ref) is kept, in order, by
[`records`](@ref).

A caller reads its fields:

- `simulator`, the [`ChipSimulator`](@ref) it runs on;
- `catalog`, the chip's names, by which `F` and `V` are given and *Tiles* are found by path
  or domain;
- `T`, every *Tile*'s temperature now, in K, by number, which each call advances in place,
  and `initial_temperature`, the start's;
- `F` and `V`, the frequencies in Hz and the voltages in V in force, by code, `NaN` for a
  domain no *Tile* has and none was given;
- `duration`, how long a call given no length runs, in s, or `nothing`.

The record's readers each have a method on a run, which reads every call's record joined:
[`temperatures`](@ref), [`static_power_per_step`](@ref), [`dynamic_power_per_event`](@ref),
[`dynamic_power_per_step`](@ref) and [`tile_temperatures`](@ref) read each column from the
record holding it, copying nothing, a binary search over the calls for each value read;
[`times`](@ref) and [`event_numbers`](@ref) count from the run's start;
[`steps_per_event`](@ref) and [`event_per_step`](@ref) allocate an `Int` an *Event* and a
*Step*; the rows follow on from record to record. The temperatures, the static power and the
times are those one *Simulation* of all the *Steps* would have recorded. Note that the
*Events* are not: each call starts an *Event* of its own, so an *Event* a call's end cuts
counts once in each call.

# Examples

With the `sim` and `catalog` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: temperatures, times

julia> run = build_run(sim, catalog; initial_temperature=318.15, V=0.8)
ChipRun: 0 Simulations, 0 Steps, dt = 0.0005 s

julia> simulate!(run, 0.001);

julia> simulate!(run, 0.0012; F=(CLK=1e9,));   # 2.4 Steps: 3

julia> run
ChipRun: 2 Simulations, 5 Steps, dt = 0.0005 s

julia> size(temperatures(run)), times(run)   # the two calls, as one
((4, 5), 0.0005:0.0005:0.0025)
```
"""
mutable struct ChipRun{S<:ChipSimulator,R<:SimulationRecord}
    "What each call runs on."
    const simulator::S
    "The chip's names, by which `F` and `V` are given."
    const catalog::CompiledCatalog
    "Every *Tile*'s temperature now, in K."
    const T::Vector{Float64}
    "Every *Tile*'s temperature at the start, in K."
    const initial_temperature::Vector{Float64}
    "Each clock domain's frequency in force, in Hz, by code; `NaN` where none was given."
    const F::Vector{Float64}
    "Each voltage domain's voltage in force, in V, by code; `NaN` where none was given."
    const V::Vector{Float64}
    "Each clock domain's frequency at the start, in Hz, by code."
    const initial_F::Vector{Float64}
    "Each voltage domain's voltage at the start, in V, by code."
    const initial_V::Vector{Float64}
    "How long a call runs when given no length, in s, or `nothing`."
    const duration::Union{Nothing,Float64}
    "Every call's record since the start, in order."
    records::Vector{R}
end

function Base.show(io::IO, run::ChipRun)
    calls, steps = length(run.records), sum(r -> r.steps, run.records; init=0)
    print(io, "ChipRun: ", calls, " Simulation", calls == 1 ? "" : "s", ", ")
    print(
        io,
        steps,
        " Step",
        steps == 1 ? "" : "s",
        ", dt = ",
        run.simulator.discrete.dt,
        " s",
    )
    return nothing
end

"""
    build_run(setup::NamedTuple, dt::Real; initial_temperature, F=nothing, V=nothing,
              duration=nothing, method=AutoDiscretization(), coupling=ExplicitCoupling())
        -> ChipRun
    build_run(sim::ChipSimulator, catalog::CompiledCatalog; initial_temperature,
              F=nothing, V=nothing, duration=nothing) -> ChipRun

Return a [`ChipRun`](@ref) at its start, its settings checked: the chip of `setup`, as
[`load_setup`](@ref CalvanaEngine.load_setup) returns it, at *Steps* of `dt` s, its thermal
model built and discretized by `method`, the static power taken as `coupling` says; or
`sim`, the names of its chip read from `catalog`.

- **`initial_temperature`**, in K, is every *Tile*'s temperature at the start, the *Boundary
  Tiles*' held through the run: one number for every *Tile*, or a vector over every *Tile*,
  by number.
- **`F`**, in Hz, and **`V`**, in V, are the clock and voltage domains' values at the start:
  one number for every domain of the kind; a `NamedTuple` or a `Dict` by name, the domains
  it leaves out at the nominal values the chip document gives them; or every domain's, by
  code, as [`align`](@ref CalvanaEngine.Catalog.align) returns them for the chip. Left out,
  every domain is at its nominal value.
- **`duration`**, in s, is how long a call given no length runs, and [`reset!`](@ref) keeps
  it. Left out, every call is given its length.

The run takes the setup's `chip_power` and `wl_manager`, or `sim`'s, as its own: each call
writes the one and advances the other. The workload is
[`reset!`](@ref CalvanaEngine.Workload.reset!) to its start. Note that two runs built from
one setup share them: building the second resets the workload under the first, and each
then goes on from where the other left it. Load the setup again for a second run.

# Errors

- `ArgumentError` where `catalog` is of another chip than `sim`; where `F` or `V` names a
  domain the chip does not declare; where it is a vector `align` did not return for this
  chip's domains of its kind, such as a plain vector; or where a domain some *Tile* has is
  left with no value, given none and with no nominal value in the chip document;
- `DimensionMismatch` where `initial_temperature` is a vector of another length than the
  *Tiles*;
- `DomainError` where a temperature is not finite or not above 0, or a value of `F` or `V`
  is not finite or below 0, and what [`time_to_steps`](@ref) throws for `duration`;
- what [`discretize`](@ref) and [`build_simulator`](@ref) throw.

# Examples

With the `sim` and `catalog` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> build_run(sim, catalog; initial_temperature=318.15)   # VDD has no nominal voltage
ERROR: ArgumentError: no `V` for the voltage domain `:VDD`, which Tiles of this chip have and the chip document gives no nominal value; give it to `build_run`
[...]

julia> run = build_run(sim, catalog; initial_temperature=318.15, V=(VDD=0.8,));

julia> run.F, run.V   # CLK at its nominal frequency
([2.0e9], [0.8])
```
"""
function build_run(
    sim::ChipSimulator,
    catalog::CompiledCatalog;
    initial_temperature::Union{Real,AbstractVector{<:Real}},
    F=nothing,
    V=nothing,
    duration::Union{Nothing,Real}=nothing,
)
    chip = sim.discrete.chip
    catalog.chip === chip || throw(
        ArgumentError(
            "`catalog` is of another chip than `sim`; give the catalog compiled with the " *
            "simulator's chip",
        ),
    )
    T0 = _initial_temperature(initial_temperature, ntiles(chip))
    F0 = _domain_values(nominal(chip, ClockDomain), catalog, ClockDomain, F, "F")
    V0 = _domain_values(nominal(chip, VoltageDomain), catalog, VoltageDomain, V, "V")
    # A duration is checked as a call would use it, so that a run never holds one a call
    # refuses.
    isnothing(duration) || time_to_steps(duration, sim.discrete.dt)
    held = isnothing(duration) ? nothing : Float64(duration)
    reset!(sim.workload)
    R = typeof(SimulationRecord(sim, 0))
    return ChipRun(sim, catalog, copy(T0), T0, copy(F0), copy(V0), F0, V0, held, R[])
end

function build_run(
    setup::NamedTuple,
    dt::Real;
    initial_temperature::Union{Real,AbstractVector{<:Real}},
    F=nothing,
    V=nothing,
    duration::Union{Nothing,Real}=nothing,
    method::AbstractDiscretization=AutoDiscretization(),
    coupling::AbstractCoupling=ExplicitCoupling(),
)
    (; chip, catalog, chip_power, wl_manager) = setup
    discrete = discretize(build_thermal(chip), chip_power, dt; method)
    sim = build_simulator(discrete, chip_power, wl_manager; coupling)
    return build_run(sim, catalog; initial_temperature, F, V, duration)
end

"""
    load_run(chip_file, floorplan_file, scenario_file; dt, duration, initial_temperature,
             F, V, discretization, coupling, library, workloads, settings...) -> ChipRun

Set up a [`ChipRun`](@ref) from its three files, as [`load_setup`](@ref) reads them, at the
settings the scenario's `run:` block gives, each replaced by a keyword of the same name
given here:

- **`dt`**, a *Step*'s length, in s, and **`initial_temperature`**, every *Tile*'s at the
  start, in K: required, from the file or here, as [`build_run`](@ref) takes them; here,
  `initial_temperature` may also be a vector over every *Tile*.
- **`duration`**, how long a call given no length runs, in s; left out, every call is given
  its length.
- **`F`** and **`V`**, the frequencies in Hz and the voltages in V by domain name, as
  `build_run` takes them; a domain neither names is at its nominal value.
- **`discretization`** and **`coupling`**: in the file, a word naming one, or a mapping
  whose `type:` names it beside its parameters (`{type: zero_order_hold, mask: true}`);
  here, the value itself (`ZeroOrderHold(; mask=true)`). Left out, `AutoDiscretization()`
  and `ExplicitCoupling()`.

| In the file | The value |
|---|---|
| `auto` | [`AutoDiscretization`](@ref)`(; dense_states, euler_share)` |
| `zero_order_hold` | [`ZeroOrderHold`](@ref)`(; mask, rtol, atol)` |
| `forward_euler`, `backward_euler`, `crank_nicolson` | [`ForwardEuler`](@ref)`()`, [`BackwardEuler`](@ref)`()`, [`CrankNicolson`](@ref)`()` |
| `explicit` | [`ExplicitCoupling`](@ref)`()` |
| `theta` | [`ThetaCoupling`](@ref)`(theta; passes, tol)`, `theta` required |

`library`, `workloads` and the other keywords are `load_setup`'s. A keyword given replaces
the file's setting whole: `F=(CLK_CORE=2e9,)` leaves every other clock domain at its
nominal value, not at the file's.

Each call loads the files again, so two runs it returns share nothing.

# Errors

- Throws `ArgumentError` where no `dt` or no `initial_temperature` is given, by the file or
  here; where the file's `discretization` or `coupling` names one the engine does not ship,
  gives it a parameter it does not take, or a parameter of another kind than it takes (a
  word where it takes a number); and what `load_setup` and `build_run` throw.
- Throws `TypeError` where `discretization` or `coupling` given here is not a value of its
  kind, such as a word.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation: ZeroOrderHold

julia> study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]);

julia> run = load_run(files...);   # the scenario's run: block

julia> run.duration, run.simulator.discrete.dt
(0.12, 0.0001)

julia> simulate!(run)   # the scenario's duration
SimulationRecord: 1200 Steps, 119 Events, dt = 0.0001 s

julia> run = load_run(files...; dt=1e-3, discretization=ZeroOrderHold());   # replaced

julia> run.simulator.discrete
DiscreteThermal: 5 states, dt = 0.001 s, ZeroOrderHold(mask=false, rtol=1.0e-7, atol=1.0e-9)
```
"""
function load_run(
    chip_file::AbstractString,
    floorplan_file::AbstractString,
    scenario_file::AbstractString;
    dt::Union{Nothing,Real}=nothing,
    duration::Union{Nothing,Real}=nothing,
    initial_temperature=nothing,
    F=nothing,
    V=nothing,
    discretization::Union{Nothing,AbstractDiscretization}=nothing,
    coupling::Union{Nothing,AbstractCoupling}=nothing,
    library::AbstractDict{Symbol,<:PowerModel}=Dict{Symbol,PowerModel}(),
    workloads::AbstractVector{<:Pair}=Pair[],
    settings...,
)
    setup = load_setup(
        chip_file, floorplan_file, scenario_file; library, workloads, settings...
    )
    file = something(setup.run_settings, (;))
    what = "the scenario `$(scenario_file)`"
    # A keyword given replaces the file's setting whole; one not given takes the file's.
    given(key, value) = isnothing(value) ? get(file, key, nothing) : value
    dt = given(:dt, dt)
    initial_temperature = given(:initial_temperature, initial_temperature)
    for (name, value) in (("dt", dt), ("initial_temperature", initial_temperature))
        isnothing(value) && throw(
            ArgumentError(
                "no `$(name)` for the run: give `$(name)=`, or write `$(name):` under " *
                "the " *
                "`run:` of $(what)",
            ),
        )
    end
    method = _named(
        _DISCRETIZATIONS, given(:discretization, discretization), "discretization", what
    )
    chosen = _named(_COUPLINGS, given(:coupling, coupling), "coupling", what)
    return build_run(
        setup,
        dt;
        initial_temperature,
        F=given(:F, F),
        V=given(:V, V),
        duration=given(:duration, duration),
        method=something(method, AutoDiscretization()),
        coupling=something(chosen, ExplicitCoupling()),
    )
end

"""
    _DISCRETIZATIONS

The *Discretizations* a scenario's `run:` block can name, by the word it writes.
"""
const _DISCRETIZATIONS = (
    auto=AutoDiscretization,
    zero_order_hold=ZeroOrderHold,
    forward_euler=ForwardEuler,
    backward_euler=BackwardEuler,
    crank_nicolson=CrankNicolson,
)

"""
    _COUPLINGS

The *Couplings* a scenario's `run:` block can name, by the word it writes.
"""
const _COUPLINGS = (explicit=ExplicitCoupling, theta=ThetaCoupling)

"""
    _named(table::NamedTuple, value, family::String, what::String)

Return `value` as a run takes it: `nothing` as it is; a value built in code as it is; the
plain form a scenario's reader gives, a type's word and its parameters, built from `table`.
Throws `ArgumentError`, naming `family` and the scenario `what`, for a word not in `table`
or a parameter the type does not take.
"""
_named(::NamedTuple, ::Nothing, family, what) = nothing
function _named(
    ::NamedTuple, value::Union{AbstractDiscretization,AbstractCoupling}, family, what
)
    return value
end
function _named(table::NamedTuple, value::NamedTuple, family, what)
    (; type, parameters) = value
    haskey(table, type) || throw(
        ArgumentError(
            "the `$(family):` of $(what) is `$(type)`, which the engine does not ship; " *
            "it ships " *
            join(("`$(k)`" for k in keys(table)), ", "),
        ),
    )
    T = table[type]
    taken = _parameter_names(T)
    unknown = [k for k in keys(parameters) if !(k in taken)]
    isempty(unknown) || throw(
        ArgumentError(
            "the `$(family):` of $(what) gives `$(type)` " *
            join(("`$(k)`" for k in unknown), ", ") *
            ", which it does not take; it takes " *
            (isempty(taken) ? "none" : join(("`$(k)`" for k in taken), ", ")),
        ),
    )
    # Each value is checked against the type its field declares, so that a value of the wrong
    # kind is refused here, where the file is known, before the constructor sees it.
    for (name, value) in pairs(parameters)
        kind = _field_type(T, name)
        _fits(value, kind) || throw(
            ArgumentError(
                "the `$(family):` of $(what) gives `$(type)` `$(name): $(value)`; " *
                "`$(name)` takes $(_kind_words(kind))",
            ),
        )
    end
    return _built(T, parameters, family, what)
end

"""
    _field_type(T::Type, name::Symbol) -> Type

Return the type of the field of `T` a scenario's parameter `name` fills: the field of that
name, but for `ThetaCoupling`'s `theta`, which fills `θ`.
"""
_field_type(T::Type, name::Symbol) = fieldtype(T, name)
function _field_type(::Type{ThetaCoupling}, name::Symbol)
    return fieldtype(ThetaCoupling, name === :theta ? :θ : name)
end

"""
    _fits(value, kind::Type) -> Bool

Return whether a value a scenario writes can fill a field of type `kind`: a boolean for a
`Bool`, a whole number for an `Int`, a number for a `Float64`, a boolean being none of the
numbers.
"""
_fits(value, ::Type{Bool}) = value isa Bool
_fits(value, ::Type{Int}) = value isa Integer && !(value isa Bool)
_fits(value, ::Type{Float64}) = value isa Real && !(value isa Bool)
_fits(value, kind::Type) = value isa kind

"""
    _kind_words(kind::Type) -> String

Return how a message says what a field of type `kind` takes.
"""
_kind_words(::Type{Bool}) = "true or false"
_kind_words(::Type{Int}) = "a whole number"
_kind_words(::Type{Float64}) = "a number"
_kind_words(kind::Type) = "a `$(nameof(kind))`"

"""
    _parameter_names(T::Type) -> Tuple

Return the parameters a scenario may give the *Discretization* or *Coupling* `T`: its
fields, which its keyword constructor takes, but for `ThetaCoupling`, whose `θ` a file
writes `theta`.
"""
_parameter_names(T::Type) = fieldnames(T)
_parameter_names(::Type{ThetaCoupling}) = (:theta, :passes, :tol)

"""
    _built(T::Type, parameters::NamedTuple, family::String, what::String)

Return `T` built from `parameters`, the names [`_parameter_names`](@ref) gives.
"""
_built(T::Type, parameters::NamedTuple, family, what) = T(; parameters...)
function _built(::Type{ThetaCoupling}, parameters::NamedTuple, family, what)
    haskey(parameters, :theta) || throw(
        ArgumentError(
            "the `$(family):` of $(what) is `theta` with no `theta:`, where in the Step " *
            "the static power is taken",
        ),
    )
    # The other parameters go on as keywords, only those the file gives, so that a default
    # stays `ThetaCoupling`'s own.
    others = Base.structdiff(parameters, NamedTuple{(:theta,)})
    return ThetaCoupling(parameters.theta; others...)
end

"""
    simulate!(run::ChipRun, duration::Real; F=nothing, V=nothing) -> SimulationRecord
    simulate!(run::ChipRun; steps=nothing, F=nothing, V=nothing) -> SimulationRecord

Run `run`'s next *Simulation*, for `duration` s, rounded up to whole *Steps* by
[`time_to_steps`](@ref), or for `steps` *Steps*, or, given neither, for the run's own
`duration`, and return its record, which `run` keeps.
`F` and `V` change the frequencies and voltages in force before the call, as
[`build_run`](@ref) takes them, and stay in force for the calls after; left out, they are
the last call's. A call ends early where the workload ends, as its `until` says.

# Errors

- `DomainError` where `steps` is below 0, and what [`time_to_steps`](@ref) throws for
  `duration`;
- `ArgumentError` where the call is given no length and the run has no `duration`;
- what [`build_run`](@ref) throws for `F` and `V`; the run is then left as it was.

# Examples

With the `sim` and `catalog` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> run = build_run(sim, catalog; initial_temperature=318.15, V=0.8);

julia> simulate!(run, 0.0012; F=(CLK=1e9,))   # 2.4 Steps of 0.5 ms: 3
SimulationRecord: 3 Steps, 1 Event, dt = 0.0005 s

julia> simulate!(run; steps=10)   # the trace ends 4 Steps on
SimulationRecord: 4 Steps, 2 Events, dt = 0.0005 s

julia> run.F   # still in force
1-element Vector{Float64}:
 1.0e9
```
"""
function simulate!(run::ChipRun, duration::Real; F=nothing, V=nothing)
    return simulate!(run; steps=time_to_steps(duration, run.simulator.discrete.dt), F, V)
end

function simulate!(
    run::ChipRun; steps::Union{Nothing,Integer}=nothing, F=nothing, V=nothing
)
    if isnothing(steps)
        isnothing(run.duration) && throw(
            ArgumentError(
                "the call is given no length and the run has no `duration`: give a " *
                "duration, `steps=`, or a `duration:` under the scenario's `run:`",
            ),
        )
        steps = time_to_steps(run.duration, run.simulator.discrete.dt)
    end
    steps >= 0 || throw(DomainError(steps, "`steps` must not be negative"))
    # Both are checked before either is changed, so that a refused call changes nothing.
    F_new = _domain_values(run.F, run.catalog, ClockDomain, F, "F")
    V_new = _domain_values(run.V, run.catalog, VoltageDomain, V, "V")
    copyto!(run.F, F_new)
    copyto!(run.V, V_new)
    record = simulate!(run.T, run.simulator, run.F, run.V, steps)
    push!(run.records, record)
    return record
end

"""
    reset!(run::ChipRun; initial_temperature=nothing, F=nothing, V=nothing) -> run

Put `run` back at its start: the temperatures at their starting values, the workload
[`reset!`](@ref CalvanaEngine.Workload.reset!) to its beginning, `F` and `V` at their values
at the start, no record. Each keyword given replaces that part of the start first, as
[`build_run`](@ref) takes it, `F` and `V` by name over the start's values, and stays for
later resets.

The records `run` kept are dropped, not emptied: a vector [`records`](@ref) returned before
still holds them.

# Errors

What [`build_run`](@ref) throws for these keywords; the run is then left as it was.

# Examples

With the `sim` and `catalog` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine: records

julia> using CalvanaEngine.Workload: reset!

julia> run = build_run(sim, catalog; initial_temperature=318.15, V=0.8);

julia> simulate!(run, 1)   # the trace ends after 7 Steps
SimulationRecord: 7 Steps, 2 Events, dt = 0.0005 s

julia> kept = records(run);

julia> reset!(run; initial_temperature=330.0)
ChipRun: 0 Simulations, 0 Steps, dt = 0.0005 s

julia> length(kept), run.T[1]   # the records kept; the start replaced
(1, 330.0)

julia> simulate!(run, 1)   # the trace again from its start
SimulationRecord: 7 Steps, 2 Events, dt = 0.0005 s
```
"""
function reset!(run::ChipRun; initial_temperature=nothing, F=nothing, V=nothing)
    chip = run.simulator.discrete.chip
    T0 = if isnothing(initial_temperature)
        run.initial_temperature
    else
        _initial_temperature(initial_temperature, ntiles(chip))
    end
    F0 = _domain_values(run.initial_F, run.catalog, ClockDomain, F, "F")
    V0 = _domain_values(run.initial_V, run.catalog, VoltageDomain, V, "V")
    copyto!(run.initial_temperature, T0)
    copyto!(run.initial_F, F0)
    copyto!(run.initial_V, V0)
    copyto!(run.T, run.initial_temperature)
    copyto!(run.F, run.initial_F)
    copyto!(run.V, run.initial_V)
    reset!(run.simulator.workload)
    run.records = similar(run.records, 0)
    return run
end

"""
    records(run::ChipRun) -> Vector{<:SimulationRecord}

Return the record of each of `run`'s calls since its start, in order.

!!! note "The run's own vector, not a copy"
    Each later call of `run` adds its record to the vector returned. [`reset!`](@ref) gives
    the run a new vector and leaves the one returned holding the records it had: keep it to
    keep a run's records past a reset. Changing the vector, with `push!` or `empty!`, changes
    the run's records.

# Examples

With the `sim` and `catalog` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine: records

julia> using CalvanaEngine.Workload: reset!

julia> run = build_run(sim, catalog; initial_temperature=318.15, V=0.8);

julia> simulate!(run, 0.001); simulate!(run, 0.0015);

julia> kept = records(run);

julia> [record.steps for record in kept]
2-element Vector{Int64}:
 2
 3

julia> simulate!(run, 0.0005);   # the call adds its record to the same vector

julia> length(kept)
3

julia> reset!(run);   # the run starts a new vector; `kept` keeps the records it had

julia> length(kept), length(records(run))
(3, 0)
```
"""
records(run::ChipRun) = run.records

"""
    _initial_temperature(t, n::Int) -> Vector{Float64}

Return the temperatures `t` gives `n` *Tiles*, a number for all or a vector of `n`, checked.
"""
function _initial_temperature(t::Real, n::Int)
    _check_temperature(t)
    return fill(Float64(t), n)
end
function _initial_temperature(t::AbstractVector{<:Real}, n::Int)
    length(t) == n || throw(
        DimensionMismatch(
            "`initial_temperature` holds $(length(t)) temperatures; the chip has " *
            "$(n) Tiles",
        ),
    )
    foreach(_check_temperature, t)
    return Vector{Float64}(t)
end

"""
    _check_temperature(t::Real) -> Nothing

Throw `DomainError` where `t` is not a finite temperature above 0 K.
"""
function _check_temperature(t::Real)
    isfinite(t) && t > 0 ||
        throw(DomainError(t, "a temperature must be finite and above 0, in K"))
    return nothing
end

"""
    _domain_values(current, catalog::CompiledCatalog, T, given, argument::String) -> AbstractVector{Float64}

Return the values of the domains of kind `T` once `given` is applied over `current`, by
code: one number for every domain; the domains a `NamedTuple` or a `Dict` names, by name,
the rest as in `current`, which `nothing` leaves as they are; or every domain's, as `align`
returned them for the chip and the kind. Checks every name and
value given, and that each domain some *Tile* has holds a value, `argument` naming them in a
message; changes nothing.
"""
function _domain_values(
    current, catalog::CompiledCatalog, ::Type{T}, ::Nothing, argument
) where {T}
    return _domain_values(current, catalog, T, (;), argument)
end
function _domain_values(
    current, catalog::CompiledCatalog, ::Type{T}, given::Aligned{T}, argument
) where {T}
    given.chip === catalog.chip || throw(
        ArgumentError(
            "`$(argument)` was aligned for another chip; align it with this run's catalog",
        ),
    )
    names = declared_symbols(catalog, T)
    for (code, value) in enumerate(given)
        isnothing(value) || _check_domain_value(value, argument, names[code])
    end
    return Float64[something(value, NaN) for value in given]
end
function _domain_values(
    current, catalog::CompiledCatalog, ::Type{T}, given::Aligned{S}, argument
) where {T,S}
    return throw(
        ArgumentError(
            "`$(argument)` was aligned for the $(nameof(S)) names; it takes the " *
            "$(_kind_name(T))s, `align(catalog, $(nameof(T)), values)`",
        ),
    )
end
function _domain_values(
    current, catalog::CompiledCatalog, ::Type, given::AbstractVector, argument
)
    # A vector by code passes silently in the wrong order where the caller wrote the
    # domains as the chip declares them, not sorted, as codes number them.
    return throw(
        ArgumentError(
            "`$(argument)` takes one number, values by name in a `NamedTuple` or a " *
            "`Dict`, or a vector `align` returned; a plain vector by code is the base " *
            "`simulate!`'s form",
        ),
    )
end
function _domain_values(
    current, catalog::CompiledCatalog, ::Type{T}, given::Real, argument
) where {T}
    _check_domain_value(given, argument, nothing)
    return fill(Float64(given), length(current))
end
function _domain_values(
    current,
    catalog::CompiledCatalog,
    ::Type{T},
    given::Union{NamedTuple,AbstractDict{Symbol}},
    argument,
) where {T}
    names = declared_symbols(catalog, T)
    for (name, value) in pairs(given)
        name in names || throw(
            ArgumentError(
                "`$(argument)` names `:$(name)`, which is not a $(_kind_name(T)) of this " *
                "chip; its $(_kind_name(T))s are " *
                join(("`:$(n)`" for n in names), ", "),
            ),
        )
        _check_domain_value(value, argument, name)
    end
    values = Dict{Symbol,Float64}(
        names[k] => current[k] for k in eachindex(names) if !isnan(current[k])
    )
    for (name, value) in pairs(given)
        values[name] = value
    end
    _check_used(values, catalog, T, argument)
    aligned = align(catalog, T, values)
    return Float64[something(value, NaN) for value in aligned]
end

"""
    _check_used(values::AbstractDict, catalog, T, argument) -> Nothing

Throw `ArgumentError` where a domain of kind `T` some *Tile* has holds no value in `values`.
"""
function _check_used(
    values::AbstractDict, catalog::CompiledCatalog, ::Type{T}, argument
) where {T}
    names = declared_symbols(catalog, T)
    absent = [
        names[code] for code in used_codes(catalog.chip, T) if !haskey(values, names[code])
    ]
    isempty(absent) || throw(
        ArgumentError(
            "no `$(argument)` for the $(_kind_name(T))$(length(absent) == 1 ? "" : "s") " *
            join(("`:$(name)`" for name in absent), ", ") *
            ", which Tiles of this chip have and the chip document gives no nominal " *
            "value; give it to `build_run`",
        ),
    )
    return nothing
end

"""
    _check_domain_value(value, argument::String, name) -> Nothing

Throw `DomainError` where `value`, given in `argument` for the domain `name` (`nothing` for
every domain), is not a finite number at or above 0.
"""
function _check_domain_value(value, argument, name)
    which = isnothing(name) ? "" : " for `:$(name)`"
    value isa Real && isfinite(value) && value >= 0 ||
        throw(DomainError(value, "`$(argument)`$(which) must be finite and not negative"))
    return nothing
end

"""
    _kind_name(T) -> String

Return how a message names a domain of kind `T`.
"""
_kind_name(::Type{ClockDomain}) = "clock domain"
_kind_name(::Type{VoltageDomain}) = "voltage domain"

# --- the readers, across a run ------------------------------------------------------------

"""
    _Joined{M} <: AbstractMatrix{Float64}

The columns of `parts`, one matrix a call, side by side: column `j` is the column of the
part whose columns `offsets` place it among, read in place.
"""
struct _Joined{M<:AbstractMatrix{Float64}} <: AbstractMatrix{Float64}
    "The rows every part has, given apart so that a run with no call has its height."
    height::Int
    "One matrix a call."
    parts::Vector{M}
    "The columns before each part, and after the last: `0` first, the total last."
    offsets::Vector{Int}
end

function _Joined(height::Int, parts::Vector{M}) where {M<:AbstractMatrix{Float64}}
    return _Joined(height, parts, cumsum([0; [size(p, 2) for p in parts]]))
end

Base.size(m::_Joined) = (m.height, last(m.offsets))
Base.@propagate_inbounds function Base.getindex(m::_Joined, i::Int, j::Int)
    @boundscheck checkbounds(m, i, j)
    # A part of no column repeats its offset; the last of equal offsets is the part that
    # holds column `j`.
    p = searchsortedlast(m.offsets, j - 1)
    return @inbounds m.parts[p][i, j - m.offsets[p]]
end

"""
    _joined(reader, run::ChipRun, height::Int) -> _Joined

Return `reader` of every record of `run`, joined: a matrix of `height` rows.
"""
_joined(reader, run::ChipRun, height::Int) = _Joined(height, map(reader, run.records))

temperatures(run::ChipRun) = _joined(temperatures, run, length(run.simulator.u))
function static_power_per_step(run::ChipRun)
    return _joined(
        static_power_per_step, run, size(static_map(run.simulator.chip_power), 2)
    )
end
function dynamic_power_per_event(run::ChipRun)
    return _joined(
        dynamic_power_per_event, run, size(dynamic_map(run.simulator.chip_power), 2)
    )
end
tile_temperatures(run::ChipRun) = _joined(tile_temperatures, run, length(run.T))
function dynamic_power_per_step(run::ChipRun)
    return _joined(
        dynamic_power_per_step, run, size(dynamic_map(run.simulator.chip_power), 2)
    )
end

function steps_per_event(run::ChipRun)
    return reduce(vcat, map(steps_per_event, run.records); init=Int[])
end
function event_per_step(run::ChipRun)
    events = Int[]
    before = 0
    for record in run.records
        append!(events, before .+ event_per_step(record))
        before += record.events
    end
    return events
end

function times(run::ChipRun)
    steps = sum(r -> r.steps, run.records; init=0)
    return (1:steps) .* run.simulator.discrete.dt
end
event_numbers(run::ChipRun) = 1:sum(r -> r.events, run.records; init=0)

temperature_rows(run::ChipRun) = _RunRows(map(temperature_rows, run.records))
static_power_rows(run::ChipRun) = _RunRows(map(static_power_rows, run.records))
dynamic_power_rows(run::ChipRun) = _RunRows(map(dynamic_power_rows, run.records))

"""
    _RunRows{P}

The rows of every call of a run, one record's after another's: iterated, and a table where
Tables.jl is loaded.
"""
struct _RunRows{P}
    "Each call's rows."
    parts::Vector{P}
end

Base.length(rows::_RunRows) = sum(length, rows.parts; init=0)
Base.eltype(::Type{_RunRows{P}}) where {P} = eltype(P)
Base.iterate(rows::_RunRows, state...) = iterate(Iterators.flatten(rows.parts), state...)

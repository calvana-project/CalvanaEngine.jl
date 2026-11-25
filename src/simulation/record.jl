# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractSimulationRecord

The family of the records a *Simulation* fills: [`SimulationRecord`](@ref), which keeps
every *Step* in memory, is the one the engine ships.
"""
abstract type AbstractSimulationRecord end

"""
    SimulationRecord

What one [`simulate!`](@ref) computed, as raw data: the temperatures every *Step*, the
static power every *Step*, the dynamic power every *Event*, and the call's inputs. Read it
with [`temperatures`](@ref), [`static_power_per_step`](@ref),
[`dynamic_power_per_event`](@ref), [`steps_per_event`](@ref), [`times`](@ref) and the
readers they name, which give the part the call filled; and its fields:

- `start`, every *Tile*'s temperature before the first *Step*, in K, the *Boundary Tiles*'
  held through the call;
- `steps`, the *Steps* run, fewer than the call asked where the workload's run ended first;
  `events`, the *Events*;
- `F` and `V`, by code, as the call was given them, and `dt`, in s;
- `first_step` and `first_event`, the workload's *Steps* and *Events* before the call, so
  that *Step* `j` of the record is the workload's `first_step + j` and *Event* `i` its
  `first_event + i`, as its history numbers them;
- `method`, `coupling` and `fingerprint`, the simulator's *Discretization*, *Coupling* and
  the fingerprint of what was discretized.

[`SimulationRecord`](@ref)`(sim, capacity)` builds one with room for a call of `capacity`
*Steps*, which the second form of [`simulate!`](@ref) fills, again at every call.
"""
mutable struct SimulationRecord{D<:AbstractDiscretization,C<:AbstractCoupling} <:
               AbstractSimulationRecord
    "Every *Tile*'s temperature before the first *Step*, in K."
    const start::Vector{Float64}
    "The states' temperatures, in K: column `j` at the end of *Step* `j`."
    const temperatures::Matrix{Float64}
    "The static *Channels*' power, in W: column `j` during *Step* `j`."
    const static_power::Matrix{Float64}
    "The dynamic *Channels*' power, in W: column `i` during *Event* `i`."
    const dynamic_power::Matrix{Float64}
    "The *Steps* each *Event* held."
    const event_steps::Vector{Int}
    "Each clock domain's frequency, in Hz, by code."
    const F::Vector{Float64}
    "Each voltage domain's voltage, in V, by code."
    const V::Vector{Float64}
    "The *Steps* run."
    steps::Int
    "The *Events*."
    events::Int
    "The workload's *Steps* before the call."
    first_step::Int
    "The workload's *Events* before the call."
    first_event::Int
    "The length of a *Step*, in s."
    dt::Float64
    "The *Discretization* the simulator steps by."
    method::D
    "The *Coupling* the simulator steps with."
    coupling::C
    "The fingerprint of what the simulator's model discretized."
    fingerprint::String
end

"""
    SimulationRecord(sim::ChipSimulator, capacity::Integer) -> SimulationRecord

Return an empty record with room for a call of `sim` of `capacity` *Steps*: as many columns
of temperatures and of each power, the dynamic one allocated for an *Event* every *Step*.

# Errors

Throws `DomainError` where `capacity` is negative.

# Examples

The examples of the record's readers read the `record` this one fills.

```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: TraceData

julia> using CalvanaEngine.Compile: ntiles

julia> using CalvanaEngine.Simulation:
           SimulationRecord, build_simulator, discretize, simulate!

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: default, activity: COMPUTE}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> models = align_power_models(catalog, power_model_library());

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> trace = TraceData([[0.002 => busy, 0.0015 => quiet]]; idle=quiet);

julia> streams = resolve_workload_streams(catalog, [trace => [:COMPUTE]]);

julia> chip_power = build_power(chip, models);

julia> discrete = discretize(build_thermal(chip), chip_power, 5e-4);

julia> sim = build_simulator(discrete, chip_power, build_workload(chip, models, streams));

julia> T = fill(318.15, ntiles(chip));

julia> record = SimulationRecord(sim, 10)
SimulationRecord: 0 Steps, 0 Events, dt = 0.0005 s

julia> simulate!(record, T, sim, [2e9], [0.8], 10)   # the trace lasts 3.5 ms: 7 Steps
SimulationRecord: 7 Steps, 2 Events, dt = 0.0005 s
```
"""
function SimulationRecord(sim::ChipSimulator, capacity::Integer)
    capacity >= 0 || throw(DomainError(capacity, "`capacity` must not be negative"))
    (; discrete, chip_power) = sim
    n, N = length(sim.u), size(dynamic_map(chip_power), 1)
    S, D = size(static_map(chip_power), 2), size(dynamic_map(chip_power), 2)
    return SimulationRecord(
        Vector{Float64}(undef, N),
        Matrix{Float64}(undef, n, capacity),
        Matrix{Float64}(undef, S, capacity),
        Matrix{Float64}(undef, D, capacity),
        Vector{Int}(undef, capacity),
        Float64[],
        Float64[],
        0,
        0,
        0,
        0,
        discrete.dt,
        discrete.method,
        sim.coupling,
        discrete.fingerprint,
    )
end

function Base.show(io::IO, record::SimulationRecord)
    print(
        io, "SimulationRecord: ", record.steps, " Step", record.steps == 1 ? "" : "s", ", "
    )
    print(
        io,
        record.events,
        " Event",
        record.events == 1 ? "" : "s",
        ", dt = ",
        record.dt,
        " s",
    )
    return nothing
end

# --- the seam the loop calls --------------------------------------------------------------
#
# The loop never writes a record itself: it calls these five, which a record type
# implements, so that a record of another kind (every tenth Step, Float32, on disk) needs
# only its own methods.

"""
    _begin_record!(record::AbstractSimulationRecord, T, sim::ChipSimulator, F, V, steps)
        -> Nothing

Start `record` for a call of `sim` from the temperatures `T`, at `F` and `V`, of `steps`
*Steps*.
"""
function _begin_record!(record::SimulationRecord, T, sim::ChipSimulator, F, V, steps)
    copyto!(record.start, T)
    copyto!(resize!(record.F, length(F)), F)
    copyto!(resize!(record.V, length(V)), V)
    record.steps, record.events = 0, 0
    record.first_step, record.first_event = sim.workload.now, sim.workload.events
    record.dt, record.method = sim.discrete.dt, sim.discrete.method
    record.coupling, record.fingerprint = sim.coupling, sim.discrete.fingerprint
    return nothing
end

"""
    _record_event!(record::AbstractSimulationRecord, k, m, p) -> Nothing

Record an *Event* that starts after *Step* `k` and holds `m` *Steps*, its dynamic
*Channels*' power `p`.
"""
function _record_event!(record::SimulationRecord, k, m, p)
    i = record.events += 1
    copyto!(view(record.dynamic_power, :, i), p)
    record.event_steps[i] = m
    return nothing
end

"""
    _step_slot(record::AbstractSimulationRecord, k) -> AbstractVector{Float64}

Return where the states at the end of *Step* `k` are written: a vector of the states'
length, which the call then copies into its temperatures.
"""
_step_slot(record::SimulationRecord, k) = view(record.temperatures, :, k)

"""
    _record_step!(record::AbstractSimulationRecord, k, s) -> Nothing

Record *Step* `k`, its states already in its slot (see [`_step_slot`](@ref)), and the static
*Channels*' power `s` it was taken at.
"""
function _record_step!(record::SimulationRecord, k, s)
    copyto!(view(record.static_power, :, k), s)
    return nothing
end

"""
    _end_record!(record::AbstractSimulationRecord, k) -> Nothing

End `record` after `k` *Steps*.
"""
function _end_record!(record::SimulationRecord, k)
    record.steps = k
    return nothing
end

# --- the readers --------------------------------------------------------------------------

"""
    temperatures(record::SimulationRecord) -> AbstractMatrix{Float64}
    temperatures(run::ChipRun) -> AbstractMatrix{Float64}

Return the states' temperatures, in K, states × *Steps* run: column `j` at the end of *Step*
`j`. A view of `record`; [`tile_temperatures`](@ref) adds the *Boundary Tiles*.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: temperatures

julia> size(temperatures(record))   # 4 states, not the air; 7 Steps
(4, 7)

julia> temperatures(record)[:, end] == T[1:4]   # the last column: where the call left `T`
true
```
"""
temperatures(record::SimulationRecord) = view(record.temperatures, :, 1:(record.steps))

"""
    static_power_per_step(record::SimulationRecord) -> AbstractMatrix{Float64}
    static_power_per_step(run::ChipRun) -> AbstractMatrix{Float64}

Return the static *Channels*' power, in W, *Channels* × *Steps* run: column `j` the power
*Step* `j` was taken at. A view of `record`.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: static_power_per_step

julia> round.(static_power_per_step(record)[:, [1, 7]]; digits=4)   # rising with the heat
4×2 Matrix{Float64}:
 0.8033  0.8041
 0.8033  0.8041
 0.8033  0.8041
 0.8033  0.8041
```
"""
function static_power_per_step(record::SimulationRecord)
    return view(record.static_power, :, 1:(record.steps))
end

"""
    dynamic_power_per_event(record::SimulationRecord) -> AbstractMatrix{Float64}
    dynamic_power_per_event(run::ChipRun) -> AbstractMatrix{Float64}

Return the dynamic *Channels*' power, in W, *Channels* × *Events*: column `i` held through
*Event* `i`, for the *Steps* [`steps_per_event`](@ref) gives. A view of `record`;
[`dynamic_power_per_step`](@ref) gives it per *Step*.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: dynamic_power_per_event, steps_per_event

julia> dynamic_power_per_event(record)   # one column an Event, not a Step
1×2 view(::Matrix{Float64}, :, 1:2) with eltype Float64:
 1.28  0.228

julia> collect(steps_per_event(record))
2-element Vector{Int64}:
 4
 3
```
"""
function dynamic_power_per_event(record::SimulationRecord)
    return view(record.dynamic_power, :, 1:(record.events))
end

"""
    steps_per_event(record::SimulationRecord) -> AbstractVector{Int}
    steps_per_event(run::ChipRun) -> AbstractVector{Int}

Return the *Steps* each *Event* held, in order; they add up to the *Steps* run. A view of
`record`.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: steps_per_event

julia> steps_per_event(record)   # the busy 2 ms, then the quiet 1.5 ms
2-element view(::Vector{Int64}, 1:2) with eltype Int64:
 4
 3

julia> sum(steps_per_event(record)) == record.steps
true
```
"""
steps_per_event(record::SimulationRecord) = view(record.event_steps, 1:(record.events))

"""
    times(record::SimulationRecord) -> AbstractRange{Float64}
    times(run::ChipRun) -> AbstractRange{Float64}

Return the instant, in s, each *Step* run ends at, counted from the workload's start: *Step*
`j` ends at `(first_step + j) · dt`. The records of successive calls on one simulator follow
on, since its `dt` never changes; the count starts again where the workload is reset.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: times

julia> times(record)   # Step 1 ends at dt, not at 0
0.0005:0.0005:0.0035
```
"""
times(record::SimulationRecord) = (record.first_step .+ (1:(record.steps))) .* record.dt

"""
    event_numbers(record::SimulationRecord) -> AbstractRange{Int}
    event_numbers(run::ChipRun) -> AbstractRange{Int}

Return each *Event*'s number in the workload's history, whose `event` column numbers the
rows.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: event_numbers

julia> using CalvanaEngine.Workload: history

julia> event_numbers(record)
1:2

julia> only(history(sim.workload)).event   # the one workload's rows, one an Entry an Event
2-element Vector{Int64}:
 1
 2
```
"""
event_numbers(record::SimulationRecord) = record.first_event .+ (1:(record.events))

"""
    event_per_step(record::SimulationRecord) -> Vector{Int}
    event_per_step(run::ChipRun) -> Vector{Int}

Return the *Event* of each *Step* run: the column of [`dynamic_power_per_event`](@ref) it
was taken at. Allocates one `Int` a *Step*.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: event_per_step

julia> event_per_step(record)'
1×7 adjoint(::Vector{Int64}) with eltype Int64:
 1  1  1  1  2  2  2
```
"""
event_per_step(record::SimulationRecord) = _event_per_step(steps_per_event(record))

"""
    _event_per_step(steps_per_event::AbstractVector{Int}) -> Vector{Int}

Return the *Event* of each *Step*, the *Events* holding the *Steps* `steps_per_event` gives
in turn.
"""
function _event_per_step(steps_per_event::AbstractVector{Int})
    events = Vector{Int}(undef, sum(steps_per_event; init=0))
    j = 0
    for (i, m) in enumerate(steps_per_event)
        events[(j + 1):(j + m)] .= i
        j += m
    end
    return events
end

"""
    dynamic_power_per_step(record::SimulationRecord) -> AbstractMatrix{Float64}
    dynamic_power_per_step(run::ChipRun) -> AbstractMatrix{Float64}

Return the dynamic *Channels*' power, in W, *Channels* × *Steps* run, as
[`static_power_per_step`](@ref) gives the static: column `j` the power *Step* `j` was taken
at. Read through [`event_per_step`](@ref), each *Event*'s column repeated over its *Steps*,
not copied: `collect` gives the matrix.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: dynamic_power_per_step

julia> collect(dynamic_power_per_step(record))   # each Event's column over its Steps
1×7 Matrix{Float64}:
 1.28  1.28  1.28  1.28  0.228  0.228  0.228
```
"""
function dynamic_power_per_step(record::SimulationRecord)
    return _PerStep(dynamic_power_per_event(record), event_per_step(record))
end

"""
    tile_temperatures(record::SimulationRecord) -> AbstractMatrix{Float64}
    tile_temperatures(run::ChipRun) -> AbstractMatrix{Float64}

Return every *Tile*'s temperature, in K, *Tiles* × *Steps* run, by number: the states' from
[`temperatures`](@ref), the *Boundary Tiles*' from `record.start`, held through the call.
Read through both, not copied: `view(tile_temperatures(record), :, j)` is every *Tile* at
the end of *Step* `j`.

# Examples

With the `record` of [`SimulationRecord`](@ref)'s example:

```jldoctest
julia> using CalvanaEngine.Simulation: tile_temperatures

julia> size(tile_temperatures(record))   # the air too
(5, 7)

julia> round.(view(tile_temperatures(record), :, 7); digits=3)   # the air held
5-element Vector{Float64}:
 318.185
 318.185
 318.185
 318.185
 318.15
```
"""
function tile_temperatures(record::SimulationRecord)
    return _AllTiles(temperatures(record), record.start)
end

"""
    _PerStep{M} <: AbstractMatrix{Float64}

The columns of `per_event`, each repeated over the *Steps* its *Event* holds: column `j` is
`per_event[:, event[j]]`.
"""
struct _PerStep{M<:AbstractMatrix{Float64}} <: AbstractMatrix{Float64}
    "One column an *Event*."
    per_event::M
    "The *Event* of each *Step*."
    event::Vector{Int}
end

Base.size(m::_PerStep) = (size(m.per_event, 1), length(m.event))
Base.@propagate_inbounds Base.getindex(m::_PerStep, i::Int, j::Int) =
    m.per_event[i, m.event[j]]

"""
    _AllTiles{M} <: AbstractMatrix{Float64}

Every *Tile* × *Steps*: rows `1:n` from `states`, the rows after from `start`, the same at
every *Step*.
"""
struct _AllTiles{M<:AbstractMatrix{Float64}} <: AbstractMatrix{Float64}
    "The states × *Steps*."
    states::M
    "Every *Tile*, of which the rows past the states are read."
    start::Vector{Float64}
end

Base.size(m::_AllTiles) = (length(m.start), size(m.states, 2))
Base.@propagate_inbounds function Base.getindex(m::_AllTiles, i::Int, j::Int)
    # A Boundary Tile's row reads `start` alone, which would answer for any `j`.
    @boundscheck checkbounds(m, i, j)
    return i <= size(m.states, 1) ? m.states[i, j] : m.start[i]
end

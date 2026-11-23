# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A trace is written as the plain form of a workload file, which `Format` writes, and which a
# scenario reads back.

"""
    save_trace(path::AbstractString, trace::TraceData) -> String

Write `trace` as a *Workload file* at `path`, `type: trace`, and each of its *Sequences* as a
CSV data file in a folder beside it, named as the file without its extension:
`recorded.yaml` names `recorded/s1.csv`, `recorded/s2.csv`, …, in order. Return `path`.

- **A trace of one *Sequence*** has `data:` as that one file, so an *Activity* of the
  replaying *Scenario* names no `sequence:`.
- **A trace of several** has `data:` as their files by name, `s1`, `s2`, …, and each *Activity*
  of the replaying *Scenario* names the `sequence:` it reads.

- **Each row is one *Quantum*,** what it asks for and then its value's fields: a
  [`Seconds`](@ref) in the column `seconds`, [`Cycles`](@ref) in `cycles`, and a
  [`Roofline`](@ref) in both, its cycles at the clock, `ops / per_cycle`, and its seconds at
  the ceiling, `ops / ceiling`; a column only where some row needs it.
- **Values, never *Labels*:** a trace of *Labels* is written with their values, so that the
  file needs no value table.
- **The trace's idle value is not written:** a *Stream*'s idle value is its setting in the
  *Scenario* that reads the file.
- **Existing files are overwritten**; a file of the folder this trace does not write, such
  as the `s3.csv` of an earlier, longer trace, is left as it is, and named by nothing.

A run turned into a trace, by [`frozen_trace`](@ref) or [`as_trace`](@ref), is saved so, and
replayed from the files with no code.

!!! note "A roofline reads back equal to rounding"
    A `Roofline` is read back from its cycles and seconds, `Roofline(cycles, 1, cycles /
    seconds)`, which lasts as long at every frequency, and gives a
    [`RooflineActivity`](@ref CalvanaEngine.Power.RooflineActivity) the same knee, to the
    last bit of a `Float64`: a division that the original did not do may round otherwise.
    One whose ceiling is `Inf` reads back as its `Cycles`, and one of `0` operations as a
    phase of no time.

# Errors

Throws `ArgumentError`:

- for a `path` with no extension, which would leave the data files no folder of their own;
- for a *Quantum* that waits for others, whose barrier no file can hold, or one asking for a
  kind of requirement other than the three above, naming the *Sequence* and the *Quantum*;
- for a value's field that is not a number.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: Cycles, TraceData, save_trace

julia> busy = CMOSActivity(1e-9, 0.0, 0.1);

julia> folder = mktempdir();

julia> trace = TraceData([Any[0.002 => busy, busy => Cycles(4e6)]]);

julia> path = save_trace(joinpath(folder, "recorded.yaml"), trace);

julia> print(read(path, String))
type: trace
data: recorded/s1.csv

julia> print(read(joinpath(folder, "recorded", "s1.csv"), String))
seconds,cycles,ceq,coff,pact
0.002,,1.0e-9,0.0,0.1
,4.0e6,1.0e-9,0.0,0.1
```
"""
function save_trace(path::AbstractString, trace::TraceData{S}) where {S}
    base, extension = splitext(path)
    (isempty(extension) || isempty(basename(base))) && throw(
        ArgumentError(
            "the path `$(path)` has no extension, such as `.yaml`; a trace's data files go " *
            "in a folder named as the file without it",
        ),
    )
    folder = basename(base)
    # A lone Sequence is written as the one file, which names no Sequence to read.
    lone = length(trace.keys) == 1
    data = map(eachindex(trace.keys)) do k
        name = "s$(k)"
        return (
            sequence=lone ? nothing : Symbol(name),
            file="$(folder)/$(name).csv",
            content=_trace_content(trace, k, name, S),
        )
    end
    return save_workload_document(path, (type=:trace, parameters=(;), data=data))
end

"""
    _trace_content(trace::TraceData, k::Int, name::String, S::Type) -> NamedTuple

Return `trace`'s *Sequence* `k` as a data file's header and rows, `name` naming it in an
error: the amount columns its rows need, then the fields of its values, of the type `S`.
"""
function _trace_content(trace::TraceData, k::Int, name::String, ::Type{S}) where {S}
    fields = fieldnames(S)
    for f in fields
        fieldtype(S, f) <: Real || throw(
            ArgumentError(
                "a $(nameof(S))'s field `$(f)` is a $(fieldtype(S, f)), and a trace's file " *
                "holds numbers",
            ),
        )
    end
    read = map(eachindex(trace.keys[k])) do p
        # TODO: rework once the files can hold a barrier; a Quantum that waits is refused
        # until then, rather than written as one that does not.
        isempty(trace.afters[k][p]) || throw(
            ArgumentError(
                "Quantum $(p) of the sequence `$(name)` waits for others, and a trace's file " *
                "has no form for a barrier",
            ),
        )
        value = _value(trace.mapping, trace.keys[k][p])
        amounts = _amounts(trace.requirements[k][p], p, name)
        return (amounts..., (getfield(value, f) for f in fields)...)
    end
    words = Grammar.DATA_COLUMN
    seconds = any(r -> r[1] !== nothing, read)
    cycles = any(r -> r[2] !== nothing, read)
    keep = (seconds || !cycles, cycles)    # an empty sequence keeps one amount column
    header = Symbol[
        (a for (a, kept) in zip((words.seconds, words.cycles), keep) if kept)..., fields...
    ]
    rows = [Any[(r[i] for i in 1:2 if keep[i])..., r[3:end]...] for r in read]
    return (header=header, rows=rows)
end

"""
    _amounts(requirement, p::Int, name::String) -> Tuple

Return what `requirement` asks for as a row's seconds and cycles, `nothing` where it asks for
none of one: a [`Roofline`](@ref) its cycles, `ops / per_cycle`, and its seconds at its
ceiling, `ops / ceiling`, none where the ceiling is `Inf`. Throws `ArgumentError` naming
*Quantum* `p` of the *Sequence* `name` for another kind.
"""
_amounts(r::Seconds, p, name) = (r.t, nothing)
_amounts(r::Cycles, p, name) = (nothing, r.n)
function _amounts(r::Roofline, p, name)
    seconds = isinf(r.ceiling) ? nothing : r.ops / r.ceiling
    return (seconds, r.ops / r.per_cycle)
end
function _amounts(r, p, name)
    return throw(
        ArgumentError(
            "Quantum $(p) of the sequence `$(name)` asks for a $(nameof(typeof(r))), which a " *
            "trace's file cannot hold; its rows ask for seconds, cycles or both",
        ),
    )
end

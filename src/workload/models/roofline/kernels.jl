# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The model writes its kernels into a trace once, when it is built, and is replayed by
# `TraceReplay`: its sequence is given in advance, so it needs no model of its own at run time,
# and the manager serves it as any other trace.

"""
    RooflineKernels(kernels; per_cycle, bandwidth, form=:unit, idle=nothing)
    RooflineKernels(kernels, table; <keyword arguments>)

A roofline workload of one *Stream* of kernels, for one kind of chip: each kernel a piece of
work of so many operations over so many bytes, bound by the clock or by memory, whichever is
slower. It is not itself a workload model: [`instantiate`](@ref CalvanaEngine.Power.instantiate)
builds a [`TraceReplay`](@ref) from it for one chip's *Entries*, which [`build_workload`](@ref) does
for each one it is given. `TraceData(w)` gives the trace it replays.

- **`per_cycle`** is the operations the chip does a cycle at its peak, and **`bandwidth`** its
  memory's, in bytes a second.
- **`form = :unit`**: the hardware as one piece, one *Stream*. Each kernel is `(ops = n, bytes =
  b, value = a)`, and its *Quantum* `a => Roofline(n, per_cycle, bandwidth · n / b)`, of
  [`Roofline`](@ref). A [`RooflineActivity`](@ref CalvanaEngine.Power.RooflineActivity) value
  has its `knee` set to the kernel's, [`knee`](@ref); a value of another type is held as it is.
- **`form = :split`**: its compute and its memory apart, two *Streams*, each on its own
  clock domain. Each kernel is `(ops = n, bytes = b, compute = c, memory = m)`: on the first
  *Stream*, `Quantum(c, Cycles(n / per_cycle), (2 => k - 1,))`; on the second, `Quantum(m,
  Seconds(b / bandwidth), (1 => k - 1,))`. Each kernel waits for the other side's kernel
  before it, so that it lasts the longer of its two sides, and the side done first holds its
  *Stream*'s idle value meanwhile.
- **`table`**, given, lets each kernel's values, its `value`, or its `compute` and
  `memory`, be labels, `Symbol`s, which the table, an `AbstractDict` from each label to its
  value, values once, when the kernels are built, before each kernel's knee is set; a label
  no kernel uses may be in the table. The keywords are the same.
- **`idle`**, a value of the kernels' type, is what an *Entry* holds while it waits; left out,
  the workload gives none. It is a value with a `table` too: `idle = table[:quiet]`.

A kernel of `0` bytes is bound by the clock at any frequency. In the `:unit` form, a copy, a
kernel of `0` operations over `b > 0` bytes, is bound by memory at any frequency: its
*Quantum* is `a => Seconds(b / bandwidth)` with the value's `knee` `0`, and its *Stream*
then asks for two kinds. A kernel of `0` operations over `0` bytes is served at once.

Like any trace asking for more than [`Seconds`](@ref), a roofline workload needs a nominal
frequency for each *Entry* (see [`build_workload`](@ref)).

# Errors

Throws `ArgumentError`, naming the number and the kernel, where:
- `form` is neither `:unit` nor `:split`;
- `per_cycle` or `bandwidth` is not finite and above `0`;
- a kernel's value is a label and no `table` is given, or is a value and a `table` is given;
- `table` has no value for some of the kernels' labels, naming every one;
- a kernel's `ops` or `bytes` is not finite and `0` or more. A kernel never lasts for ever:
  a *Stream* that repeats or holds its kernels says so with `at_end` (see [`build_workload`](@ref)).

# Examples
Four operations a cycle and 10 GB/s; a kernel of 4 × 10⁶ operations over 8 × 10⁶ bytes, whose
knee is at 1.25 GHz, run alone in steps of 0.1 ms, as one piece and with its compute and
memory apart:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: RooflineKernels, dry_run, history

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> piece = RooflineKernels([(ops=4e6, bytes=8e6, value=busy)]; per_cycle=4,
                               bandwidth=10e9, idle=quiet);

julia> parts = RooflineKernels([(ops=4e6, bytes=8e6, compute=busy, memory=busy)];
                               per_cycle=4, bandwidth=10e9, form=:split, idle=quiet);

julia> alone(w, F) = dry_run(w, [1], [[1]]; F=[F], dt=1e-4, steps=100,
                             nominal_frequency=[2e9]);

julia> apart(w, F) = dry_run(w, [1, 2], [[1], [2]]; F=[F, 1e9], dt=1e-4,   # compute, memory
                             steps=100, nominal_frequency=[2e9, 1e9]);

julia> ran(wl_manager) = (h = only(history(wl_manager)); sum(h.steps_held[h.entry .== 1]));

julia> ran(alone(piece, 1e9)), ran(alone(piece, 2e9))    # 1 ms by the clock, 0.8 ms by memory
(10, 8)

julia> ran(apart(parts, 1e9)), ran(apart(parts, 2e9))    # the same, compute waiting at 2 GHz
(10, 8)
```
"""
struct RooflineKernels{T<:TraceData}
    "The trace the kernels are written as, which every chip it is built for replays."
    trace::T
end

function RooflineKernels(
    kernels::AbstractVector;
    per_cycle::Real,
    bandwidth::Real,
    form::Symbol=:unit,
    idle=nothing,
)
    _check_form(form)
    _check_unlabelled(
        kernels,
        _value_fields(form),
        "kernel",
        "the roofline",
        "RooflineKernels(kernels, table; …)",
    )
    _check_numbers(kernels, per_cycle, bandwidth)
    streams = if form === :unit
        _unit(kernels, per_cycle, bandwidth)
    else
        _split(kernels, per_cycle, bandwidth)
    end
    return RooflineKernels(TraceData(streams; idle))
end

function RooflineKernels(
    kernels::AbstractVector{<:NamedTuple},
    table::AbstractDict{Symbol};
    form::Symbol=:unit,
    kw...,
)
    _check_form(form)
    valued = _valued(
        kernels, _value_fields(form), table, "kernel", "RooflineKernels(kernels; …)"
    )
    return RooflineKernels(valued; form, kw...)
end

"""
    _check_form(form::Symbol) -> Nothing

Throw `ArgumentError` where `form` is neither `:unit` nor `:split`.
"""
function _check_form(form::Symbol)
    form in (:unit, :split) || throw(
        ArgumentError("a roofline's form is `:unit` or `:split`; `:$(form)` was given")
    )
    return nothing
end

"""
    _value_fields(form::Symbol) -> Tuple

Return the fields of a kernel holding its values in the roofline's `form`: its `value` in
the `:unit` form, its `compute` and its `memory` in the `:split` form.
"""
_value_fields(form::Symbol) = form === :split ? (:compute, :memory) : (:value,)

"""
    _check_numbers(kernels, per_cycle, bandwidth)

Throw `ArgumentError` where `per_cycle` or `bandwidth` is not finite and above `0`, or where a
kernel's `ops` or `bytes` is not finite and `0` or more, naming the number and the kernel.
"""
function _check_numbers(kernels, per_cycle, bandwidth)
    # `NaN` fails every comparison, so each test below refuses it with the rest.
    for (name, x) in (("per_cycle", per_cycle), ("bandwidth", bandwidth))
        isfinite(x) && x > 0 || throw(
            ArgumentError("a roofline's `$(name)` is finite and above 0; $(x) was given"),
        )
    end
    for (i, k) in enumerate(kernels), (name, x) in (("ops", k.ops), ("bytes", k.bytes))
        isfinite(x) && x >= 0 || throw(
            ArgumentError(
                "a kernel's `$(name)` is finite and 0 or more; kernel $(i) has $(x)"
            ),
        )
    end
    return nothing
end

"""
    _unit(kernels, per_cycle, bandwidth) -> Vector

Return the one *Stream* of a roofline of `kernels` as one piece: each kernel a *Quantum* of
[`Roofline`](@ref) with its value's knee set to the kernel's, or of [`Seconds`](@ref) for a
copy.
"""
function _unit(kernels, per_cycle, bandwidth)
    quanta = map(kernels) do k
        # A copy lasts its bytes' time at any frequency, which a Roofline, counted in
        # operations, cannot hold: with none to count, its ceiling of 0 gives a time of
        # 0 / 0.
        if iszero(k.ops) && !iszero(k.bytes)
            return _with_knee(k.value, 0.0) => Seconds(k.bytes / bandwidth)
        end
        r = Roofline(k.ops, per_cycle, _ceiling(k, bandwidth))
        return _with_knee(k.value, knee(r)) => r
    end
    return [quanta]
end

"""
    _split(kernels, per_cycle, bandwidth) -> Vector

Return the two *Streams* of a roofline of `kernels` with its compute and its memory apart:
the compute's cycles and the memory's seconds, each kernel waiting for the other side's
before it.
"""
function _split(kernels, per_cycle, bandwidth)
    compute = [
        Quantum(k.compute, Cycles(k.ops / per_cycle), (2 => i - 1,)) for
        (i, k) in enumerate(kernels)
    ]
    memory = [
        Quantum(k.memory, Seconds(k.bytes / bandwidth), (1 => i - 1,)) for
        (i, k) in enumerate(kernels)
    ]
    return [compute, memory]
end

"""
    _ceiling(kernel, bandwidth) -> Float64

Return the operations a second `bandwidth`, in bytes a second, allows `kernel`, `Inf` where it
moves no bytes.
"""
function _ceiling(kernel, bandwidth)
    return iszero(kernel.bytes) ? Inf : bandwidth * kernel.ops / kernel.bytes
end

"""
    _with_knee(value, κ) -> value

Return `value` with its knee set to `κ` where it holds one, as a
[`RooflineActivity`](@ref CalvanaEngine.Power.RooflineActivity) does, and as it is otherwise.
"""
_with_knee(value, κ) = value
function _with_knee(x::RooflineActivity, κ)
    return RooflineActivity(x.ceq, x.ceq_wait, x.coff, x.pact, κ, x.transfer)
end

TraceData(w::RooflineKernels) = w.trace
_sequence_count(w::RooflineKernels) = _sequence_count(w.trace)
instantiate(w::RooflineKernels, setup) = instantiate(w.trace, setup)
activity_type(w::RooflineKernels) = activity_type(w.trace)
idle_activity(w::RooflineKernels) = idle_activity(w.trace)

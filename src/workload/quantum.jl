# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A barrier is part of the Quantum it holds back, as its value and requirement are, so that it
# exists only where the Quantum does, travels with it into a trace, and names what the model
# knows: its own Streams, never the Entries or the clocks the chip gives them. See
# `docs/src/workload/structure.md`.

"""
    Quantum(value, requirement, after=())

One *Quantum* of an *Entry*'s sequence, as [`next_quantum!`](@ref) gives one that waits: the
*Activity* value it holds, how much it asks for, an [`AbstractRequirement`](@ref), and `after`,
its barrier, what must have happened before it starts. A *Quantum* that waits for nothing may
be given as `value => requirement` instead.

`after` is a `Tuple` of pairs `s => c`, each met once **every *Entry* of *Stream* `s`** has
served `c` *Quanta* of its sequence's current repetition:

- **`s` numbers the workload's own *Streams***, in the order [`workload`](@ref) pairs them with
  *Activities*, as a trace numbers its sequences. A model never names an *Entry* or a clock
  domain: the manager waits for each *Entry* of `s`, on whatever clocks the chip gives it.
- **`c` counts from the start of the repetition**, so a sequence that starts again waits again
  as it did the first time.
- **Until every pair is met, the *Entry* holds its *Stream*'s idle value**, and it starts at
  the moment the last is met, inside a step if it falls there.

The type of `after` is the model's [`barrier_type`](@ref).

# Examples
Load, then compute: the third block of compute, on *Stream* 2, waits for *Stream* 1 to have
loaded three:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: Cycles, Quantum

julia> compute = CMOSActivity(1e-9, 0.0, 0.0);

julia> q = Quantum(compute, Cycles(2e6), (1 => 3,));

julia> q.after
(1 => 3,)
```
"""
struct Quantum{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    "The *Activity* value it holds."
    value::S
    "How much it asks for."
    requirement::R
    "Its barrier: pairs `s => c`, a *Stream* of the workload and a count of its *Quanta*."
    after::B
end

function Quantum(value::AbstractActivity, requirement::AbstractRequirement)
    return Quantum(value, requirement, ())
end

"""
    _parts(quantum) -> Tuple

Return the value, the requirement and the barrier of `quantum`, a [`Quantum`](@ref) or a
`value => requirement` pair, which waits for nothing.
"""
_parts(q::Pair) = (q.first, q.second, ())
_parts(q::Quantum) = (q.value, q.requirement, q.after)

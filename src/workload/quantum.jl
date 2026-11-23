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

`after` is a `Tuple` of conditions, all of which must hold; `()` waits for nothing. A condition
is one of:

- **`s => c`**, met once **every *Entry* reading sequence `s`** has served `c` *Quanta* in
  the waiting *Entry*'s repetition of its sequence, has gone on to a later repetition, or
  has ended and will not start again, having done all it ever will;
- **[`AllOf`](@ref)`(conditions...)`**, met once all of them are;
- **[`AnyOf`](@ref)`(conditions...)`**, met once any of them is.

What a condition names:

- **`s` numbers the workload's own sequences**, as a trace numbers them, and is one of them:
  a [`TraceData`](@ref) refuses another when it is built, and a model of one's own that
  names another fails during the run. A model never names an *Activity*, an *Entry* or a
  clock domain: the manager waits for every *Entry* reading `s`, for whichever *Streams*
  read it (see `sequence` in [`build_workload`](@ref)), on whatever clocks the chip gives them; a
  sequence no *Entry* reads passes at once.
- **`c` counts within a repetition.** A *Quantum* waits for the same repetition of the
  sequences it names as its own: a sequence that starts again waits again as the first time,
  and one already a repetition ahead has passed.

**Until `after` holds, the *Entry* holds its *Stream*'s idle value**, and it starts at the
moment it holds, inside a step if it falls there. The type of `after` is the model's
[`barrier_type`](@ref).

# Examples
Load, then compute: the third block of compute waits for *Stream* 1 to have loaded three; a
reduction waits for whichever of two producers, *Streams* 2 and 3, gives its first result:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Workload: AnyOf, Cycles, Quantum

julia> compute = CMOSActivity(1e-9, 0.0, 0.0);

julia> Quantum(compute, Cycles(2e6), (1 => 3,)).after
(1 => 3,)

julia> Quantum(compute, Cycles(5e5), (AnyOf(2 => 1, 3 => 1),)).after
(AnyOf{Tuple{Pair{Int64, Int64}, Pair{Int64, Int64}}}((2 => 1, 3 => 1)),)
```
"""
struct Quantum{S<:AbstractActivity,R<:AbstractRequirement,B<:Tuple}
    "The *Activity* value it holds."
    value::S
    "How much it asks for."
    requirement::R
    "Its barrier: conditions on the workload's sequences, all of which must hold."
    after::B
end

function Quantum(value::AbstractActivity, requirement::AbstractRequirement)
    return Quantum(value, requirement, ())
end

"""
    AllOf(conditions...)

A condition of a [`Quantum`](@ref)'s barrier met once every one of `conditions` is: each `s =>
c` or another `AllOf` or [`AnyOf`](@ref). A barrier's `Tuple` is already all of its
conditions; `AllOf` is for a conjunction inside an `AnyOf`.

# Examples
*Stream* 1 has served 4, or both 2 and 3 have served 2:
```jldoctest
julia> using CalvanaEngine.Workload: AllOf, AnyOf

julia> after = (AnyOf(1 => 4, AllOf(2 => 2, 3 => 2)),);
```
"""
struct AllOf{C<:Tuple}
    "The conditions, all of which must hold."
    conditions::C
end

AllOf(conditions...) = AllOf(conditions)

"""
    AnyOf(conditions...)

A condition of a [`Quantum`](@ref)'s barrier met once any one of `conditions` is: each `s => c`
or an [`AllOf`](@ref) or another `AnyOf`. One with no conditions is never met.
"""
struct AnyOf{C<:Tuple}
    "The conditions, any one of which is enough."
    conditions::C
end

AnyOf(conditions...) = AnyOf(conditions)

"""
    _is_barrier(T::Type) -> Bool

Return whether `T` is the type of a barrier, a `Tuple` of conditions, or a small `Union` of
them; or, for an element, a condition: `Pair{Int,Int}`, an [`AllOf`](@ref) or an
[`AnyOf`](@ref) of conditions.
"""
function _is_barrier(T::Type)
    return if T isa Union
        all(_is_barrier, Base.uniontypes(T))
    else
        T <: Tuple && all(_is_condition, fieldtypes(T))
    end
end

"""
    _is_condition(T::Type) -> Bool

Return whether `T` is the type of one condition of a barrier.
"""
_is_condition(T::Type) = T === Pair{Int,Int}
_is_condition(::Type{AllOf{C}}) where {C} = _is_barrier(C)
_is_condition(::Type{AnyOf{C}}) where {C} = _is_barrier(C)

"""
    _parts(quantum) -> Tuple

Return the value, the requirement and the barrier of `quantum`, a [`Quantum`](@ref) or a
`value => requirement` pair, which waits for nothing.
"""
_parts(q::Pair) = (q.first, q.second, ())
_parts(q::Quantum) = (q.value, q.requirement, q.after)

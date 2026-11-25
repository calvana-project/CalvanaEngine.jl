# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# How the manager turns each workload model's Quanta into steps, the same for every model. Within
# a step, each Entry written is served Quantum after Quantum, and at each turn the Entry whose next
# event comes first in the step goes on: the end of its current Quantum, or the start of its next.
# An Entry that ends, or that waits, does so where in the step it falls, so that a barrier or a
# restart inside a step happens where it falls, not at the step's end.
#
# Each Entry's state is what is left of its current Quantum, as the steps it takes at the pace a
# step served it at when last counted. It is converted only when that pace changes, at a new F or
# dt, and cut by whole steps, which is exact in Float64, so it does not drift however often the
# simulation calls. Instants inside a step are fractions of it, and each Quantum is weighted by
# its exact time. See `docs/src/workload/structure.md`.

# An end within this fraction of a step boundary, relative to the boundary's distance from the
# step's start, is on it. Lengths written as decimals and sums of many pieces land a few ulps off
# the boundary they were meant to end on (`0.043 / 0.001` is 42.99999999999999), which would hold
# one whole step fewer and mix a sliver of the next Quantum into another step. A billionth covers
# the rounding of a million summed pieces and moves no value by anything a power model can see;
# each boundary moves one end at most, so no carry is kept.
const _TIE = 1e-9

"""
    _step!(b::_Bound, wl_manager::ChipWorkload, steps_left::Int, dt::Float64) -> Nothing

Write the values, holds and account of each of `b`'s *Entries* whose values have run out,
serving their *Quanta* through the step at their frequencies.
"""
function _step!(b::_Bound, wl_manager::ChipWorkload, steps_left::Int, dt::Float64)
    for e in eachindex(b.held)
        written = iszero(b.held[e])
        b.writing[e] = b.fresh[e] = written
        # A row records the repetition its values start in: the one in force here, unless an
        # end falls exactly at the step's start, which `_end!` then moves it past. Taken for
        # every Entry, written or not, so that no branch is paid: an Entry not written records
        # no row this call.
        b.row_repetition[e] = b.repetition[e]
        b.ended_at[e] = b.last_end[e] = -1.0
        # The uncoupled path sets the rest itself, at the end of each Entry's step.
        (written && b.coupled) || continue
        b.filled[e] = 0.0
        b.progress[e] = b.nominal_progress[e] = 0.0
    end
    if b.coupled
        # Entries that wait for each other go on in the order their events come in the step.
        while true
            e, at = _next_event(b, dt)
            iszero(e) && break
            b.live[e] ? _finish!(b, e, dt) : _start!(b, e, dt)
        end
        for e in eachindex(b.held)
            b.writing[e] && _fill!(b, e, steps_left, dt)
        end
        _hold_waiting!(b)
    else
        # Entries that never wait for each other are each served on their own, in one pass.
        for e in eachindex(b.held)
            b.writing[e] && _serve_alone!(b, e, steps_left, dt)
        end
    end
    return nothing
end

"""
    _serve_alone!(b::_Bound, e::Int, steps_left::Int, dt::Float64) -> Nothing

Serve *Entry* `e` through the step on its own, as an *Entry* that waits for no other: its
*Quanta* in turn, then what it holds after its end; set its values, its hold and its account.
"""
@inline function _serve_alone!(b::_Bound, e::Int, steps_left::Int, dt)
    # The Entry's state is held in locals for the call and written back once: an Entry may be
    # given several Quanta in one step, and reading and writing the manager's vectors at each
    # is what costs, not the arithmetic.
    F, nominal_F = b.frequency[e], b.nominal[e]
    value, kind, left, pace = b.value[e], b.kind[e], b.left[e], b.pace[e]
    live, served = b.live[e], b.served[e]
    filled, out = 0.0, value
    progress = nominal = 0.0
    while true
        if !live && !b.over[e]
            quantum = next_quantum!(b.workload, e)
            if isnothing(quantum)
                b.value[e], b.served[e], b.filled[e] = value, served, filled
                _end!(b, e, dt)
                continue
            end
            value, kind, after = _parts(quantum)
            _log!(b, e, value, kind, after)
            # As drawn, what is left is the amount itself: the steps it takes at a pace of 1.
            left, pace, live = amount(kind), 1.0, true
        end
        if b.over[e]
            b.value[e], b.served[e] = value, served
            out = _mixed(out, filled, _after(b, e), 1.0 - filled, F)
            b.held[e] = iszero(filled) ? _FOREVER : 1
            b.state[e] = iszero(filled) ? _after_state(b, e) : :run
            break
        end
        left, pace, x = _retimed(kind, left, pace, F, dt)
        x > 0 && (b.had[e] = true)
        at = _ending(filled, x)
        if at < 1
            # It ends inside the step.
            k = at - filled
            out = _mixed(out, filled, value, k, F)
            p, q = _account(kind, F, nominal_F, k * dt)
            progress, nominal = progress + p, nominal + q
            filled = at
            left, live = 0.0, false
            served += 1
            continue
        end
        if iszero(filled)
            # Whole steps of it, from the step's start.
            n = min(_whole(at), steps_left)
            out, b.held[e] = value, n
        else
            n = 1
            out = _mixed(out, filled, value, 1.0 - filled, F)
            b.held[e] = 1
        end
        p, q = _account(kind, F, nominal_F, (n - filled) * dt)
        progress, nominal = progress + p, nominal + q
        left = _left_after(left, x, at, n, filled)
        break
    end
    if !b.over[e]
        b.value[e], b.kind[e], b.left[e], b.pace[e] = value, kind, left, pace
        b.live[e], b.served[e] = live, served
        b.state[e] = :run
    end
    b.out[e], b.filled[e] = out, 1.0
    b.progress[e], b.nominal_progress[e] = progress, nominal
    return nothing
end

"""
    _next_event(b::_Bound, dt::Float64) -> Tuple{Int,Float64}

Return the *Entry* of `b` written in this call whose next event comes first within the step,
and where it comes, as a fraction of the step: the end of its current *Quantum*, or the start
of its next; `(0, 1.0)` where none comes before the step's end.
"""
function _next_event(b::_Bound, dt::Float64)
    first_entry, first_at = 0, 1.0
    for e in eachindex(b.held)
        (b.writing[e] && !b.waiting[e] && !b.over[e]) || continue
        at = b.live[e] ? _ending(b.filled[e], _steps!(b, e, dt)) : b.filled[e]
        if at < first_at
            first_entry, first_at = e, at
        end
    end
    return first_entry, first_at
end

"""
    _retimed(kind, left::Float64, pace::Float64, F::Float64, dt::Float64)
        -> NTuple{3,Float64}

Return what is left of a *Quantum* of `kind`, `left` steps at `pace`, counted at the pace a
step of `dt` at `F` serves it at, that pace, and the steps it still takes: unchanged where the
pace is the same, converted once where it changed; `Inf` steps, with `left` and `pace` kept,
where it is not served.
"""
@inline function _retimed(kind, left::Float64, pace::Float64, F::Float64, dt::Float64)
    left <= 0 && return 0.0, pace, 0.0
    per = service_rate(kind, F) * dt
    # The same F and dt give the same pace to the last bit, so a Quantum held over many calls at
    # one frequency is never converted, and its whole-step cuts stay exact.
    per == pace && return left, pace, left
    per > 0 || return left, pace, Inf
    x = left * pace / per
    return x, per, x
end

"""
    _ending(filled::Float64, x::Float64) -> Float64

Return where a *Quantum* that still takes `x` steps from `filled`, a fraction of the step under
way, ends, as an instant in steps from the step's start: its exact end, or the step boundary
it is within `_TIE` of; never before `filled`.
"""
@inline function _ending(filled::Float64, x::Float64)
    x > 0 || return filled
    return max(_snapped(filled + x), filled)
end

"""
    _snapped(at::Float64) -> Float64

Return `at`, an instant in steps from the start of the step under way, as the step boundary
after the start it lies within `_TIE` of, relative to that boundary; `at` itself otherwise.
"""
@inline function _snapped(at::Float64)
    r = round(at)
    return (r >= 1 && abs(at - r) <= _TIE * r) ? r : at
end

"""
    _whole(at::Float64) -> Int

Return the whole steps before `at`, an instant in steps; `_FOREVER` where they are beyond
counting.
"""
@inline _whole(at::Float64) = at >= _FOREVER ? _FOREVER : floor(Int, at)

"""
    _left_after(left::Float64, x::Float64, at::Float64, n::Int, filled::Float64) -> Float64

Return what is left of a *Quantum*, `left` steps that take `x` steps from `filled` and end at
`at`, once served to the end of `n` steps: nothing where it ends on that boundary; otherwise
`n - filled` steps fewer, or as many as before where it is not served.
"""
@inline function _left_after(
    left::Float64, x::Float64, at::Float64, n::Int, filled::Float64
)
    at == n && return 0.0
    # Taking whole steps off is exact, so a Quantum cut at every call does not drift.
    return isinf(x) ? left : left - (n - filled)
end

"""
    _account(kind, F::Float64, nominal_F::Float64, τ::Float64) -> NTuple{2,Float64}

Return the progress `τ` seconds of a *Quantum* of `kind` make at `F`, the time, in s, the
service they give would take at the nominal frequency `nominal_F`; and the progress they would
make at `nominal_F`, `τ` itself.
"""
@inline function _account(kind, F::Float64, nominal_F::Float64, τ::Float64)
    # The ratio first: at the nominal frequency it is exactly 1, and the progress exactly τ.
    return τ * (service_rate(kind, F) / service_rate(kind, nominal_F)), τ
end

"""
    _mixed(value, filled::Float64, x, k::Float64, F::Float64) -> value

Return `value`, the step's value over its first `filled`, a fraction of the step, with `x` held
`k` of the step more mixed in, for the *Entry*'s frequency `F`.
"""
@inline function _mixed(value, filled::Float64, x, k::Float64, F::Float64)
    k > 0 || return value
    return iszero(filled) ? x : combine_activities((value, x), (filled, k), F)
end

"""
    _steps!(b::_Bound, e::Int, dt::Float64) -> Float64

Return the steps *Entry* `e`'s current *Quantum* still takes at its frequency, converting what is
left of it where the pace a step serves it at has changed.
"""
@inline function _steps!(b::_Bound, e::Int, dt::Float64)
    b.left[e], b.pace[e], x = _retimed(b.kind[e], b.left[e], b.pace[e], b.frequency[e], dt)
    return x
end

"""
    _add!(b::_Bound, e::Int, x, at::Float64) -> Nothing

Mix the value `x`, held from where *Entry* `e`'s step is filled to `at`, a fraction of the
step, into its value for the step under way, and fill it to `at`.
"""
@inline function _add!(b::_Bound, e::Int, x, at::Float64)
    k = at - b.filled[e]
    k > 0 || return nothing
    b.out[e] = _mixed(b.out[e], b.filled[e], x, k, b.frequency[e])
    b.filled[e] = at
    # Time spent in a repetition, running or waiting: after its end, none is.
    b.over[e] || (b.had[e] = true)
    return nothing
end

"""
    _serve!(b::_Bound, e::Int, τ::Float64) -> Nothing

Count `τ` seconds of *Entry* `e`'s current *Quantum* in its account.
"""
@inline function _serve!(b::_Bound, e::Int, τ::Float64)
    p, q = _account(b.kind[e], b.frequency[e], b.nominal[e], τ)
    b.progress[e] += p
    b.nominal_progress[e] += q
    return nothing
end

"""
    _finish!(b::_Bound, e::Int, dt::Float64) -> Nothing

Serve the rest of *Entry* `e`'s current *Quantum*, which ends inside the step, and let go every
*Entry* that waited for it alone.
"""
function _finish!(b::_Bound, e::Int, dt::Float64)
    x = _steps!(b, e, dt)
    x > 0 && (b.had[e] = true)
    at = _ending(b.filled[e], x)
    _serve!(b, e, (at - b.filled[e]) * dt)
    _add!(b, e, b.value[e], at)
    b.left[e], b.live[e] = 0.0, false
    b.served[e] += 1
    b.waits.done[e] += 1
    _release!(b, at)
    return nothing
end

"""
    _release!(b::_Bound, at::Float64) -> Nothing

Let go, at `at`, a fraction of the step, every *Entry* of `b` written in this call that waits
and may now go on: after a *Quantum*'s end, a sequence's end or a restart, each of which a
barrier may wait for.
"""
function _release!(b::_Bound, at::Float64)
    for x in eachindex(b.held)
        (b.writing[x] && b.waiting[x] && !b.over[x] && _ready(b, x)) || continue
        _add!(b, x, _idle(b, x), at)
        b.waiting[x] = false
    end
    return nothing
end

"""
    _ready(b::_Bound, e::Int) -> Bool

Return whether *Entry* `e` may go on: where its next *Quantum* is drawn and pending, whether
its barrier holds; otherwise whether its `link`ed *Entries* have served the *Quanta* before its
next.
"""
function _ready(b::_Bound, e::Int)
    w = b.waits
    w.pending[e] && return _holds(b, e, w.after[e])
    q = b.served[e] + 1
    for p in w.linked[b.stream[e]]
        b.served[p] >= q - 1 || return false
    end
    return true
end

"""
    _holds(b::_Bound, e::Int, condition) -> Bool

Return whether `condition`, of *Entry* `e`'s barrier, holds: a `Tuple` or an [`AllOf`](@ref)
where all its conditions do, an [`AnyOf`](@ref) where one does, and `s => c` where every *Entry*
reading sequence `s` has served `c` *Quanta* in `e`'s repetition, is in a later one, or will
not start again.
"""
_holds(b::_Bound, e::Int, conditions::Tuple) = _all_hold(b, e, conditions)
_holds(b::_Bound, e::Int, condition::AllOf) = _all_hold(b, e, condition.conditions)
_holds(b::_Bound, e::Int, condition::AnyOf) = _any_holds(b, e, condition.conditions)
function _holds(b::_Bound, e::Int, (s, c)::Pair{Int,Int})
    for k in b.waits.members[s]
        _passed(b, e, k, c) || return false
    end
    return true
end

"""
    _all_hold(b::_Bound, e::Int, conditions::Tuple) -> Bool

Return whether every one of `conditions` holds for *Entry* `e`.
"""
_all_hold(b::_Bound, e::Int, ::Tuple{}) = true
function _all_hold(b::_Bound, e::Int, conditions::Tuple)
    return _holds(b, e, first(conditions)) && _all_hold(b, e, Base.tail(conditions))
end

"""
    _any_holds(b::_Bound, e::Int, conditions::Tuple) -> Bool

Return whether one of `conditions` holds for *Entry* `e`; `false` where there is none.
"""
_any_holds(b::_Bound, e::Int, ::Tuple{}) = false
function _any_holds(b::_Bound, e::Int, conditions::Tuple)
    return _holds(b, e, first(conditions)) || _any_holds(b, e, Base.tail(conditions))
end

"""
    _passed(b::_Bound, e::Int, k::Int, c::Int) -> Bool

Return whether *Entry* `k` has served `c` *Quanta* in *Entry* `e`'s repetition of its
sequence, has gone on to a later repetition, or will not start again.
"""
@inline function _passed(b::_Bound, e::Int, k::Int, c::Int)
    # An Entry that will not start again has done all it ever will, as `until` reads it:
    # waiting on it for more could only wait for ever.
    b.ended[k] >= _FOREVER && return true
    r, rk = b.repetition[e], b.repetition[k]
    return rk > r || (rk == r && b.waits.done[k] >= c)
end

"""
    _start!(b::_Bound, e::Int, dt::Float64) -> Nothing

Start *Entry* `e`'s next *Quantum*, or have it wait: for its `link`ed *Entries* before it is
drawn, then for its barrier; or apply what its *Stream* does at its end where its sequence
has ended.
"""
@inline function _start!(b::_Bound, e::Int, dt::Float64)
    w = b.waits
    if !w.pending[e]
        # `link` holds an Entry back before its next Quantum is drawn, so that a sequence's end
        # is reached by every linked Entry together; a barrier comes with the Quantum.
        if b.coupled && !_ready(b, e)
            b.waiting[e] = true
            return nothing
        end
        quantum = next_quantum!(b.workload, e)
        if isnothing(quantum)
            _end!(b, e, dt)
            return nothing
        end
        value, kind, after = _parts(quantum)
        _log!(b, e, value, kind, after)
        b.value[e], b.kind[e], b.left[e], b.pace[e] = value, kind, amount(kind), 1.0
        w.after[e], w.pending[e] = after, true
    end
    if b.coupled && !_ready(b, e)
        b.waiting[e] = true
        return nothing
    end
    w.pending[e], b.live[e] = false, true
    return nothing
end

"""
    _log!(b::_Bound, e::Int, value, requirement, after) -> Nothing

Add the *Quantum* of `value`, `requirement` and barrier `after` to the *Quanta* *Entry* `e`
was given, where `b` records its history and `e` is in its sequence's first repetition.
"""
@inline function _log!(b::_Bound, e::Int, value, requirement, after)
    # A rewind gives the same sequence again, so a later repetition adds nothing to a trace.
    (b.given.record && b.repetition[e] == 1) || return nothing
    push!(b.given.values[e], value)
    push!(b.given.requirements[e], requirement)
    push!(b.given.afters[e], after)
    return nothing
end

"""
    _end!(b::_Bound, e::Int, dt::Float64) -> Nothing

Apply, where in the step it ends, what *Entry* `e`'s *Stream* does at its end. Throw
`ArgumentError` where its repetition took time and yet ended less than Float64 can resolve
in the step after the one before it, naming its *Stream*.
"""
function _end!(b::_Bound, e::Int, dt::Float64)
    # A repetition too short for the step to resolve is refused here, where every way of
    # repeating ends. Its time added to the instant leaves the instant where it was, so it
    # would end and start again at that instant for ever. Two ends are compared only within
    # one step, since an instant is a fraction of the step it is in.
    (b.had[e] && b.filled[e] - b.last_end[e] < eps(1.0)) && _too_short(b, e, dt)
    b.last_end[e] = b.filled[e]
    before = b.ended[e]
    b.ended[e] += 1
    policy = b.at_end[b.stream[e]]
    # A repetition that took no time, ending at the instant it started, would end again at once
    # if started again, for ever. As the limit of ever shorter repetitions, it has made every
    # repetition at that instant: it is not started again, and counts as every end.
    if policy === :restart && b.had[e]
        rewind!(b.workload, e)
        b.repetition[e] += 1
        iszero(b.filled[e]) && (b.row_repetition[e] = b.repetition[e])
        b.waits.done[e] = 0
        b.had[e] = false
    else
        b.over[e] = true
        if policy === :restart_together
            _restart_together!(b, b.filled[e])
        else
            # It will not start again, under `:idle` or `:hold` or as the limit above: it has
            # reached every end `until` can count, so that a number of ends waits only for the
            # Streams that repeat.
            b.ended[e] = _FOREVER
        end
    end
    # The end that reaches the number of ends the run waits for is where the run may end, not
    # the first end in the step: a step's first end can fall on its start and the deciding one
    # later in it.
    before < max(b.goal, 1) <= b.ended[e] && (b.ended_at[e] = b.filled[e])
    # A later repetition, or an end for good, may meet what another Entry waits for.
    b.coupled && _release!(b, b.filled[e])
    return nothing
end

"""
    _too_short(b::_Bound, e::Int, dt::Float64)

Throw `ArgumentError` naming the *Stream* of *Entry* `e` of `b`, its frequency and `dt`: its
sequence repeats in less than Float64 can resolve in a step of `dt`.
"""
@noinline function _too_short(b::_Bound, e::Int, dt::Float64)
    return throw(
        ArgumentError(
            "the Stream $(b.streams[b.stream[e]]) repeats in less than Float64 can " *
            "resolve in a step: at $(_as_written(b.frequency[e])) Hz, in steps of " *
            "$(_as_written(dt)) s, a repetition ended within $(_as_written(eps(1.0))) of a " *
            "step of the one before, and would start again there for ever; give its " *
            "sequence more time, or the run a longer `dt`",
        ),
    )
end

"""
    _restart_together!(b::_Bound, at::Float64) -> Nothing

Start the *Entries* of `b`'s `:restart_together` *Streams* again, at `at`, a fraction of the
step, once every one of them has ended and one at least gave something; each holds its idle
value until then.
"""
function _restart_together!(b::_Bound, at::Float64)
    any_had = false
    for e in eachindex(b.held)
        b.at_end[b.stream[e]] === :restart_together || continue
        b.over[e] || return nothing
        any_had |= b.had[e]
    end
    if !any_had
        # Every repetition of the group took no time: as for `:restart`, the limit, every
        # end at once, and none started again.
        for e in eachindex(b.held)
            b.at_end[b.stream[e]] === :restart_together && (b.ended[e] = _FOREVER)
        end
        return nothing
    end
    for e in eachindex(b.held)
        b.at_end[b.stream[e]] === :restart_together || continue
        # The idle value up to the restart belongs to the repetition that ended.
        b.writing[e] && _add!(b, e, _idle(b, e), at)
        rewind!(b.workload, e)
        b.repetition[e] += 1
        iszero(at) && (b.row_repetition[e] = b.repetition[e])
        b.waits.done[e] = 0
        b.over[e] = b.had[e] = false
    end
    return nothing
end

"""
    _idle(b::_Bound, e::Int) -> value

Return *Entry* `e`'s *Stream*'s idle value.
"""
_idle(b::_Bound, e::Int) = b.idle[b.stream[e]]

"""
    _after(b::_Bound, e::Int) -> value

Return what *Entry* `e` holds after its sequence's end: its last value under `:hold` where it
had one, its idle value otherwise.
"""
function _after(b::_Bound, e::Int)
    b.at_end[b.stream[e]] === :hold && b.served[e] > 0 && return b.value[e]
    return _idle(b, e)
end

"""
    _after_state(b::_Bound, e::Int) -> Symbol

Return the state of a step *Entry* `e` holds whole after its sequence's end: `:hold` where it
holds its last value, `:wait` where it waits to start again with others, `:idle` otherwise.
"""
function _after_state(b::_Bound, e::Int)
    policy = b.at_end[b.stream[e]]
    _restarts_together(b, e) && return :wait
    return policy === :hold && b.served[e] > 0 ? :hold : :idle
end

"""
    _fill!(b::_Bound, e::Int, steps_left::Int, dt::Float64) -> Nothing

Fill the rest of *Entry* `e`'s step, and set the steps its values hold: whole steps of one
*Quantum* where one covers the step from its start, `1` for a step that mixes several.
"""
function _fill!(b::_Bound, e::Int, steps_left::Int, dt::Float64)
    filled = b.filled[e]
    if b.live[e]
        # Its end is at the step's end or later: one inside the step was an event.
        x = _steps!(b, e, dt)
        at = _ending(filled, x)
        if iszero(filled)
            n = min(_whole(at), steps_left)
            b.out[e] = b.value[e]
            b.had[e] = true
        else
            n = 1
            _add!(b, e, b.value[e], 1.0)
        end
        b.held[e] = n
        _serve!(b, e, (n - filled) * dt)
        b.left[e] = _left_after(b.left[e], x, at, n, filled)
        b.state[e] = :run
    else
        # Ended or waiting: what it holds fills the step. Held for ever where it has ended
        # from the step's start; where it waits, for as long as what it waits for, below.
        whole = iszero(filled)
        _add!(b, e, b.over[e] ? _after(b, e) : _idle(b, e), 1.0)
        b.held[e] = if !whole
            1
        elseif _waits(b, e)
            0
        else
            _FOREVER
        end
        # A step it ran part of is a run; one it holds whole is named for what it holds.
        b.state[e] = if !whole
            :run
        elseif b.over[e]
            _after_state(b, e)
        else
            :wait
        end
    end
    return nothing
end

"""
    _waits(b::_Bound, e::Int) -> Bool

Return whether *Entry* `e` waits for other *Entries*: for what its next *Quantum* waits for, or,
ended under `:restart_together`, for the others to end.
"""
function _waits(b::_Bound, e::Int)
    b.over[e] && return _restarts_together(b, e)
    return b.waiting[e]
end

"""
    _restarts_together(b::_Bound, e::Int) -> Bool

Return whether *Entry* `e`, ended, waits to start again with the other `:restart_together`
*Streams* of its workload: not where their repetitions took no time, and none starts again.
"""
function _restarts_together(b::_Bound, e::Int)
    # `_end!` and `_restart_together!` mark an Entry that will not start again with every end.
    return b.at_end[b.stream[e]] === :restart_together && b.ended[e] < _FOREVER
end

"""
    _hold_waiting!(b::_Bound) -> Nothing

Set the steps each *Entry* waiting from the step's start holds: as long as the fewest any
*Entry* it waits for holds, so that it is written again with the first of them. Throw
`ArgumentError` where *Entries* wait for each other and none can go on.
"""
function _hold_waiting!(b::_Bound)
    for _ in eachindex(b.held)
        changed = false
        for e in eachindex(b.held)
            (b.writing[e] && iszero(b.held[e])) || continue
            n = _fewest_awaited(b, e)
            n > 0 || continue
            b.held[e], changed = n, true
        end
        changed || break
    end
    any(e -> b.writing[e] && iszero(b.held[e]), eachindex(b.held)) || return nothing
    _deadlock(b, [e for e in eachindex(b.held) if b.writing[e] && iszero(b.held[e])])
    return nothing
end

"""
    _deadlock(b::_Bound, stuck::Vector{Int})

Throw `ArgumentError` naming the *Entries* `stuck` of `b`, and their *Streams*, which wait for
each other with none able to go on.
"""
function _deadlock(b::_Bound, stuck::Vector{Int})
    return throw(
        ArgumentError(
            "the Entries $(join(stuck, ", ")) of the Streams " *
            join(unique(b.streams[b.stream[e]] for e in stuck), ", ") *
            " wait for each other, and none can go on",
        ),
    )
end

"""
    _fewest_awaited(b::_Bound, e::Int) -> Int

Return the fewest steps any *Entry* waiting *Entry* `e` awaits holds, `0` where none holds
a known number of steps.
"""
function _fewest_awaited(b::_Bound, e::Int)
    n = _FOREVER
    if b.over[e]
        for k in eachindex(b.held)
            (b.at_end[b.stream[k]] === :restart_together && !b.over[k]) || continue
            n = _awaited(b, k, n)
        end
    elseif b.waits.pending[e]
        n = _soonest(b, e, b.waits.after[e], n)
    else
        q = b.served[e] + 1
        for p in b.waits.linked[b.stream[e]]
            b.served[p] < q - 1 && (n = _awaited(b, p, n))
        end
    end
    return n == _FOREVER ? 0 : n
end

"""
    _soonest(b::_Bound, e::Int, condition, n::Int) -> Int

Return the fewer of `n` and the steps until an *Entry* named in `condition`, of *Entry* `e`'s
barrier, and not yet past what it names, is written again: the soonest the barrier can change,
whether its conditions are all needed or any one.
"""
_soonest(b::_Bound, e::Int, conditions::Tuple, n::Int) = _soonest_of(b, e, conditions, n)
function _soonest(b::_Bound, e::Int, c::Union{AllOf,AnyOf}, n::Int)
    return _soonest_of(b, e, c.conditions, n)
end
function _soonest(b::_Bound, e::Int, (s, c)::Pair{Int,Int}, n::Int)
    for k in b.waits.members[s]
        _passed(b, e, k, c) || (n = _awaited(b, k, n))
    end
    return n
end

"""
    _soonest_of(b::_Bound, e::Int, conditions::Tuple, n::Int) -> Int

Return the fewer of `n` and the soonest any of `conditions` can change, for *Entry* `e`.
"""
_soonest_of(b::_Bound, e::Int, ::Tuple{}, n::Int) = n
function _soonest_of(b::_Bound, e::Int, conditions::Tuple, n::Int)
    n = _soonest(b, e, first(conditions), n)
    return _soonest_of(b, e, Base.tail(conditions), n)
end

"""
    _awaited(b::_Bound, k::Int, n::Int) -> Int

Return the fewer of `n` and the steps *Entry* `k`, awaited, holds before it may serve more:
`n` where `k` waits itself, holds no known number, or has ended and serves no more.
"""
function _awaited(b::_Bound, k::Int, n::Int)
    held = b.held[k]
    (held <= 0 || held >= _FOREVER || (b.over[k] && !_waits(b, k))) && return n
    return min(n, held)
end

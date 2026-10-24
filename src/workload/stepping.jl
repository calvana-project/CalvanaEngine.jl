# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# How the manager turns each workload model's Quanta into steps, the same for every model. A
# step is cut into ticks; within it, each Entry written is served Quantum after Quantum, and at
# each turn the Entry whose next event comes first in the step goes on: the end of its current
# Quantum, or the start of its next. An Entry that ends, or that waits, does so at its own tick,
# so that a barrier or a restart inside a step happens where it falls, not at the step's end.
#
# Each Entry's state is the residual of its current Quantum, in the requirement's own unit, which
# does not depend on the frequency; time is derived from it as `left / service_rate(kind, F)`
# whenever the Entry is served. Ends are rounded to the tick with the rounding carried, so the
# error stays within half a tick and never accumulates. See `docs/src/workload/structure.md`.

"""
    _step!(b::_Bound, wl::ChipWorkload, steps_left::Int, dt::Float64) -> Nothing

Write the values, holds and account of each of `b`'s *Entries* whose values have run out,
serving their *Quanta* through the step at their frequencies.
"""
function _step!(b::_Bound, wl::ChipWorkload, steps_left::Int, dt::Float64)
    m = wl.ticks
    tick, per_tick = dt / m, m / dt
    for e in eachindex(b.held)
        written = iszero(b.held[e])
        b.writing[e] = b.fresh[e] = written
        b.ended_at[e] = -1
        # The uncoupled path sets the rest itself, at the end of each Entry's step.
        (written && b.coupled) || continue
        b.filled[e] = 0
        b.progress[e] = b.nominal_progress[e] = 0.0
    end
    if b.coupled
        # Entries that wait for each other go on in the order their events come in the step.
        while true
            e, at = _next_event(b, m, per_tick)
            iszero(e) && break
            b.live[e] ? _finish!(b, e, at, tick, per_tick) : _start!(b, e)
        end
        for e in eachindex(b.held)
            b.writing[e] && _fill!(b, e, m, steps_left, dt, tick, per_tick)
        end
        _hold_waiting!(b)
    else
        # Entries that never wait for each other are each served on their own, in one pass.
        for e in eachindex(b.held)
            b.writing[e] && _serve_alone!(b, e, m, steps_left, dt, tick, per_tick)
        end
    end
    return nothing
end

"""
    _serve_alone!(b::_Bound, e::Int, m::Int, steps_left::Int, dt::Float64, tick::Float64,
                  per_tick::Float64) -> Nothing

Serve *Entry* `e` through the step on its own, as an *Entry* that waits for no other: its
*Quanta* in turn, then what it holds after its end; set its values, its hold and its account.
"""
@inline function _serve_alone!(
    b::_Bound, e::Int, m::Int, steps_left::Int, dt, tick, per_tick
)
    # The Entry's state is held in locals for the call and written back once: an Entry may be
    # given several Quanta in one step, and reading and writing the manager's vectors at each
    # is what costs, not the arithmetic.
    F, nominal_F = b.frequency[e], b.nominal[e]
    value, kind, left, slack = b.value[e], b.kind[e], b.left[e], b.slack[e]
    live, served = b.live[e], b.served[e]
    filled, out = 0, value
    progress = nominal = 0.0
    while true
        if !live && !b.over[e]
            quantum = next_quantum!(b.workload, e)
            if isnothing(quantum)
                b.value[e], b.served[e], b.filled[e] = value, served, filled
                _end!(b, e)
                continue
            end
            value, kind, after = _parts(quantum)
            _log!(b, e, value, kind, after)
            left, live = amount(kind), true
        end
        if b.over[e]
            b.value[e], b.served[e] = value, served
            out = _mixed(out, filled, _after(b, e), m - filled, F)
            b.held[e] = iszero(filled) ? _FOREVER : 1
            b.state[e] = iszero(filled) ? _after_state(b, e) : :run
            break
        end
        T, seconds = _quantum_ticks(kind, left, slack, F, per_tick)
        if iszero(filled) && T >= m
            n = min(T ÷ m, steps_left)
            out, b.held[e] = value, n
            b.had[e] = true
            p, q = _account(kind, F, nominal_F, n * dt)
            progress, nominal = progress + p, nominal + q
            left, slack = _left_after(kind, left, slack, F, n * m, tick), 0.0
            break
        end
        k = min(T, m - filled)
        k > 0 && (b.had[e] = true)
        out = _mixed(out, filled, value, k, F)
        p, q = _account(kind, F, nominal_F, k * tick)
        progress, nominal = progress + p, nominal + q
        filled += k
        if k == T && filled < m
            slack, left, live = seconds - T * tick, 0.0, false
            served += 1
        else
            left, slack = _left_after(kind, left, slack, F, k, tick), 0.0
            b.held[e] = 1
            break
        end
    end
    if !b.over[e]
        b.value[e], b.kind[e], b.left[e], b.slack[e] = value, kind, left, slack
        b.live[e], b.served[e] = live, served
        b.state[e] = :run
    end
    b.out[e], b.filled[e] = out, m
    b.progress[e], b.nominal_progress[e] = progress, nominal
    return nothing
end

"""
    _next_event(b::_Bound, m::Int, per_tick::Float64) -> Tuple{Int,Int}

Return the *Entry* of `b` written in this call whose next event comes first within the step,
and the tick it comes at: the end of its current *Quantum*, or the start of its next; `(0, m)`
where none comes before the step's end.
"""
function _next_event(b::_Bound, m::Int, per_tick::Float64)
    first_entry, first_at = 0, m
    for e in eachindex(b.held)
        (b.writing[e] && !b.waiting[e] && !b.over[e]) || continue
        at = b.live[e] ? b.filled[e] + first(_ticks(b, e, per_tick)) : b.filled[e]
        if at < first_at
            first_entry, first_at = e, at
        end
    end
    return first_entry, first_at
end

"""
    _quantum_ticks(kind, left::Float64, slack::Float64, F::Float64, per_tick::Float64)
        -> Tuple{Int,Float64}

Return the ticks what is left of a *Quantum*, `left` of `kind`'s unit, still takes at `F`, the
carried rounding `slack` included, and the exact seconds they stand for; `_FOREVER` ticks where
it never ends.
"""
@inline function _quantum_ticks(kind, left::Float64, slack::Float64, F::Float64, per_tick)
    rate = service_rate(kind, F)
    seconds = (left <= 0 ? 0.0 : left / rate) + slack
    x = seconds * per_tick
    return (x >= 2.0^60 ? _FOREVER : max(round(Int, x), 0)), seconds
end

"""
    _left_after(kind, left::Float64, slack::Float64, F::Float64, k::Int, tick::Float64)
        -> Float64

Return what is left of a *Quantum*, `left` of `kind`'s unit, after `k` more ticks at `F`, the
carried rounding `slack` spent first.
"""
@inline function _left_after(kind, left::Float64, slack::Float64, F::Float64, k::Int, tick)
    return left - service_rate(kind, F) * (k * tick - slack)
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
    _mixed(value, filled::Int, x, k::Int, F::Float64) -> value

Return `value`, the step's value over its first `filled` ticks, with `x` held `k` ticks more
mixed in, for the *Entry*'s frequency `F`.
"""
@inline function _mixed(value, filled::Int, x, k::Int, F::Float64)
    k > 0 || return value
    return iszero(filled) ? x : combine_activities((value, x), (filled, k), F)
end

"""
    _ticks(b::_Bound, e::Int, per_tick::Float64) -> Tuple{Int,Float64}

Return the ticks *Entry* `e`'s current *Quantum* still takes at its frequency, and the exact
seconds they stand for.
"""
@inline function _ticks(b::_Bound, e::Int, per_tick::Float64)
    return _quantum_ticks(b.kind[e], b.left[e], b.slack[e], b.frequency[e], per_tick)
end

"""
    _add!(b::_Bound, e::Int, x, k::Int) -> Nothing

Mix the value `x`, held `k` ticks, into *Entry* `e`'s value for the step under way.
"""
@inline function _add!(b::_Bound, e::Int, x, k::Int)
    b.out[e] = _mixed(b.out[e], b.filled[e], x, k, b.frequency[e])
    b.filled[e] += max(k, 0)
    # Time spent in a repetition, running or waiting: after its end, none is.
    (k > 0 && !b.over[e]) && (b.had[e] = true)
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
    _consume!(b::_Bound, e::Int, k::Int, tick::Float64) -> Nothing

Take `k` ticks off what is left of *Entry* `e`'s current *Quantum*, which goes on.
"""
@inline function _consume!(b::_Bound, e::Int, k::Int, tick::Float64)
    b.left[e] = _left_after(b.kind[e], b.left[e], b.slack[e], b.frequency[e], k, tick)
    b.slack[e] = 0.0
    return nothing
end

"""
    _finish!(b::_Bound, e::Int, at::Int, tick::Float64, per_tick::Float64) -> Nothing

Serve the rest of *Entry* `e`'s current *Quantum*, which ends at tick `at`, carry its rounding
into the next, and let go every *Entry* that waited for it alone.
"""
function _finish!(b::_Bound, e::Int, at::Int, tick::Float64, per_tick::Float64)
    T, seconds = _ticks(b, e, per_tick)
    _add!(b, e, b.value[e], at - b.filled[e])
    _serve!(b, e, T * tick)
    b.slack[e] = seconds - T * tick
    b.left[e], b.live[e] = 0.0, false
    b.served[e] += 1
    b.waits.done[e] += 1
    _release!(b, at)
    return nothing
end

"""
    _release!(b::_Bound, at::Int) -> Nothing

Let go, at tick `at`, every *Entry* of `b` written in this call that waits and may now go on:
after a *Quantum*'s end, a sequence's end or a restart, each of which a barrier may wait for.
"""
function _release!(b::_Bound, at::Int)
    for x in eachindex(b.held)
        (b.writing[x] && b.waiting[x] && !b.over[x] && _ready(b, x)) || continue
        _add!(b, x, _idle(b, x), at - b.filled[x])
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
of *Stream* `s` has served `c` *Quanta* in `e`'s repetition, is in a later one, or will not
start again.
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
    _start!(b::_Bound, e::Int) -> Nothing

Start *Entry* `e`'s next *Quantum*, or have it wait: for its `link`ed *Entries* before it is
drawn, then for its barrier; or apply what its *Stream* does at its end where its sequence
has ended.
"""
@inline function _start!(b::_Bound, e::Int)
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
            _end!(b, e)
            return nothing
        end
        value, kind, after = _parts(quantum)
        _log!(b, e, value, kind, after)
        b.value[e], b.kind[e], b.left[e] = value, kind, amount(kind)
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
    _end!(b::_Bound, e::Int) -> Nothing

Apply, at the tick it ends at, what *Entry* `e`'s *Stream* does at its end.
"""
function _end!(b::_Bound, e::Int)
    b.ended[e] += 1
    b.ended_at[e] < 0 && (b.ended_at[e] = b.filled[e])
    policy = b.at_end[b.stream[e]]
    # A repetition that took no time, ending at the tick it started, would end again at once
    # if started again, for ever. As the limit of ever shorter repetitions, it has made every
    # repetition at that instant: it is not started again, and counts as every end.
    if policy === :restart && b.had[e]
        rewind!(b.workload, e)
        b.repetition[e] += 1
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
    # A later repetition, or an end for good, may meet what another Entry waits for.
    b.coupled && _release!(b, b.filled[e])
    return nothing
end

"""
    _restart_together!(b::_Bound, at::Int) -> Nothing

Start the *Entries* of `b`'s `:restart_together` *Streams* again, at tick `at`, once every one
of them has ended and one at least gave something; each holds its idle value until then.
"""
function _restart_together!(b::_Bound, at::Int)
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
        b.writing[e] && _add!(b, e, _idle(b, e), at - b.filled[e])
        rewind!(b.workload, e)
        b.repetition[e] += 1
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
    _fill!(b::_Bound, e::Int, m::Int, steps_left::Int, dt::Float64, tick::Float64,
           per_tick::Float64) -> Nothing

Fill the rest of *Entry* `e`'s step, and set the steps its values hold: whole steps of one
*Quantum* where one covers the step from its start, `1` for a step that mixes several.
"""
function _fill!(b::_Bound, e::Int, m::Int, steps_left::Int, dt::Float64, tick, per_tick)
    rest = m - b.filled[e]
    if b.live[e]
        T, _ = _ticks(b, e, per_tick)
        if iszero(b.filled[e]) && T >= m
            n = min(T ÷ m, steps_left)
            b.out[e], b.held[e] = b.value[e], n
            b.had[e] = true
            _serve!(b, e, n * dt)
            _consume!(b, e, n * m, tick)
        else
            _add!(b, e, b.value[e], rest)
            _serve!(b, e, rest * tick)
            _consume!(b, e, rest, tick)
            b.held[e] = 1
        end
        b.state[e] = :run
    else
        # Ended or waiting: what it holds fills the step. Held for ever where it has ended
        # from the step's start; where it waits, for as long as what it waits for, below.
        whole = iszero(b.filled[e])
        _add!(b, e, b.over[e] ? _after(b, e) : _idle(b, e), rest)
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
    stuck = [e for e in eachindex(b.held) if b.writing[e] && iszero(b.held[e])]
    throw(
        ArgumentError(
            "the Entries $(join(stuck, ", ")) of the Streams " *
            join(unique("`:$(b.streams[b.stream[e]])`" for e in stuck), ", ") *
            " wait for each other, and none can go on",
        ),
    )
    return nothing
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

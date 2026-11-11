# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A sequence that starts again and repeats in far less than a step would be served a great
# many times a step, each repetition costing the same as a long one, and one shorter than
# Float64 can place in the step would never fill it. Such an Entry holds its long-run
# average instead: its Quanta and the idle value of its waits, mixed by their time, with its
# progress and its ends counted by the time that passes.
#
# Its own Quanta, drawn once, give all of that but the time from one repetition to the next,
# which other Entries may stretch: a barrier, `link`, or a restart together. That time is not
# predicted: it is read off the run itself, as the spacing of the Entry's ends in the step it
# is found in, which the manager has just served by its own rules, waits included. Its Quanta
# alone are the floor: below the resolution of an instant in the step, the spacing reads as
# no time, and the waits as none. See `docs/src/workload/structure.md`.

# The ends an Entry makes in one step before its spacing is read as its period. Fifteen
# spacings rather than two let a coupled rhythm that repeats over a few repetitions show in
# the mean, at the cost of serving that many repetitions once each time an average is taken.
const _AVERAGING_ENDS = 16

"""
    _averaging(T::Type, n::Int, threshold::Float64, goal::Int) -> _Averaging{T}

Return the averaging state of a workload of `n` *Entries* writing values of type `T`, none
of them averaged, for a run that averages sequences repeating in less than `threshold` of a
step and waits for `goal` ends of each *Stream*, `0` for none.
"""
function _averaging(::Type{T}, n::Int, threshold::Float64, goal::Int) where {T}
    return _Averaging{T}(
        zeros(Bool, n),
        Vector{T}(undef, n),
        fill(Inf, n),
        zeros(n),
        zeros(n),
        zeros(n),
        zeros(Int, n),
        zeros(n),
        zeros(n),
        zeros(n),
        fill(-1.0, n),
        zeros(Int, n),
        threshold,
        goal,
        0.0,
        0,
    )
end

"""
    _changed(a::_Averaging, e::Int, F::Float64, dt::Float64) -> Bool

Return whether *Entry* `e`'s average was taken at another frequency than `F` or another step
than `dt`, and so no longer stands.
"""
@inline _changed(a::_Averaging, e::Int, F::Float64, dt::Float64) =
    a.frequency[e] != F || a.dt[e] != dt

"""
    _spacing(b::_Bound, e::Int) -> Float64

Return the mean time, in steps, between *Entry* `e`'s ends in the step under way.
"""
@inline function _spacing(b::_Bound, e::Int)
    a = b.averaging
    return (a.last_end[e] - a.first_at[e]) / (b.ended[e] - a.first[e])
end

"""
    _repeats_fast(b::_Bound, e::Int) -> Bool

Return whether *Entry* `e` has ended twice or more in the step under way, will start again,
and its ends come less than the averaging threshold apart.
"""
@inline function _repeats_fast(b::_Bound, e::Int)
    a = b.averaging
    a.first_at[e] >= 0 && b.ended[e] < _FOREVER || return false
    return b.ended[e] > a.first[e] && _spacing(b, e) < a.threshold
end

"""
    _average!(b::_Bound, e::Int) -> Nothing

Have *Entry* `e`, which just ended `_AVERAGING_ENDS` times in the step at a spacing far
shorter than the step, hold its *Long-run average*; where *Entries* may wait for each other, have every other
*Entry* that repeats as fast hold its own with it.
"""
@noinline function _average!(b::_Bound, e::Int)
    # Out of line: reached only where a sequence repeats that fast, and kept out of the
    # stepping it is called from, which runs at every call.
    if !b.coupled
        _enter!(b, e)
        return nothing
    end
    # Taken together: an Entry held to e's pace has ended about as often as e by now, and it
    # would run free if it read e, averaged, as always passed. One that has not
    # repeats more slowly than e, and finds it repetitions ahead.
    for x in eachindex(b.held)
        b.averaging.on[x] || !_repeats_fast(b, x) || _enter!(b, x)
    end
    return nothing
end

"""
    _sequence(b::_Bound, e::Int, dt::Float64) -> NamedTuple

Draw *Entry* `e`'s sequence once from its start, and return `(; span, mean, progress,
nominal_progress)`: the steps of `dt` its *Quanta* take at its frequency, their values mixed
by those times, and the progress and the served time they make, in s. `span` is `Inf`, and
the rest undefined, where the sequence takes the averaging threshold or more, at which the
drawing stops. Note that `e`'s model is left where the drawing stopped.
"""
function _sequence(b::_Bound, e::Int, dt::Float64)
    F, nominal_F = b.frequency[e], b.nominal[e]
    rewind!(b.workload, e)
    span, mean = 0.0, _idle(b, e)
    progress = nominal_progress = 0.0
    while true
        quantum = next_quantum!(b.workload, e)
        isnothing(quantum) && break
        value, kind, _ = _parts(quantum)
        _, _, x = _retimed(kind, amount(kind), 1.0, F, dt)
        # Also where a Quantum is not served at all, at a rate of 0.
        span + x < b.averaging.threshold ||
            return (; span=Inf, mean, progress, nominal_progress)
        mean = _mixed(mean, span, value, x, F)
        p, q = _account(kind, F, nominal_F, x * dt)
        progress, nominal_progress = progress + p, nominal_progress + q
        span += x
    end
    return (; span, mean, progress, nominal_progress)
end

"""
    _enter!(b::_Bound, e::Int) -> Nothing

Have *Entry* `e` hold its *Long-run average* from where its step is filled, at the start
of a repetition, for a sequence that starts again as its own *Quanta* allow where no
*Entry* of its workload waits for another, and otherwise as often as its ends in the step
came, or as its own *Quanta* allow where that is longer; or, where its sequence takes the
averaging threshold or more, or no time at all, leave it to be served from its sequence's
start.
"""
function _enter!(b::_Bound, e::Int)
    a = b.averaging
    dt = a.step
    (; span, mean, progress, nominal_progress) = _sequence(b, e, dt)
    # Where nothing waits, a repetition is its Quanta and nothing else, so their time is its
    # period exactly; the spacing of its ends would carry their rounding, and placing it
    # again at its phase (`_place!`) needs the period its Quanta add up to.
    period = b.coupled ? max(_spacing(b, e), span) : span
    _restart!(b, e)
    0 < period < a.threshold || return nothing
    F = b.frequency[e]
    # What is not its Quanta is its waits, which hold its idle value.
    a.mean[e] = _mixed(mean, span, _idle(b, e), period - span, F)
    a.period[e], a.phase[e], a.due[e] = period, 0.0, 0
    a.progress[e], a.nominal_progress[e] = progress, nominal_progress
    a.frequency[e], a.dt[e] = F, dt
    a.on[e] = true
    a.count += 1
    # It no longer takes part in the stepping: it has ended, as far as the stepping reads it.
    b.over[e] = true
    return nothing
end

"""
    _restart!(b::_Bound, e::Int) -> Nothing

Put *Entry* `e` at the start of its sequence, with no *Quantum* drawn and waiting for nothing.
"""
function _restart!(b::_Bound, e::Int)
    rewind!(b.workload, e)
    b.live[e] = b.waiting[e] = b.had[e] = false
    b.waits.pending[e] = false
    b.waits.done[e] = 0
    b.left[e] = 0.0
    return nothing
end

"""
    _resume!(b::_Bound, e::Int) -> Nothing

Have *Entry* `e`, averaged, be served again, its repetitions and ends counted so far kept.
Where no *Entry* of its workload waits for another, it carries on where its *Long-run
average* has it, inside the *Quantum* its phase falls in, as a run serving every repetition
would; otherwise it starts again from the start of its sequence, and where in its
repetition it was is lost.
"""
@noinline function _resume!(b::_Bound, e::Int)
    a = b.averaging
    a.on[e] = false
    a.count -= 1
    b.repetition[e] = min(b.repetition[e] + a.due[e], _FOREVER - 1)
    b.over[e] = false
    b.coupled ? _restart!(b, e) : _place!(b, e)
    return nothing
end

"""
    _place!(b::_Bound, e::Int) -> Nothing

Put averaged *Entry* `e`, which waits for no other, where its *Long-run average* has it:
its sequence served from the start for its phase of a repetition, timed at the frequency and
step its average was taken at, the *Quantum* that time ends in under way, with what is left
of it counted at that pace, which the next step converts to its own. Where the time ends on
a *Quantum*'s end, no *Quantum* is under way and the next is drawn when it is served.
"""
function _place!(b::_Bound, e::Int)
    a = b.averaging
    F, dt = a.frequency[e], a.dt[e]
    # The period of an Entry that waits for no other is its Quanta's time, added in the order
    # added here, so a phase of 1 lands on the sequence's end and never past it.
    target = a.phase[e] * a.period[e]
    _restart!(b, e)
    at, done = 0.0, 0
    while at < target
        quantum = next_quantum!(b.workload, e)
        isnothing(quantum) && break
        value, kind, _ = _parts(quantum)
        _, pace, x = _retimed(kind, amount(kind), 1.0, F, dt)
        b.value[e], b.kind[e] = value, kind
        if at + x > target
            b.left[e], b.pace[e], b.live[e] = at + x - target, pace, true
            break
        end
        at += x
        done += 1
    end
    b.waits.done[e] = done
    b.had[e] = target > 0
    return nothing
end

"""
    _resume_changed!(b::_Bound, dt::Float64) -> Nothing

Have every averaged *Entry* of `b` be served again where one of those written in this call
is at another frequency or step than its average was taken at: *Entries* that wait for each
other were averaged together, and are averaged together again.
"""
function _resume_changed!(b::_Bound, dt::Float64)
    a = b.averaging
    changed = false
    for e in eachindex(a.on)
        changed |= a.on[e] && iszero(b.held[e]) && _changed(a, e, b.frequency[e], dt)
    end
    changed || return nothing
    for e in eachindex(a.on)
        a.on[e] && _resume!(b, e)
    end
    return nothing
end

"""
    _count_mean!(b::_Bound, e::Int, filled::Float64, n::Int) -> Int

Count what averaged *Entry* `e` makes from `filled`, a fraction of the step under way, to
the end of `n` steps: its repetitions, as ends and in its repetition, and their progress;
and return the steps its average holds: `n`, or fewer where the run waits for a number of
ends and `e` makes the last of them first, the hold then stopping before the step that end
falls in, which is written on its own, the end counted where in the step it falls.
"""
function _count_mean!(b::_Bound, e::Int, filled::Float64, n::Int)
    a = b.averaging
    period, goal = a.period[e], a.goal
    b.repetition[e] = min(b.repetition[e] + a.due[e], _FOREVER - 1)
    counting = b.ended[e] < goal
    deciding = on_boundary = false
    if counting
        at = _snapped(filled + (goal - b.ended[e] - a.phase[e]) * period)
        if at < 1
            n, deciding = 1, true
            b.ended_at[e] < 0 && (b.ended_at[e] = max(at, filled))
        else
            iszero(filled) && (n = min(n, _whole(at)))
            on_boundary = at == n
        end
    end
    repetitions = a.phase[e] + (n - filled) / period
    whole = floor(repetitions)
    count = whole >= _FOREVER ? _FOREVER : Int(whole)
    a.phase[e] = whole >= _FOREVER ? 0.0 : repetitions - whole
    ended = min(b.ended[e] + count, _FOREVER - 1)
    if deciding
        ended = max(ended, goal)
    elseif on_boundary || (counting && ended >= goal)
        # Its end on the boundary the hold stops at belongs to the next step, at its start.
        # Where that end was read on the boundary from just past it, the count still holds
        # the rounding it was moved by, which would put it a sliver into the next step.
        ended, a.phase[e] = goal - 1, 1.0
    end
    b.ended[e] = ended
    # A row of the history names the repetition it starts in: those of whole steps held are
    # counted once the steps are over, those of the rest of a step with the step.
    a.due[e] = iszero(filled) ? count : 0
    iszero(filled) || (b.repetition[e] = min(b.repetition[e] + count, _FOREVER - 1))
    share = (n - filled) / period
    b.progress[e] += a.progress[e] * share
    b.nominal_progress[e] += a.nominal_progress[e] * share
    return n
end

"""
    _fill_mean!(b::_Bound, e::Int, steps_left::Int) -> Nothing

Fill the rest of averaged *Entry* `e`'s step with its *Long-run average*, and set the steps
it holds: `steps_left` from a step's start, `1` for a step it ran part of, or fewer where
the run waits for an end it makes (see `_count_mean!`). Count what that time makes.
"""
function _fill_mean!(b::_Bound, e::Int, steps_left::Int)
    a = b.averaging
    filled = b.filled[e]
    n = _count_mean!(b, e, filled, iszero(filled) ? steps_left : 1)
    b.out[e] = _mixed(b.out[e], filled, a.mean[e], 1.0 - filled, b.frequency[e])
    b.filled[e] = 1.0
    b.held[e] = n
    b.state[e] = :run
    return nothing
end

"""
    _serve_averaged!(b::_Bound, e::Int, steps_left::Int) -> Nothing

Fill averaged *Entry* `e`'s step, from its start, with its *Long-run average*.
"""
@noinline function _serve_averaged!(b::_Bound, e::Int, steps_left::Int)
    b.filled[e] = 0.0
    b.progress[e] = b.nominal_progress[e] = 0.0
    _fill_mean!(b, e, steps_left)
    return nothing
end

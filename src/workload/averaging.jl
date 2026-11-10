# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A sequence that starts again and repeats in far less than a step would be served a great
# many times a step, each repetition costing the same as a long one, and one shorter than
# Float64 can place in the step would never fill it. Such an Entry holds its long-run
# average instead: its Quanta and the idle value of its waits, mixed by their time, with its
# progress and its ends counted by the time that passes. Its own Quanta give all of that but
# the time from one repetition to the next, which other Entries may stretch: a barrier,
# `link`, or a restart together. That time is read off a copy of the workload run ahead, by
# the manager's own stepping, until the ends of its repetitions come evenly or their mean
# spacing settles. See `docs/src/workload/structure.md`.

# Nothing bounds how long Entries that wait for each other take to settle into a rhythm, so
# a copy run ahead does not wait for one: once the mean spacing of an Entry's ends over the
# first half of them agrees with that over all of them to within the snap, the mean is taken
# as it stands. The snap is the accuracy the manager already accepts for a step's value; a
# fixed count of ends would be a second accuracy, chosen by hand.

"""
    _averaging(T::Type, n::Int, probing::Bool, snap::Float64, goal::Int) -> _Averaging{T}

Return the averaging state of a workload of `n` *Entries* writing values of type `T`, none
of them averaged, at the *Quantum boundary snap* `snap`, for a run that waits for `goal`
ends of each *Stream*, `0` for none; for a copy run ahead where `probing`.
"""
function _averaging(::Type{T}, n::Int, probing::Bool, snap::Float64, goal::Int) where {T}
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
        ones(Int, n),
        [Float64[] for _ in 1:n],
        probing,
        snap,
        goal,
        0.0,
        0,
        0,
        0.0,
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
    _average!(b::_Bound, e::Int) -> Nothing

Have *Entry* `e`, whose sequence just started again within the snap of its last end, hold
its *Long-run average*, with every *Entry* of `b` found to repeat as fast with it. Where
none is averaged, its repetitions being stretched past the snap by what it waits for, `e` is
left to make twice as many ends as the last time before it is timed again.
"""
@noinline function _average!(b::_Bound, e::Int)
    # Out of line: reached only where a sequence repeats within the snap, and kept out of
    # the stepping it is called from, which runs at every call.
    a = b.averaging
    if a.skip[e] > 0
        a.skip[e] -= 1
        return nothing
    end
    dt, threshold = a.step, max(a.snap, 4 * eps())
    averaged = if b.coupled
        _average_coupled!(b, e, dt, threshold)
    else
        # Alone, it repeats as often as its own Quanta let it. The rest of its step, which
        # its serving fills with the average, is counted once the step is served.
        entered = _enter!(b, e, 0.0, dt, threshold)
        if entered
            a.from[e] = b.filled[e]
            a.entered += 1
        end
        entered
    end
    if averaged
        a.backoff[e] = 1
    else
        a.skip[e] = a.backoff[e]
        a.backoff[e] = min(2 * a.backoff[e], _FOREVER)
    end
    return nothing
end

"""
    _sequence(b::_Bound, e::Int, dt::Float64, threshold::Float64) -> NamedTuple

Draw *Entry* `e`'s sequence once from its start, and return `(; span, mean, progress,
nominal_progress)`: the steps of `dt` its *Quanta* take at its frequency, their values mixed
by those times, and the progress and the served time they make, in s. `span` is `Inf`, and
the rest undefined, where the sequence takes `threshold` steps or more, at which the drawing
stops. Note that `e`'s model is left where the drawing stopped.
"""
function _sequence(b::_Bound, e::Int, dt::Float64, threshold::Float64)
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
        span + x < threshold || return (; span=Inf, mean, progress, nominal_progress)
        mean = _mixed(mean, span, value, x, F)
        p, q = _account(kind, F, nominal_F, x * dt)
        progress, nominal_progress = progress + p, nominal_progress + q
        span += x
    end
    return (; span, mean, progress, nominal_progress)
end

"""
    _enter!(b::_Bound, e::Int, period::Float64, dt::Float64, threshold::Float64) -> Bool

Have *Entry* `e` hold its *Long-run average* from where its step is filled, for a sequence
that starts again every `period` steps, or as often as its own *Quanta* allow where that is
longer, and return `true`. Where that is `threshold` steps or more, or no time at all,
return `false` and leave `e` to be served, from its sequence's start.
"""
function _enter!(b::_Bound, e::Int, period::Float64, dt::Float64, threshold::Float64)
    a = b.averaging
    (; span, mean, progress, nominal_progress) = _sequence(b, e, dt, threshold)
    period = max(period, span)
    if !(0 < period < threshold)
        _restart!(b, e)
        return false
    end
    F = b.frequency[e]
    # What is not its Quanta is its waits, which hold its idle value.
    a.mean[e] = _mixed(mean, span, _idle(b, e), period - span, F)
    a.period[e], a.phase[e], a.due[e] = period, 0.0, 0
    a.progress[e], a.nominal_progress[e] = progress, nominal_progress
    a.frequency[e], a.dt[e] = F, dt
    a.on[e] = true
    a.count += 1
    # It no longer takes part in the stepping: it has ended, as far as the stepping reads
    # it.
    _restart!(b, e)
    b.over[e] = true
    return true
end

"""
    _restart!(b::_Bound, e::Int) -> Nothing

Put *Entry* `e` at the start of its sequence, with no *Quantum* drawn, waiting for nothing
and carrying nothing.
"""
function _restart!(b::_Bound, e::Int)
    rewind!(b.workload, e)
    b.live[e] = b.waiting[e] = b.had[e] = false
    b.waits.pending[e] = false
    b.waits.done[e] = 0
    b.left[e] = b.carry[e] = 0.0
    return nothing
end

"""
    _resume!(b::_Bound, e::Int) -> Nothing

Have *Entry* `e`, averaged, be served again, from the start of its sequence: where in its
repetition it was is lost, its repetitions and ends counted so far are kept.
"""
function _resume!(b::_Bound, e::Int)
    a = b.averaging
    a.on[e] = false
    a.count -= 1
    b.repetition[e] = min(b.repetition[e] + a.due[e], _FOREVER - 1)
    b.over[e] = false
    _restart!(b, e)
    return nothing
end

"""
    _resume_changed!(b::_Bound, dt::Float64) -> Nothing

Have every averaged *Entry* of `b` be served again where one of those written in this call
is at another frequency or step than its average was taken at: *Entries* that wait for each
other were timed together, and are timed together again.
"""
function _resume_changed!(b::_Bound, dt::Float64)
    a = b.averaging
    a.probing && return nothing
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
falls in, which is written on its own, the end counted where in the step it falls. A copy
run ahead counts nothing.
"""
function _count_mean!(b::_Bound, e::Int, filled::Float64, n::Int)
    a = b.averaging
    # A copy run ahead only needs the others to find it averaged.
    a.probing && return n
    period, goal = a.period[e], a.goal
    b.repetition[e] = min(b.repetition[e] + a.due[e], _FOREVER - 1)
    counting = b.ended[e] < goal
    deciding = false
    if counting
        at = _snapped(filled + (goal - b.ended[e] - a.phase[e]) * period, a.snap)
        if at < 1
            n, deciding = 1, true
            b.ended_at[e] < 0 && (b.ended_at[e] = max(at, filled))
        elseif iszero(filled)
            n = min(n, _whole(at))
        end
    end
    repetitions = a.phase[e] + (n - filled) / period
    whole = floor(repetitions)
    count = whole >= _FOREVER ? _FOREVER : Int(whole)
    a.phase[e] = whole >= _FOREVER ? 0.0 : repetitions - whole
    ended = min(b.ended[e] + count, _FOREVER - 1)
    if deciding
        ended = max(ended, goal)
    elseif counting && ended >= goal
        # Its end on the boundary the hold stops at belongs to the next step, at its start.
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
    _settle_entered!(b::_Bound) -> Nothing

Count what each *Entry* of `b` that waits for no other, and began to hold its average in the
step just served, makes in the rest of that step, whose value its serving already filled.
"""
@noinline function _settle_entered!(b::_Bound)
    a = b.averaging
    for e in eachindex(a.from)
        from = a.from[e]
        from < 0 && continue
        _count_mean!(b, e, from, 1)
        a.from[e] = -1.0
    end
    a.entered = 0
    return nothing
end

"""
    _serve_with_averages!(b::_Bound, steps_left::Int, dt::Float64, snap::Float64) -> Nothing

Serve each *Entry* of `b`, which wait for no other, whose values have run out: those holding
their *Long-run average* by it, the others *Quantum* by *Quantum*.
"""
@noinline function _serve_with_averages!(
    b::_Bound, steps_left::Int, dt::Float64, snap::Float64
)
    # Out of line, and taken only while some Entry holds its average, so that the loop of a
    # workload that averages nothing stays as it is.
    on = b.averaging.on
    for e in eachindex(b.held)
        b.writing[e] || continue
        if on[e]
            _serve_averaged!(b, e, steps_left, dt, snap)
        else
            _serve_alone!(b, e, steps_left, dt, snap)
        end
    end
    return nothing
end

"""
    _serve_averaged!(b::_Bound, e::Int, steps_left::Int, dt::Float64, snap::Float64)
        -> Nothing

Fill averaged *Entry* `e`'s step, from its start, with its *Long-run average*; or, where its
frequency or `dt` is no longer that of its average, serve it again from the start of its
sequence.
"""
function _serve_averaged!(b::_Bound, e::Int, steps_left::Int, dt::Float64, snap::Float64)
    if _changed(b.averaging, e, b.frequency[e], dt)
        _resume!(b, e)
        _serve_alone!(b, e, steps_left, dt, snap)
        return nothing
    end
    b.filled[e] = 0.0
    b.progress[e] = b.nominal_progress[e] = 0.0
    _fill_mean!(b, e, steps_left)
    return nothing
end

"""
    _average_coupled!(b::_Bound, e::Int, dt::Float64, threshold::Float64) -> Bool

Time the repetitions of `b`'s *Entries*, which may wait for each other, on a copy run ahead
from where they stand, and have each one that starts again in less than `threshold` steps
hold its *Long-run average*. Return whether *Entry* `e`, whose repetition prompted it, is
one.

# Errors

Throws `ArgumentError` where the copy's *Entries* come to wait for each other with none able
to go on, naming them, as the run itself would on reaching that point.
"""
function _average_coupled!(b::_Bound, e::Int, dt::Float64, threshold::Float64)
    probe = _snapshot(b)
    # The copy's step is the time `e`'s own Quanta take, so that its repetitions are neither
    # lost in a step nor a great many steps apart, however short they are.
    span = _sequence(probe, e, dt, threshold).span
    rewind!(probe.workload, e)
    0 < span < threshold || return false
    _run_ahead!(probe, e, dt * span, threshold / span)
    averaged = false
    for x in eachindex(b.held)
        period = probe.averaging.period[x] * span
        (!b.averaging.on[x] && period < threshold) || continue
        entered = _enter!(b, x, period, dt, threshold)
        averaged |= entered && x == e
    end
    return averaged
end

"""
    _snapshot(b::_Bound) -> _Bound

Return a copy of `b` to run ahead of it: its model and the state of its *Entries* copied
where they stand, every *Entry* due to be written, recording no history and no *Quanta*, and
averaging nothing itself. What never changes in a run is shared with `b`.
"""
function _snapshot(b::_Bound{W,T,R,B}) where {W,T,R,B}
    n = length(b.held)
    averaging = _averaging(T, n, true, b.averaging.snap, 0)
    copyto!(averaging.on, b.averaging.on)
    copyto!(averaging.mean, b.averaging.mean)
    averaging.count = b.averaging.count
    return _Bound(
        deepcopy(b.workload),
        b.streams,
        b.stream,
        b.clock,
        b.nominal,
        b.at_end,
        b.idle,
        deepcopy(b.waits),
        b.coupled,
        copy(b.out),
        zeros(Int, n),
        copy(b.fresh),
        copy(b.writing),
        copy(b.ended),
        copy(b.repetition),
        copy(b.frequency),
        copy(b.value),
        copy(b.kind),
        copy(b.left),
        copy(b.live),
        copy(b.over),
        copy(b.had),
        copy(b.waiting),
        copy(b.served),
        copy(b.pace),
        copy(b.carry),
        copy(b.filled),
        copy(b.ended_at),
        copy(b.progress),
        copy(b.nominal_progress),
        copy(b.state),
        zeros(Int, n),
        b.report,
        b.routes,
        b.history,
        _Given{T,R,B}(false, [T[] for _ in 1:n], [R[] for _ in 1:n], [B[] for _ in 1:n]),
        averaging,
    )
end

"""
    _run_ahead!(probe::_Bound, e::Int, dt::Float64, horizon::Float64) -> Nothing

Run `probe`, a copy made by `_snapshot`, ahead in steps of `dt`, and set, in its averaging
state, the long-run time from one repetition to the next of each *Entry* whose ends come
evenly or whose mean spacing has settled (see `_spacing`), in those steps; `Inf` for every
other.

The run goes on until the spacing of *Entry* `e`'s ends is found, and as long again, for the
*Entries* that repeat with it. It stops with every time `Inf` where `e` goes `horizon` steps
without ending. *Entries* that start again together, and the `link`ed *Entries* of a
*Stream*, repeat as one, and are given the longest time found among them.
"""
function _run_ahead!(probe::_Bound, e::Int, dt::Float64, horizon::Float64)
    a = probe.averaging
    n = length(probe.held)
    tolerance = max(a.snap, 4 * eps())
    # No hold of the copy is longer than the time `e` is given to end again.
    reach = horizon >= _FOREVER - 1 ? _FOREVER - 1 : max(1, ceil(Int, horizon))
    # `e` has just ended: its ends are timed from here.
    push!(a.ends[e], 0.0)
    clock, stop, found = 0.0, Inf, false
    while clock < stop
        a.clock = clock
        # Called so that the compiler does not see the stepping call itself through here:
        # where it does, it gives up inlining the stepping into `next_input!`, which cost
        # every call about a thousand instructions more on the nominal chip, measured.
        invokelatest(_step!, probe, probe.averaging.snap, reach, dt)
        k = minimum(probe.held)
        # Nothing of the copy will happen any more.
        k >= _FOREVER && break
        probe.held .-= k
        clock += k
        found && continue
        ends = a.ends[e]
        period = _spacing(ends, n, tolerance)
        if !isnan(period)
            a.period[e] = period
            found, stop = true, 2 * clock
        elseif clock - last(ends) >= horizon
            break
        end
    end
    found || return nothing
    for x in eachindex(probe.held)
        x == e && continue
        period = _spacing(a.ends[x], n, tolerance)
        isnan(period) || (a.period[x] = period)
    end
    _repeat_as_one!(probe)
    return nothing
end

"""
    _spacing(ends::Vector{Float64}, n::Int, tolerance::Float64) -> Float64

Return the long-run time between the instants `ends`: their spacing once they come evenly
(see `_even_spacing`), or else their mean spacing once it has settled, the mean over the
first half of them within `tolerance` of the mean over all, relative, after two rhythms of
`n` at least; `NaN` where neither holds yet.
"""
function _spacing(ends::Vector{Float64}, n::Int, tolerance::Float64)
    period = _even_spacing(ends, n)
    isnan(period) || return period
    m = length(ends) - 1
    m >= 2 * (n + 1) || return NaN
    whole = (ends[m + 1] - ends[1]) / m
    half = (ends[m ÷ 2 + 1] - ends[1]) / (m ÷ 2)
    return abs(whole - half) <= tolerance * whole ? whole : NaN
end

"""
    _even_spacing(ends::Vector{Float64}, n::Int) -> Float64

Return the mean time between the instants `ends` once they come evenly, or `NaN` where they
do not yet: where the times between them repeat with a period of `n` at most, over the last
`n + 1` of them and over two periods at least, to within the square root of the machine
precision, as `isapprox` reads two numbers as equal.
"""
function _even_spacing(ends::Vector{Float64}, n::Int)
    m = length(ends) - 1
    for p in 1:min(m ÷ 2, n)
        span = max(p, n + 1)
        m >= span + p || continue
        even = true
        for i in (m - span + 1):m
            even &= isapprox(ends[i + 1] - ends[i], ends[i + 1 - p] - ends[i - p])
        end
        even && return (ends[m + 1] - ends[m + 1 - p]) / p
    end
    return NaN
end

"""
    _repeat_as_one!(probe::_Bound) -> Nothing

Give the *Entries* of `probe` that repeat as one the longest time from one repetition to the
next found among them: those of its `:restart_together` *Streams*, and the `link`ed
*Entries* of each *Stream*.
"""
function _repeat_as_one!(probe::_Bound)
    period = probe.averaging.period
    together = 0.0
    for e in eachindex(period)
        probe.at_end[probe.stream[e]] === :restart_together || continue
        isfinite(period[e]) && (together = max(together, period[e]))
    end
    for e in eachindex(period)
        together > 0 && probe.at_end[probe.stream[e]] === :restart_together || continue
        period[e] = together
    end
    for linked in probe.waits.linked
        longest = 0.0
        for e in linked
            isfinite(period[e]) && (longest = max(longest, period[e]))
        end
        longest > 0 || continue
        for e in linked
            period[e] = longest
        end
    end
    return nothing
end

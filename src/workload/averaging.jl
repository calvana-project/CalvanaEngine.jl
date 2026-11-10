# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A sequence that starts again and repeats in far less than a step would be served a great
# many times a step, each repetition costing the same as a long one, and one shorter than
# Float64 can place in the step would never fill it. Such an Entry holds its long-run
# average instead: its Quanta and the idle value of its waits, mixed by their time, with its
# progress and its ends counted by the time that passes. Its own Quanta give all of that but
# the time from one repetition to the next, which other Entries may stretch: a barrier,
# `link`, or a restart together. That time is computed from the lengths of their Quanta, by
# stepping their repetitions on those numbers by the rules the manager waits by, until the
# ends of each come evenly or their mean spacing settles. Nothing is run and no model is
# copied: each sequence is drawn once, as its average needs anyway. See
# `docs/src/workload/structure.md`.

# Nothing bounds how long Entries that wait for each other take to settle into a rhythm, so
# the stepping does not wait for one: once the mean spacing of an Entry's ends over the first
# half of them agrees with that over all of them to within the snap, the mean is taken as it
# stands. The snap is the accuracy the manager already accepts for a step's value; a fixed
# count of ends would be a second accuracy, chosen by hand.

"""
    _averaging(T::Type, n::Int, snap::Float64, goal::Int) -> _Averaging{T}

Return the averaging state of a workload of `n` *Entries* writing values of type `T`, none
of them averaged, at the *Quantum boundary snap* `snap`, for a run that waits for `goal`
ends of each *Stream*, `0` for none.
"""
function _averaging(::Type{T}, n::Int, snap::Float64, goal::Int) where {T}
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
        zeros(Bool, n),
        zeros(Int, n),
        ones(Int, n),
        snap,
        goal,
        0.0,
        0,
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

Time the repetitions of the *Entries* of `b` that repeated within the snap in this call, and
of those holding their average already, which may wait for each other, from the lengths of
their *Quanta* (see `_periods`), and have each one that starts again in less than
`threshold` steps hold its *Long-run average*. Return
whether *Entry* `e`, whose repetition prompted it, is one. Each *Entry* timed and not averaged
is put back at the start of its sequence, its sequence having been drawn through.

# Errors

Throws `ArgumentError` where those *Entries* wait for each other with none able to go on,
naming them, as the run would on reaching that point.
"""
function _average_coupled!(b::_Bound, e::Int, dt::Float64, threshold::Float64)
    a = b.averaging
    # Allocates, where a sequence repeats within the snap: once, until a pace changes.
    # The averaged Entries are timed again with them: one that waits for an averaged Entry
    # may be held to its pace, which reading it as passed would miss.
    timed = [x for x in eachindex(b.held) if (a.short[x] && b.ended_at[x] >= 0) || a.on[x]]
    drawn = [_drawn(b, x, dt, threshold) for x in timed]
    periods = _periods(b, timed, drawn)
    averaged = false
    for (x, period) in zip(timed, periods)
        a.on[x] && _resume!(b, x)
        entered = period < threshold && _enter!(b, x, period, dt, threshold)
        entered || _restart!(b, x)
        averaged |= entered && x == e
    end
    return averaged
end

"""
    _drawn(b::_Bound, e::Int, dt::Float64, threshold::Float64) -> NamedTuple

Draw *Entry* `e`'s sequence once from its start, and return `(; steps, after)`: the steps of
`dt` each of its *Quanta* takes at its frequency, `Inf` for one not served, and the barrier
each waits for. A sequence of `threshold` steps or more is returned as one *Quantum* of
`Inf` steps, which waits for nothing. Note that `e`'s model is left where the drawing stopped.
"""
function _drawn(b::_Bound, e::Int, dt::Float64, threshold::Float64)
    F = b.frequency[e]
    rewind!(b.workload, e)
    # Barriers of several shapes are read once each, when the repetitions are stepped.
    steps, after, span = Float64[], Any[], 0.0
    while true
        quantum = next_quantum!(b.workload, e)
        isnothing(quantum) && break
        _, kind, waits = _parts(quantum)
        _, _, x = _retimed(kind, amount(kind), 1.0, F, dt)
        span += x
        # A sequence as long as that repeats too rarely to be averaged, and stretches what
        # waits for it as much: its length past that is not needed.
        span < threshold || return (; steps=[Inf], after=Any[()])
        push!(steps, x)
        push!(after, waits)
    end
    return (; steps, after)
end

"""
    _periods(b::_Bound, timed::Vector{Int}, drawn::Vector) -> Vector{Float64}

Return the long-run time from one repetition to the next, in steps, of each *Entry* of
`timed`, whose *Quanta* `drawn` gives, by stepping their repetitions on those lengths alone,
by the rules the manager waits by: a *Quantum* starts once the one before it has ended, its
`link`ed *Entries* have served the *Quanta* before it, and its barrier holds, all of an
`AllOf` or a `Tuple`, the first of an `AnyOf`; a `:restart_together` *Entry* starts again
once every such *Entry* has ended. An *Entry* not in `timed` that one waits for has passed
where it will not start again, and is never reached otherwise. A time is
taken once the spacing of the *Entry*'s ends comes evenly or settles (see `_spacing`); `Inf`
where its ends stop coming.

# Errors

Throws `ArgumentError` where *Entries* of `timed` wait for each other, within a
repetition, with none able to go on, naming them.
"""
function _periods(b::_Bound, timed::Vector{Int}, drawn::Vector)
    a, n = b.averaging, length(timed)
    slot = zeros(Int, length(b.held))
    for (i, x) in enumerate(timed)
        slot[x] = i
    end
    tolerance = max(a.snap, 4 * eps())
    starts = zeros(n)                                  # this repetition's start, per Entry
    ends = [Float64[] for _ in 1:n]                    # every repetition's end, per Entry
    finish = [fill(NaN, length(d.steps)) for d in drawn]
    before = [fill(-Inf, length(d.steps)) for d in drawn]  # the last repetition's ends
    periods = fill(NaN, n)
    while any(isnan, periods)
        # Every Quantum of this repetition, in the order its conditions are met.
        for f in finish
            fill!(f, NaN)
        end
        pending = sum(length, finish)
        while pending > 0
            progressed = false
            for i in 1:n
                for j in eachindex(finish[i])
                    isnan(finish[i][j]) || continue
                    (j == 1 || !isnan(finish[i][j - 1])) || break
                    start = _ready(b, timed, slot, i, j, starts, finish, before, drawn)
                    isnan(start) && break
                    finish[i][j] = start + drawn[i].steps[j]
                    pending -= 1
                    progressed = true
                end
            end
            progressed && continue
            stuck = [timed[i] for i in 1:n if any(isnan, finish[i])]
            _deadlock(b, stuck)
        end
        for i in 1:n
            isnan(periods[i]) || continue
            last = isempty(finish[i]) ? starts[i] : finish[i][end]
            push!(ends[i], last)
            # Its ends stop coming where it waits for what is never reached.
            periods[i] = isfinite(last) ? _spacing(ends[i], n, tolerance) : Inf
        end
        # The next repetition starts where each Entry's sequence ended, or, under
        # `:restart_together`, where the last of them ended.
        together = -Inf
        for i in 1:n
            x = timed[i]
            b.at_end[b.stream[x]] === :restart_together || continue
            together = max(together, isempty(finish[i]) ? starts[i] : finish[i][end])
        end
        _together_timed(b, slot) || (together = Inf)
        for i in 1:n
            x = timed[i]
            last = isempty(finish[i]) ? starts[i] : finish[i][end]
            starts[i] = b.at_end[b.stream[x]] === :restart_together ? together : last
            copyto!(before[i], finish[i])
        end
    end
    return periods
end

"""
    _together_timed(b::_Bound, slot::Vector{Int}) -> Bool

Return whether every `:restart_together` *Entry* of `b` is timed, `slot` giving each timed
*Entry*'s place, `0` for none: a group that restarts together with one not timed waits for it.
"""
function _together_timed(b::_Bound, slot::Vector{Int})
    for x in eachindex(slot)
        b.at_end[b.stream[x]] === :restart_together && iszero(slot[x]) && return false
    end
    return true
end

"""
    _ready(b::_Bound, timed, slot, i, j, starts, finish, before, drawn) -> Float64

Return when the `j`-th *Quantum* of the `i`-th timed *Entry* can start in the repetition
being stepped: the latest of its own last end, its `link`ed *Entries* having served the
*Quanta* before it, and its barrier; `NaN` where one of those is not known yet.
"""
function _ready(b::_Bound, timed, slot, i, j, starts, finish, before, drawn)
    x = timed[i]
    at = j == 1 ? starts[i] : finish[i][j - 1]
    for p in b.waits.linked[b.stream[x]]
        p == x && continue
        k = slot[p]
        iszero(k) && return Inf
        # The Quantum before, in this repetition or at the end of the last.
        t = j == 1 ? (isempty(before[k]) ? starts[k] : before[k][end]) : finish[k][j - 1]
        at = max(at, t)
    end
    t = _awaited_time(b, slot, drawn[i].after[j], starts, finish)
    return isnan(t) ? NaN : max(at, t)
end

"""
    _awaited_time(b::_Bound, slot, condition, starts, finish) -> Float64

Return when `condition`, a barrier, holds in the repetition being stepped: the latest of a
`Tuple`'s or an [`AllOf`](@ref)'s conditions, the earliest of an [`AnyOf`](@ref)'s, and for
`s => c` the latest time an *Entry* of *Stream* `s` serves its `c`-th *Quantum*; `-Inf` for
one that has passed for good, `Inf` for one never reached, `NaN` where not known yet.
"""
_awaited_time(b::_Bound, slot, ::Tuple{}, starts, finish) = -Inf
function _awaited_time(b::_Bound, slot, conditions::Tuple, starts, finish)
    first_time = _awaited_time(b, slot, first(conditions), starts, finish)
    rest = _awaited_time(b, slot, Base.tail(conditions), starts, finish)
    return (isnan(first_time) || isnan(rest)) ? NaN : max(first_time, rest)
end
function _awaited_time(b::_Bound, slot, condition::AllOf, starts, finish)
    return _awaited_time(b, slot, condition.conditions, starts, finish)
end
function _awaited_time(b::_Bound, slot, condition::AnyOf, starts, finish)
    t = Inf
    for c in condition.conditions
        u = _awaited_time(b, slot, c, starts, finish)
        isnan(u) && return NaN
        t = min(t, u)
    end
    return t
end
function _awaited_time(b::_Bound, slot, (s, c)::Pair{Int,Int}, starts, finish)
    t = -Inf
    for m in b.waits.members[s]
        k = slot[m]
        if iszero(k)
            # Not timed: ended for good, it has done all it ever will; still running, it
            # repeats too rarely to be averaged, and holds back what waits for it.
            b.ended[m] >= _FOREVER && continue
            return Inf
        end
        u = if iszero(c)
            starts[k]
        elseif c <= length(finish[k])
            finish[k][c]
        else
            # It never serves that many in a repetition: it passes once it goes on to the next.
            isempty(finish[k]) ? starts[k] : finish[k][end]
        end
        isnan(u) && return NaN
        t = max(t, u)
    end
    return t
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

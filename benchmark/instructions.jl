# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Counts the cycles and the instructions each case of the benchmark suite executes, and the
# bytes it allocates. A change is judged by its cycles: they hold what the instruction count
# cannot see, a load that waits on memory or a vector unit doing several operations at once.
# A sum read through shuffled indices executes the same instructions as one read in order and
# takes four and a half times the cycles. The instructions say whether the work changed, and
# their ratio to the cycles how well the processor ran it.
#
# Both are read in one counter group, so neither is an estimate: the processor has enough
# counters for the pair, and multiplexes only past them. Measured on the laptop the engine is
# built on, the instructions repeat exactly and the cycles within 2 %, where a time varies by
# 15 to 35 % with the clock. Cycles count at the core's own clock, so a change of frequency
# moves a time and leaves the cycles of a call that does not wait on memory as they were.
# Another process on the same core or cache adds cycles: count with no other Julia running.
#
# Every thread's counts are summed, so work handed to BLAS's threads, or Julia's, is counted.
#
# Where cycles and instructions move in opposite directions, run it again with `--explain`,
# which adds the counters that say why (L1 loads and misses, cache misses, branch misses,
# front-end stalls), read in a second group of their own.
#
# A count compares only with another taken on the same processor and the same Julia, since
# both change the machine code. It needs the processor's counters, which Linux exposes through
# perf and most virtual machines do not, so this runs by hand, not in CI:
#
#     julia --project=benchmark benchmark/instructions.jl [--explain] [group ...]
#
# Given group names (`power`, `simulation`, …), only those groups' cases are counted.
#
# Run it once on each version, checking the other version out between the two runs. On a
# version older than this file, copy it and `benchmarks.jl` in first.

using LinuxPerf

include(joinpath(@__DIR__, "benchmarks.jl"))

const COUNTED = "(cpu-cycles:u,instructions:u)"
const EXPLAINING = "(L1-dcache-loads:u,L1-dcache-load-misses:u,cache-misses:u,branch-misses:u,stalled-cycles-frontend:u)"

"""
    _per_call(stats, k, n) -> Float64

Event `k` of the one group in `stats`, summed over every thread that ran, divided by `n`.
Throws `ErrorException` where the processor multiplexed the event, since its count would be an
estimate.
"""
function _per_call(stats, k, n)
    total = 0.0
    for thread in stats.threads
        counter = thread.groups[1][k]
        counter.running == 0 && continue
        counter.running == counter.enabled || error(
            "the counter $(counter.event) was multiplexed; count fewer events at once"
        )
        total += counter.value
    end
    return total / n
end

"""
    counts(call, events, k, n=1) -> NTuple{k,Float64}

The `k` events of the group `events` that `call()` causes in user space, a call, every thread
summed, over a loop of `n` calls, after one warm-up call, with garbage collection paused.
"""
function counts(call, events, k, n=1)
    call()
    GC.gc()
    # A collection during the call would add its own work, at a point that varies between
    # runs.
    GC.enable(false)
    try
        stats = @pstats events for _ in 1:n
            call()
        end
        return ntuple(i -> _per_call(stats, i, n), k)
    finally
        GC.enable(true)
    end
end

"""
    allocations(call) -> Int

The bytes `call()` allocates, after one warm-up call.
"""
allocations(call) = (call(); @allocated call())

const EXPLAIN = "--explain" in ARGS
const GROUPS = filter(!startswith("--"), ARGS)

println(
    rpad("case", 54),
    lpad("cycles", 14),
    lpad("instructions", 14),
    lpad("IPC", 6),
    lpad("allocated", 12),
    if EXPLAIN
        join(
            lpad.(["L1 loads", "L1 misses", "cache miss", "branch miss", "fe stalls"], 13)
        )
    else
        ""
    end,
)
# A call of under a million instructions is counted over 10⁴ calls, per call: a stochastic
# call's work depends on its draw, so one call is not typical, and the counter adds a few
# instructions to every count.
#
# The least of three counts, taken in a loop rather than by `minimum` over a generator: on
# Julia 1.12 a fold over a generator around a first call can leave the calls below it
# unspecialised and allocating, and the count would then measure that state. The bytes a
# call allocates are printed beside its count, so that such a state shows. The line this
# replaces, to bring back once Julia no longer does this:
#
#     least = minimum(instructions(call, n) for _ in 1:3)
for (; group, name, call) in CASES
    isempty(GROUPS) || group in GROUPS || continue
    n = last(counts(call, COUNTED, 2)) < 1e6 ? 10_000 : 1
    cycles, instructions = Inf, Inf
    for _ in 1:3
        c, i = counts(call, COUNTED, 2, n)
        cycles, instructions = min(cycles, c), min(instructions, i)
    end
    explained = EXPLAIN ? counts(call, EXPLAINING, 5, n) : ()
    println(
        rpad("$group  $name", 54),
        lpad(round(Int, cycles), 14),
        lpad(round(Int, instructions), 14),
        lpad(round(instructions / cycles; digits=2), 6),
        lpad("$(allocations(call)) B", 12),
        join(lpad.(round.(Int, explained), 13)),
    )
end

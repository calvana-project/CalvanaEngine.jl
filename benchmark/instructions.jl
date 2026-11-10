# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Counts the instructions each case of the benchmark suite executes. Time varies from run to
# run with the machine's state, by several percent; the instruction count varies by a few
# thousand in hundreds of millions, so two versions compared on one machine differ only where
# the code does more or less work. Extra work that allocates nothing shows here and in no
# allocation count.
#
# A count compares only with another taken on the same processor and the same Julia, since
# both change the machine code. It needs the processor's counters, which Linux exposes through
# perf and most virtual machines do not, so this runs by hand, not in CI:
#
#     julia --project=benchmark benchmark/instructions.jl
#
# Run it once on each version, checking the other version out between the two runs. On a
# version older than this file, copy it and `benchmarks.jl` in first.

using LinuxPerf

include(joinpath(@__DIR__, "benchmarks.jl"))

"""
    instructions(call, n=1) -> Float64

The instructions `call()` executes in user space, a call, over a loop of `n` calls, after one
warm-up call, with garbage collection paused.
"""
function instructions(call, n=1)
    call()
    GC.gc()
    # A collection during the call would add its own instructions, at a point that varies
    # between runs.
    GC.enable(false)
    try
        stats = @pstats "instructions:u" for _ in 1:n
            call()
        end
        return LinuxPerf.scaledcount(stats.threads[1].groups[1][1]) / n
    finally
        GC.enable(true)
    end
end

"""
    allocations(call) -> Int

The bytes `call()` allocates, after one warm-up call.
"""
allocations(call) = (call(); @allocated call())

# A call of under a million instructions is counted over 10⁴ calls, per call: a stochastic
# call's work depends on its draw, so one call is not typical, and the counter adds a few
# instructions to every count. Printed per call, rounded to whole instructions.
#
# The least of three counts, taken in a loop rather than by `minimum` over a generator: on
# Julia 1.12 a fold over a generator around a first call can leave the calls below it
# unspecialised and allocating, and the count would then measure that state. The bytes a
# call allocates are printed beside its count, so that such a state shows. The line this
# replaces, to bring back once Julia no longer does this:
#
#     least = minimum(instructions(call, n) for _ in 1:3)
for (; group, name, call) in CASES
    n = instructions(call) < 1e6 ? 10_000 : 1
    least = Inf
    for _ in 1:3
        least = min(least, instructions(call, n))
    end
    println(
        rpad("$group  $name", 54),
        lpad(round(Int, least), 14),
        lpad("$(allocations(call)) B", 16),
    )
end

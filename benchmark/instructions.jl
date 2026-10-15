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
    instructions(call) -> Int

The instructions `call()` executes in user space, after one warm-up call, with garbage
collection paused.
"""
function instructions(call)
    call()
    GC.gc()
    # A collection during the call would add its own instructions, at a point that varies
    # between runs.
    GC.enable(false)
    try
        stats = @pstats "instructions:u" call()
        return round(Int, LinuxPerf.scaledcount(stats.threads[1].groups[1][1]))
    finally
        GC.enable(true)
    end
end

# In millions, to two decimals: the count varies between runs by under a thousandth of a
# percent, which this hides.
for (; group, name, call) in CASES
    millions = round(minimum(instructions(call) for _ in 1:3) / 1e6; digits=2)
    println(rpad("$group  $name", 54), lpad("$millions M", 14))
end

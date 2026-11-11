# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using ParallelTestRunner

# Every `test_*.jl` under this directory runs, discovered rather than listed: a listing is a
# second place to edit when a file is added, and forgetting it fails silently, since the new
# file simply never runs. The other `.jl` files here, `setup.jl` among them, are not tests.
testsuite = find_tests(@__DIR__)
filter!(((name, _),) -> startswith(basename(name), "test_"), testsuite)

# Each test file runs in a module of its own, on one of several worker processes, slowest
# first by the durations recorded on earlier runs. `setup.jl` is loaded into every file's
# module before the file runs.
const SETUP = joinpath(@__DIR__, "setup.jl")

# The memory one worker is allowed, 1.8 GiB, chosen on 2026-11-11 between two peaks measured
# that day: 1.4 GiB, the largest worker under this runner, and 2.16 GiB, the whole suite run
# in a single process. The default number of workers is the free memory divided by it, and a
# worker that grows past it is replaced, so the division stays true for the whole run.
const WORKER_MEMORY = round(Int, 1.8 * 2^30)

runtests(
    CalvanaEngine,
    ARGS;
    testsuite,
    init_code=:(include($SETUP)),
    memory_per_worker=WORKER_MEMORY,
    max_worker_rss=WORKER_MEMORY,
)

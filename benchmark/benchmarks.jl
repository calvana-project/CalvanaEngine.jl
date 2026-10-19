# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The benchmark suite: what is timed when two versions of the package are compared. Nothing
# here passes or fails; a person reads the times side by side.
#
# Run it on its own:
#
#     julia --project=benchmark -e 'using Pkg; Pkg.develop(path="."); Pkg.instantiate()'
#     julia --project=benchmark -e 'include("benchmark/benchmarks.jl"); display(run(SUITE))'
#
# AirspeedVelocity.jl looks for this file and its `SUITE` by name, runs it on two revisions
# on one machine, and tabulates the times and the memory of each.

using BenchmarkTools
using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, find_adjacency, find_overlap

"""An `n` × `n` grid of unit squares, each its own region, its corner at `offset`."""
function grid(n; offset=0)
    return [
        AARegion(AARect(i + offset, j + offset, i + 1 + offset, j + 1 + offset)) for
        i in 0:(n - 1) for j in 0:(n - 1)
    ]
end

"""`n` × `n` unit squares one apart, so each one's sight crosses gaps."""
sparse(n) = [AARegion(AARect(2i, 2j, 2i + 1, 2j + 1)) for i in 0:(n - 1) for j in 0:(n - 1)]

"""`n` unit squares on a diagonal, none touching, so nothing hides one from another."""
diagonal(n) = [AARegion(AARect(2i, 2i, 2i + 1, 2i + 1)) for i in 0:(n - 1)]

# Each case is a call with its layout built in, made once when this file is loaded, so that
# only the call is measured. `SUITE` times the cases, and `instructions.jl` counts the
# instructions of the same ones.
const CASES = [
    (
        group="find_adjacency",
        name="grid 128², touching",
        call=let regions = grid(128)
            () -> find_adjacency(regions; tolerance=1e-9)
        end,
    ),
    (
        group="find_adjacency",
        name="grid 128², cap 128",
        call=let regions = grid(128)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=128)
        end,
    ),
    (
        group="find_adjacency",
        name="sparse 128², cap 256",
        call=let regions = sparse(128)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=256)
        end,
    ),
    (
        group="find_adjacency",
        name="diagonal 4000, cap 8000",
        call=let regions = diagonal(4000)
            () -> find_adjacency(regions; tolerance=1e-9, max_gap=8000)
        end,
    ),
    (
        group="find_overlap",
        name="grids 128², offset by half a cell",
        call=let lower = grid(128), upper = grid(128; offset=0.5)
            () -> find_overlap(lower, upper; tolerance=1e-9)
        end,
    ),
]

const SUITE = BenchmarkGroup()
for (; group, name, call) in CASES
    haskey(SUITE, group) || (SUITE[group] = BenchmarkGroup())
    SUITE[group][name] = @benchmarkable $call()
end

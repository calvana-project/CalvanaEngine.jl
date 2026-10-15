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

const SUITE = BenchmarkGroup()

# The layouts are built once, outside the timing, by interpolating them with `$`.
SUITE["find_adjacency"] = BenchmarkGroup()
SUITE["find_adjacency"]["grid 128², touching"] = @benchmarkable find_adjacency(
    $(grid(128)); tolerance=1e-9
)
SUITE["find_adjacency"]["grid 128², cap 128"] = @benchmarkable find_adjacency(
    $(grid(128)); tolerance=1e-9, max_gap=128
)
SUITE["find_adjacency"]["sparse 128², cap 256"] = @benchmarkable find_adjacency(
    $(sparse(128)); tolerance=1e-9, max_gap=256
)
SUITE["find_adjacency"]["diagonal 4000, cap 8000"] = @benchmarkable find_adjacency(
    $(diagonal(4000)); tolerance=1e-9, max_gap=8000
)

SUITE["find_overlap"] = BenchmarkGroup()
SUITE["find_overlap"]["grids 128², offset by half a cell"] = @benchmarkable find_overlap(
    $(grid(128)), $(grid(128; offset=0.5)); tolerance=1e-9
)

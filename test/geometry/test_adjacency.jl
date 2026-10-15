# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARect,
    AARegion,
    Coincident,
    Distant,
    Partial,
    Sub,
    Super,
    X_AXIS,
    Y_AXIS,
    find_adjacency,
    find_overlap
using Random
using Test

"""Every facing as a plain tuple, in the order returned, for whole-result assertions."""
_facing_tuples(facings) = [Tuple(facing) for facing in facings]

"""Every overlap as a plain tuple, in the order returned."""
_overlap_tuples(overlaps) = [Tuple(overlap) for overlap in overlaps]

"""
    _cut_square(rng) -> Vector{Vector{NTuple{4,Int}}}

Cut a 64 × 64 square at whole numbers into about 40 rectangles, `(west, south, east, north)`,
and deal them into groups of one to three, a group per region. About a quarter of the groups
are dropped, leaving gaps.
"""
function _cut_square(rng)
    rects = [(0, 0, 64, 64)]
    while length(rects) < 40
        k = rand(rng, eachindex(rects))
        (west, south, east, north) = rects[k]
        if east - west >= 2 && (north - south < 2 || rand(rng, Bool))
            x = rand(rng, (west + 1):(east - 1))
            rects[k] = (west, south, x, north)
            push!(rects, (x, south, east, north))
        elseif north - south >= 2
            y = rand(rng, (south + 1):(north - 1))
            rects[k] = (west, south, east, y)
            push!(rects, (west, y, east, north))
        end
    end
    shuffle!(rng, rects)
    groups = Vector{NTuple{4,Int}}[]
    while !isempty(rects)
        group = [pop!(rects) for _ in 1:min(rand(rng, 1:3), length(rects))]
        rand(rng) < 0.25 || push!(groups, group)
    end
    return groups
end

"""
Whether two results of `find_adjacency` hold the same rows, with `at`, `span` and `gap` equal
to within `tolerance`.
"""
function _same_within(rows, others, tolerance)
    length(rows) == length(others) || return false
    return all(zip(rows, others)) do (row, other)
        return (row.a, row.b, row.axis, row.label) ==
               (other.a, other.b, other.axis, other.label) && all(
            abs(row[field] - other[field]) <= tolerance for field in (:at, :span, :gap)
        )
    end
end

"""An `n` × `n` grid of unit squares, each its own region."""
_grid(n) = [AARegion(AARect(i, j, i + 1, j + 1)) for i in 0:(n - 1) for j in 0:(n - 1)]

"""`n` unit squares on a diagonal, none touching, so nothing hides one from another."""
_diagonal(n) = [AARegion(AARect(2i, 2i, 2i + 1, 2i + 1)) for i in 0:(n - 1)]

"""Allocations `find_adjacency` makes on `regions`, after a warm-up."""
function _allocations(regions; max_gap=0)
    find_adjacency(regions; tolerance=1e-9, max_gap)
    return Base.@allocations find_adjacency(regions; tolerance=1e-9, max_gap)
end

# How many allocations `find_adjacency` made when last measured, on Julia 1.12.7 on
# 2026-10-15. The count is the same on every run and every machine, and with coverage on, so
# the limits allow only a small margin over it. It is tested rather than bytes because it
# counts the objects the code creates, which is what grows when code is written wastefully;
# bytes also grow when more data is kept on purpose. The benchmark suite in `benchmark/`
# reports both. A change that legitimately allocates more fails these tests on purpose:
# measure again, and raise the figure here in the same change.
const _ALLOCATIONS = (
    grid_16=105,            # a 16 × 16 grid
    grid_64=149,            # a 64 × 64 grid
    diagonal_500=52,        # 500 tiles on a diagonal, every tile within the cap
    diagonal_2000=60,       # 2000 tiles on a diagonal
)

"""How far above its measured figure an allocation count may go before a test fails."""
const _ALLOCATION_MARGIN = 0.02

"""Whether `value` is at most `measured` plus the allocation margin."""
_within_margin(value, measured) = value <= measured * (1 + _ALLOCATION_MARGIN)

"""Seconds `find_adjacency` takes on `regions`: the fastest of seven runs, after a warm-up."""
function _seconds(regions; max_gap=0)
    find_adjacency(regions; tolerance=1e-9, max_gap)
    return minimum(@elapsed(find_adjacency(regions; tolerance=1e-9, max_gap)) for _ in 1:7)
end

@testset "adjacency" begin
    tolerance = 1e-9
    facings(regions; max_gap=0) = find_adjacency(regions; tolerance, max_gap)
    overlaps(lower, upper) = find_overlap(lower, upper; tolerance)

    # A die of six regions over a heatsink of four quarters under the ambient: the first two
    # cores, one whole and one cut in four, then a memory stack two units further east.
    die = [
        _box(1, 1, 5, 7),
        _box(6, 1, 8, 4),
        _box(8, 1, 10, 4),
        _box(6, 4, 8, 7),
        _box(8, 4, 10, 7),
        _box(12, 1, 19, 9),
    ]
    sink = [_box(0, 0, 10, 5), _box(10, 0, 20, 5), _box(0, 5, 10, 10), _box(10, 5, 20, 10)]

    @testset "facings" begin
        @testset "a die: gaps, occlusion and the cut core" begin
            # The whole core faces the two western quarters of the cut one across a gap of 1,
            # and the memory stack faces only the eastern quarters: the cut core stands between
            # it and the whole one over the full stretch where the two would face.
            @test _facing_tuples(facings(die; max_gap=2)) == [
                (1, 2, X_AXIS, 5, 3, 1, Super),
                (1, 4, X_AXIS, 5, 3, 1, Super),
                (2, 3, X_AXIS, 8, 3, 0, Coincident),
                (2, 4, Y_AXIS, 4, 2, 0, Coincident),
                (3, 5, Y_AXIS, 4, 2, 0, Coincident),
                (3, 6, X_AXIS, 10, 3, 2, Sub),
                (4, 5, X_AXIS, 8, 3, 0, Coincident),
                (5, 6, X_AXIS, 10, 3, 2, Sub),
            ]
            @test _facing_tuples(facings(sink)) == [
                (1, 2, X_AXIS, 10, 5, 0, Coincident),
                (1, 3, Y_AXIS, 5, 10, 0, Coincident),
                (2, 4, Y_AXIS, 5, 10, 0, Coincident),
                (3, 4, X_AXIS, 10, 5, 0, Coincident),
            ]
        end

        @testset "without a gap allowed, only touching regions face" begin
            @test all(iszero(facing.gap) for facing in facings(die))
            @test length(facings(die)) == 4
        end

        @testset "the label compares the part with both faces" begin
            @test _facing_tuples(facings([_box(0, 0, 1, 1), _box(1, 0, 2, 1)])) ==
                [(1, 2, X_AXIS, 1, 1, 0, Coincident)]
            @test _facing_tuples(facings([_box(0, 0, 2, 1), _box(1, 1, 3, 2)])) ==
                [(1, 2, Y_AXIS, 1, 1, 0, Partial)]
            @test _facing_tuples(facings([_box(0, 0, 1, 2), _box(1, 0.5, 2, 1.5)])) ==
                [(1, 2, X_AXIS, 1, 1, 0, Super)]
            @test _facing_tuples(facings([_box(0, 0.5, 1, 1.5), _box(1, 0, 2, 2)])) ==
                [(1, 2, X_AXIS, 1, 1, 0, Sub)]
        end

        @testset "a gap is crossed only up to max_gap" begin
            pair = [_box(0, 0, 1, 1), _box(1.5, 0, 2.5, 1)]
            @test isempty(facings(pair; max_gap=0.4))
            @test _facing_tuples(facings(pair; max_gap=0.6)) ==
                [(1, 2, X_AXIS, 1, 1, 0.5, Distant)]
            @test _facing_tuples(
                facings([_box(0, 0, 1, 1), _box(101, 0, 102, 1)]; max_gap=Inf)
            ) == [(1, 2, X_AXIS, 1, 1, 100, Distant)]
        end

        @testset "a region between two others hides them from each other" begin
            regions = [_box(0, 0, 1, 10), _box(2, 0, 3, 10), _box(1, 0, 2, 10)]
            @test _facing_tuples(facings(regions; max_gap=2)) == [
                (1, 3, X_AXIS, 1, 10, 0, Coincident), (3, 2, X_AXIS, 2, 10, 0, Coincident)
            ]
        end

        @testset "a partly hiding region leaves one entry per stretch in sight" begin
            regions = [_box(0, 0, 1, 10), _box(2, 0, 3, 10), _box(1, 4, 2, 6)]
            @test _facing_tuples(facings(regions; max_gap=2)) == [
                (1, 2, X_AXIS, 1, 4, 1, Partial),
                (1, 2, X_AXIS, 1, 4, 1, Partial),
                (1, 3, X_AXIS, 1, 2, 0, Super),
                (3, 2, X_AXIS, 2, 2, 0, Sub),
            ]
        end

        @testset "staggered regions each hide a different stretch" begin
            regions = [
                _box(0, 0, 1, 10), _box(1, 0, 2, 4), _box(2, 0, 3, 10), _box(3, 6, 4, 10)
            ]
            @test _facing_tuples(facings(regions; max_gap=5)) == [
                (1, 2, X_AXIS, 1, 4, 0, Super),
                (1, 3, X_AXIS, 1, 6, 1, Partial),
                (2, 3, X_AXIS, 2, 4, 0, Sub),
                (3, 4, X_AXIS, 3, 4, 0, Super),
            ]
        end

        @testset "a layout of eight regions" begin
            regions = [
                _box(0, 0, 3, 5),
                _box(3, 0, 4, 6),
                _box(6, 0, 8, 4),
                _box(8, 1, 9, 11),
                _box(0, 8, 2, 10),
                _box(2, 8, 4, 10),
                _box(1, 10, 4, 12),
                _box(7, 9, 8, 11),
            ]
            @test _facing_tuples(facings(regions; max_gap=3)) == [
                (1, 2, X_AXIS, 3, 5, 0, Sub),
                (1, 5, Y_AXIS, 5, 2, 3, Super),
                (1, 6, Y_AXIS, 5, 1, 3, Partial),
                (2, 3, X_AXIS, 4, 4, 2, Super),
                (2, 6, Y_AXIS, 6, 1, 2, Sub),
                (3, 4, X_AXIS, 8, 3, 0, Partial),
                (5, 6, X_AXIS, 2, 2, 0, Coincident),
                (5, 7, Y_AXIS, 10, 1, 0, Partial),
                (6, 7, Y_AXIS, 10, 2, 0, Sub),
                (6, 8, X_AXIS, 4, 1, 3, Partial),
                (7, 8, X_AXIS, 4, 1, 3, Partial),
                (8, 4, X_AXIS, 8, 2, 0, Sub),
            ]
        end

        @testset "regions meeting at a corner do not face" begin
            @test isempty(facings([_box(0, 0, 1, 1), _box(1, 1, 2, 2)]))
        end

        @testset "a gap within the tolerance is touching" begin
            touching = [_box(0, 0, 1, 1), _box(1 + tolerance / 2, 0, 2, 1)]
            @test _facing_tuples(facings(touching)) == [(1, 2, X_AXIS, 1, 1, 0, Coincident)]
            apart = only(
                facings([_box(0, 0, 1, 1), _box(1 + 2tolerance, 0, 2, 1)]; max_gap=1)
            )
            @test apart.label == Distant
            @test apart.gap ≈ 2tolerance atol = tolerance / 10
        end

        @testset "an L-shaped region does not face its neighbour through its own body" begin
            # Its upper arm faces the neighbour across the empty corner, over the one unit
            # its lower arm does not cover, and the lower arm touches it.
            l_shape = AARegion(AARect(0, 0, 1, 2), AARect(1, 0, 2, 1))
            @test _facing_tuples(facings([l_shape, _box(2, 0, 3, 2)]; max_gap=1)) ==
                [(1, 2, X_AXIS, 1, 1, 1, Sub), (1, 2, X_AXIS, 2, 1, 0, Sub)]
        end

        @testset "a face held as two rectangles faces as one" begin
            # Stored as two strips whose northern edges continue each other; the part they
            # face together covers both faces whole.
            stepped = AARegion(AARect(0, 0, 2, 2), AARect(2, 1, 4, 2))
            @test length(stepped.rects) == 2
            @test _facing_tuples(facings([stepped, _box(0, 2, 4, 3)])) ==
                [(1, 2, Y_AXIS, 2, 4, 0, Coincident)]
        end

        @testset "a region of two separate shapes is blocked by its own nearer shape" begin
            separate = AARegion(AARect(0, 0, 1, 1), AARect(2, 0, 3, 1))
            @test _facing_tuples(facings([separate, _box(4, 0, 5, 1)]; max_gap=5)) ==
                [(1, 2, X_AXIS, 3, 1, 1, Distant)]
        end

        @testset "no regions, or one, face nothing" begin
            @test isempty(facings(AARegion[]))
            @test isempty(facings([_box(0, 0, 1, 1)]))
        end

        @testset "a side that wobbles within the tolerance faces as one straight side" begin
            wobble = tolerance / 10
            straight = facings([_box(0, 0, 34, 17), _box(35, 0, 40, 17)]; max_gap=2)
            @test _facing_tuples(straight) == [(1, 2, X_AXIS, 34, 17, 1, Distant)]
            # The west region's east side, then the east region's west side, drawn at two
            # positions closer together than the tolerance.
            west_wobbles = AARegion([
                AARect(0, 0, 34 - wobble, 5),
                AARect(0, 5, 34, 10),
                AARect(0, 10, 34 - wobble, 17),
            ])
            east_wobbles = AARegion([
                AARect(35 + wobble, 0, 40, 5),
                AARect(35, 5, 40, 10),
                AARect(35 + wobble, 10, 40, 17),
            ])
            for regions in
                ([west_wobbles, _box(35, 0, 40, 17)], [_box(0, 0, 34, 17), east_wobbles])
                @test _same_within(facings(regions; max_gap=2), straight, tolerance)
            end
        end

        # Shrinking each rectangle by less than the tolerance on every side leaves sides that
        # wobble, seams inside a region that open by a sliver, and gaps between regions that
        # count as touching. None of it is visible at the tolerance, so no row may change.
        @testset "shrinking every rectangle by less than the tolerance changes no row" begin
            rng = Xoshiro(20261015)
            shrink() = rand(rng) * tolerance / 4
            failing = Int[]
            for layout in 1:200
                groups = _cut_square(rng)
                exact = [AARegion([AARect(r...) for r in group]) for group in groups]
                shrunk = [
                    AARegion([
                        AARect(w + shrink(), s + shrink(), e - shrink(), n - shrink()) for
                        (w, s, e, n) in group
                    ]) for group in groups
                ]
                max_gap = rand(rng, (0, 1, 3, 100))
                rows = facings(exact; max_gap)
                rows_shrunk = try
                    facings(shrunk; max_gap)
                catch
                    nothing
                end
                rows_shrunk !== nothing && _same_within(rows, rows_shrunk, tolerance) ||
                    push!(failing, layout)
            end
            @test isempty(failing)
        end

        # A rectangle thinner than the tolerance is what the normaliser leaves where two edges
        # of one region differ by less than the tolerance. Its two sides are then closer than
        # the tolerance, and what lies behind it could pass for what lies in front.
        @testset "a rectangle thinner than the tolerance is not faced from behind" begin
            sliver = tolerance / 10
            west = AARegion([AARect(0, 0, 1 - 3sliver, 4), AARect(0, 6, 1 - sliver, 8)])
            east = AARegion([AARect(1 + 3sliver, 0, 2, 4), AARect(1 + sliver, 6, 2, 8)])
            exact = [
                AARegion([AARect(0, 0, 1, 4), AARect(0, 6, 1, 8)]),
                AARegion([AARect(1, 0, 2, 4), AARect(1, 6, 2, 8)]),
            ]
            @test _same_within(facings([west, east]), facings(exact), tolerance)
        end

        @testset "a rectangle thinner than the tolerance does not erase the side behind it" begin
            sliver = tolerance / 10
            comb = AARegion([
                AARect(0, 0, 1 - 3sliver, 2),
                AARect(0, 3, 1 - 2sliver, 5),
                AARect(0, 6, 1 - sliver, 8),
            ])
            exact = AARegion([AARect(0, 0, 1, 2), AARect(0, 3, 1, 5), AARect(0, 6, 1, 8)])
            back = _box(1, 0, 2, 8)
            @test _same_within(facings([comb, back]), facings([exact, back]), tolerance)
        end

        @testset "performance" begin
            # On a grid, each tile's side is looked at by every tile of the next column, but
            # faces only one of them. Allocating for each tile looked at made the count grow as
            # the number of tiles to the power 1.5: 47 times more for 16 times the tiles,
            # against 17 once it allocated only for the tiles in front. Along a diagonal with a
            # cap that reaches every tile, nothing blocks, so every tile is looked at from
            # every other: 16 times the allocations for 4 times the tiles before, about the
            # same number after, since no tile faces another. Since a region's boundary is
            # found in reused vectors, the grid's count barely grows either: 1.4 times for 16
            # times the tiles.
            @testset "allocations grow with the tiles, not with the tiles looked at" begin
                @test _within_margin(
                    _allocations(_grid(64)) / _allocations(_grid(16)),
                    _ALLOCATIONS.grid_64 / _ALLOCATIONS.grid_16,
                )
                @test _within_margin(
                    _allocations(_diagonal(2000); max_gap=10^6) /
                    _allocations(_diagonal(500); max_gap=10^6),
                    _ALLOCATIONS.diagonal_2000 / _ALLOCATIONS.diagonal_500,
                )
            end

            # On the grid: 219.6 allocations per tile while the sweep allocated for every tile
            # it looked at, 63.0 once it did not, and 149 in all once a region's boundary was
            # found in vectors reused from one region to the next, rather than in new ones
            # (16 allocations a region, for each of about four boundaries). On the diagonal:
            # 6,001 per tile, then 54 in all, then 60, the reused vectors costing a few to set
            # up even where no region faces another.
            @testset "allocations stay within their measured figures" begin
                @test _within_margin(_allocations(_grid(64)), _ALLOCATIONS.grid_64)
                @test _within_margin(
                    _allocations(_diagonal(2000); max_gap=10^6), _ALLOCATIONS.diagonal_2000
                )
            end

            # Time is compared as a ratio, which cancels the machine's speed: 122 times longer
            # for 16 times the tiles before, 27 after. Unlike bytes, the ratio is noisy: 23 to
            # 42 over eight runs on one quiet machine, so the limit catches a change in how the
            # cost grows, not a slowdown by some percent; the benchmark suite in `benchmark/`
            # is what shows those. Coverage counters add a cost to every line, which flattens
            # the ratio to 69 before and 38 after, too close to tell apart, so with coverage on
            # (as in CI) the test is skipped and shown as broken.
            @testset "time grows with the tiles, not with the tiles looked at" begin
                if Base.JLOptions().code_coverage == 0
                    @test _seconds(_grid(128)) / _seconds(_grid(32)) < 60
                else
                    @test_skip _seconds(_grid(128)) / _seconds(_grid(32)) < 60
                end
            end
        end
    end

    @testset "overlaps" begin
        @testset "a die over a heatsink, and the heatsink under the ambient" begin
            @test _overlap_tuples(overlaps(die, sink)) == [
                (1, 1, 16),
                (1, 3, 8),
                (2, 1, 6),
                (3, 1, 6),
                (4, 1, 2),
                (4, 3, 4),
                (5, 1, 2),
                (5, 3, 4),
                (6, 2, 28),
                (6, 4, 28),
            ]
            @test _overlap_tuples(overlaps(sink, [_box(0, 0, 20, 10)])) ==
                [(1, 1, 50), (2, 1, 50), (3, 1, 50), (4, 1, 50)]
        end

        @testset "two rectangles in every relative position" begin
            # Several put the upper one's west edge west of the lower one's, and it still
            # reaches across: the cases a scan starting at the lower one's west edge would miss.
            cases = [
                ((1, 1, 3, 3), (0, 2, 2, 4)),
                ((1, 1, 3, 3), (0, 0, 2, 4)),
                ((1, 1, 3, 3), (0, 2, 4, 4)),
                ((1, 1, 3, 4), (2, 2, 4, 3)),
                ((1, 1, 4, 3), (2, -1, 3, 2)),
                ((0, 0, 4, 4), (1, 1, 3, 3)),
                ((1, 1, 3, 3), (0, 0, 4, 4)),
                ((1, 1, 4, 4), (2, 0, 3, 5)),
                ((2, 0, 3, 5), (1, 1, 4, 4)),
                ((1, 1, 4, 4), (0, 2, 5, 3)),
                ((0, 2, 5, 3), (1, 1, 4, 4)),
                ((0, 0, 3, 2), (0, 0, 3, 2)),
                ((0, 0, 2, 2), (1, 0, 3, 2)),
                ((0, 0, 2, 2), (-1, 0, 1, 2)),
                ((0, 0, 2, 2), (0, 1, 2, 3)),
                ((0, 0, 2, 2), (0, -1, 2, 1)),
                ((0, 0, 2, 2), (0, -1, 2, 3)),
                ((0, -1, 2, 3), (0, 0, 2, 2)),
                ((0, 0, 2, 2), (-1, 0, 3, 2)),
                ((-1, 0, 3, 2), (0, 0, 2, 2)),
            ]
            for (lower, upper) in cases
                shared =
                    (min(lower[3], upper[3]) - max(lower[1], upper[1])) *
                    (min(lower[4], upper[4]) - max(lower[2], upper[2]))
                @test _overlap_tuples(overlaps([_box(lower...)], [_box(upper...)])) ==
                    [(1, 1, shared)]
            end
        end

        @testset "regions that touch or stand apart share nothing" begin
            @test isempty(overlaps([_box(0, 0, 2, 2)], [_box(2, 0, 4, 2)]))
            @test isempty(overlaps([_box(0, 0, 2, 1)], [_box(0, 2, 2, 3)]))
        end

        @testset "one lower region under several upper ones" begin
            upper = [_box(1, 1, 2, 2), _box(6, 6, 7, 7), _box(3, 3, 4, 4)]
            @test _overlap_tuples(overlaps([_box(0, 0, 5, 5)], upper)) ==
                [(1, 1, 1), (1, 3, 1)]
        end

        @testset "an overlap within the tolerance is none" begin
            lower = [_box(0, 0, 2, 2)]
            @test isempty(overlaps(lower, [_box(2 - tolerance / 2, 0, 4, 2)]))
            @test length(overlaps(lower, [_box(2 - 2tolerance, 0, 4, 2)])) == 1
        end

        @testset "the area of a region of several rectangles is summed" begin
            l_shape = AARegion(AARect(0, 0, 1, 2), AARect(1, 0, 2, 1))
            @test _overlap_tuples(overlaps([l_shape], [_box(0, 0, 2, 2)])) == [(1, 1, 3)]
        end

        @testset "no regions overlap nothing" begin
            @test isempty(overlaps(AARegion[], [_box(0, 0, 1, 1)]))
            @test isempty(overlaps([_box(0, 0, 1, 1)], AARegion[]))
        end
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, find_overlap
using Test

"""Every overlap as a plain tuple, in the order returned."""
_overlap_tuples(overlaps) = [Tuple(overlap) for overlap in overlaps]

@testset "overlaps" begin
    tolerance = 1e-9
    overlaps(lower, upper) = find_overlap(lower, upper; tolerance)
    die = _die()
    sink = _heatsink()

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
        @test _overlap_tuples(overlaps([_box(0, 0, 5, 5)], upper)) == [(1, 1, 1), (1, 3, 1)]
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

    @testset "within one vector, each overlapping pair once, never a region with itself" begin
        within(regions) = find_overlap(regions; tolerance)
        cores = [_box(1, 1, 5, 7), _box(4, 1, 10, 7), _box(12, 1, 19, 9)]
        @test _overlap_tuples(within(cores)) == [(1, 2, 6)]
        @test isempty(within([_box(1, 1, 5, 7), _box(5, 1, 10, 7)]))
        @test isempty(within([_box(1, 1, 5, 7), _box(5 - 1e-12, 1, 10, 7)]))
        @test isempty(within([_box(0, 0, 1, 1), _box(1, 1, 2, 2)]))
        l_shape = AARegion(AARect(0, 0, 4, 1), AARect(0, 1, 1, 4))
        @test _overlap_tuples(within([l_shape, _box(2, 2, 4, 4), _box(0.5, 0.5, 3, 3)])) ==
            [(1, 3, 2.25), (2, 3, 1)]
        @test isempty(within(AARegion[]))
        @test isempty(within([_box(0, 0, 1, 1)]))
    end
end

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
using Test

"""Every facing as a plain tuple, in the order returned, for whole-result assertions."""
_facing_tuples(facings) = [Tuple(facing) for facing in facings]

"""Every overlap as a plain tuple, in the order returned."""
_overlap_tuples(overlaps) = [Tuple(overlap) for overlap in overlaps]

"""Bytes `find_adjacency` allocates on an `n` × `n` grid of unit squares, after a warm-up."""
function _bytes_on_grid(n)
    regions = [AARegion(AARect(i, j, i + 1, j + 1)) for i in 0:(n - 1) for j in 0:(n - 1)]
    find_adjacency(regions; tolerance=1e-9)
    return @allocated find_adjacency(regions; tolerance=1e-9)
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

        # On a grid, each tile's side is looked at by every tile of the next column, but faces
        # only one of them. Allocating for each tile looked at made the bytes grow as the
        # number of tiles to the power 1.5: 40 times more for 16 times the tiles, against 19
        # once it allocated only for the tiles in front.
        @testset "allocation grows with the tiles, not with the tiles looked at" begin
            @test _bytes_on_grid(64) / _bytes_on_grid(16) < 25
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

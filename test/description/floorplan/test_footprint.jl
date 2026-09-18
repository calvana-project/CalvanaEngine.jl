# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    Footprint,
    ORIENTATIONS,
    R0,
    R90,
    R180,
    AARect,
    CENTRE,
    HANDLES,
    Point,
    SOUTH_WEST,
    area,
    bounds,
    handle_point,
    overlaps,
    pieces,
    rects,
    scale,
    transform,
    translate
using Test

@testset "footprint" begin
    @testset "how a region was drawn does not survive being built" begin
        # The same 2-by-1 region, drawn three ways. If any of these kept what it was given,
        # the number of pieces and the thermal model that follows would depend on the
        # author's pen rather than on the chip.
        whole = Footprint(AARect(0, 0, 2, 1))
        halves = Footprint(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1))
        overlapping = Footprint(AARect(0, 0, 1.5, 1), AARect(0.5, 0, 2, 1))
        thirds = Footprint(AARect(0, 0, 1, 1), AARect(1, 0, 1.5, 1), AARect(1.5, 0, 2, 1))
        @test halves == whole
        @test thirds == whole
        @test overlapping == Footprint(AARect(0.0, 0.0, 2.0, 1.0))
        @test hash(halves) == hash(whole)
        @test length(whole.rects) == 1
        @test length(thirds.rects) == 1
    end

    @testset "a region keeps only the rectangles its shape needs" begin
        # An L cannot be one rectangle, and the canonical form is vertical strips.
        shape = Footprint(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        @test shape.rects == [AARect(0, 0, 1, 2), AARect(1, 0, 2, 1)]
        @test area(shape) == 3
    end

    @testset "area counts no point twice" begin
        # Drawn as 4 + 4 with 1 shared; the answer is the region's, not the drawing's.
        @test area(Footprint(AARect(0, 0, 2, 2), AARect(1, 1, 3, 3))) == 7
        @test area(Footprint()) == 0
        @test area(Footprint(AARect(0, 0, 4, 3))) == 12
    end

    @testset "an empty footprint is a region, not a missing one" begin
        empty = Footprint()
        @test isempty(empty)
        @test area(empty) == 0
        @test empty == setdiff(Footprint(AARect(0, 0, 1, 1)), Footprint(AARect(0, 0, 1, 1)))
        @test_throws "no bounds" bounds(empty)
    end

    @testset "bounds encloses every piece" begin
        @test bounds(Footprint(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5))) ==
            AARect(0, 0, 4, 5)
        @test bounds(Footprint(AARect(1, 2, 3, 4))) == AARect(1, 2, 3, 4)
        # And it is a claim about extent that a bounding box cannot make: the gap between the
        # two pieces is inside the box and outside the region.
        scattered = Footprint(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5))
        @test area(bounds(scattered)) > area(scattered)
    end

    @testset "the set operations behave like set operations" begin
        a = Footprint(AARect(0, 0, 2, 2))
        b = Footprint(AARect(1, 1, 3, 3))
        empty = Footprint()
        @test union(a, a) == a
        @test intersect(a, a) == a
        @test setdiff(a, a) == empty
        @test union(a, empty) == a
        @test intersect(a, empty) == empty
        @test setdiff(a, empty) == a
        @test setdiff(empty, a) == empty
        @test union(a, b) == union(b, a)
        @test intersect(a, b) == intersect(b, a)
        @test intersect(a, b) == Footprint(AARect(1, 1, 2, 2))
        @test area(union(a, b)) + area(intersect(a, b)) == area(a) + area(b)
        @test union(setdiff(a, b), intersect(a, b)) == a
        @test a ∪ b == union(a, b)
        @test a ∩ b == intersect(a, b)
    end

    @testset "touching regions share no area" begin
        # Two rects meeting along an edge intersect in a line, which has no area and so
        # normalises away rather than becoming a zero-width rectangle.
        left = Footprint(AARect(0, 0, 2, 2))
        right = Footprint(AARect(2, 0, 4, 2))
        @test isempty(intersect(left, right))
        @test area(union(left, right)) == 8
        @test union(left, right) == Footprint(AARect(0, 0, 4, 2))
    end

    @testset "cutting a hole leaves more rectangles than it started with" begin
        holed = setdiff(Footprint(AARect(0, 0, 3, 3)), Footprint(AARect(1, 1, 2, 2)))
        @test area(holed) == 8
        @test length(holed.rects) == 4
        @test length(pieces(holed)) == 1
        @test !(Footprint(AARect(1, 1, 2, 2)) ⊆ holed)
    end

    @testset "the three-argument forms fold" begin
        a = Footprint(AARect(0, 0, 1, 1))
        b = Footprint(AARect(1, 0, 2, 1))
        c = Footprint(AARect(2, 0, 3, 1))
        @test union(a, b, c) == Footprint(AARect(0, 0, 3, 1))
        @test setdiff(Footprint(AARect(0, 0, 3, 1)), b, c) == a
        @test isempty(intersect(a, b, c))
    end

    @testset "pieces counts separate bodies, not rectangles" begin
        @test length(pieces(Footprint(AARect(0, 0, 1, 1), AARect(5, 5, 6, 6)))) == 2
        @test length(pieces(Footprint(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1)))) == 1
        @test length(pieces(Footprint(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2)))) == 1
        @test length(pieces(Footprint())) == 0
        @test pieces(Footprint(AARect(0, 0, 1, 1))) == [Footprint(AARect(0, 0, 1, 1))]
        # Four separated banks are four pieces however few rectangles drew them.
        banks = Footprint(
            AARect(0, 0, 1, 1), AARect(2, 0, 3, 1), AARect(4, 0, 5, 1), AARect(6, 0, 7, 1)
        )
        @test length(pieces(banks)) == 4
        @test sum(area, pieces(banks)) == area(banks)
    end

    @testset "rectangles meeting at a corner are one piece" begin
        # The region is connected there, and connectedness is the question being asked.
        diagonal = Footprint(AARect(0, 0, 1, 1), AARect(1, 1, 2, 2))
        @test length(pieces(diagonal)) == 1
    end

    @testset "each piece is normalised in its own right" begin
        # The whole footprint's grid can cut a piece at a coordinate that belongs to another
        # piece; taken alone, the piece has no such edge.
        two = Footprint(AARect(0, 0, 2, 1), AARect(5, 0, 6, 3))
        parts = pieces(two)
        @test length(parts) == 2
        @test parts[1] == Footprint(AARect(0, 0, 2, 1))
        @test parts[2] == Footprint(AARect(5, 0, 6, 3))
        @test length(parts[1].rects) == 1
    end

    @testset "tolerance closes a gap that was never meant to be there" begin
        apart = Footprint(AARect(0, 0, 1, 1), AARect(1.01, 0, 2, 1))
        @test length(pieces(apart)) == 2
        @test length(pieces(apart; tolerance=0.1)) == 1
        @test length(pieces(apart; tolerance=0.001)) == 2
        @test_throws "must not be negative" pieces(apart; tolerance=-1)
    end

    @testset "overlapping is about area, not about contact" begin
        a = Footprint(AARect(0, 0, 2, 2))
        @test overlaps(a, Footprint(AARect(1, 1, 3, 3)))
        @test !overlaps(a, Footprint(AARect(2, 0, 4, 2)))
        @test !overlaps(a, Footprint(AARect(5, 5, 6, 6)))
        @test !overlaps(a, Footprint())
        @test overlaps(a, a)
    end

    @testset "an overlap thinner than the tolerance is not an overlap" begin
        # Two footprints authored to abut, measured a hundredth apart the wrong way. The
        # overlap is long but thin, and its area is not what decides.
        a = Footprint(AARect(0, 0, 2, 100))
        b = Footprint(AARect(1.99, 0, 4, 100))
        @test overlaps(a, b)
        # Substantial area, and still a sliver: which is the distinction being drawn.
        @test area(intersect(a, b)) ≈ 1.0
        @test !overlaps(a, b; tolerance=0.1)
        @test_throws "must not be negative" overlaps(a, b; tolerance=-1)
    end

    @testset "containment allows a sliver, and only a sliver" begin
        outer = Footprint(AARect(0, 0, 3, 3))
        @test Footprint(AARect(1, 1, 2, 2)) ⊆ outer
        @test outer ⊆ outer
        @test Footprint() ⊆ outer
        @test !(Footprint(AARect(1, 1, 5, 2)) ⊆ outer)
        @test issubset(Footprint(AARect(0, 0, 3.01, 3)), outer; tolerance=0.1)
        # A square sticking out by more than the tolerance in both axes is not a sliver,
        # however small its area.
        @test !issubset(Footprint(AARect(0, 0, 3.5, 3.5)), outer; tolerance=0.1)
        @test_throws "must not be negative" issubset(outer, outer; tolerance=-1)
    end

    @testset "moving a region changes where it is and nothing else" begin
        shape = Footprint(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        moved = translate(shape, 10, -5)
        @test area(moved) == area(shape)
        @test length(pieces(moved)) == length(pieces(shape))
        @test translate(moved, -10, 5) == shape
        @test bounds(moved) == AARect(10, -5, 12, -3)
        @test isempty(translate(Footprint(), 1, 1))
    end

    @testset "placing a region preserves what a region is" begin
        shape = Footprint(AARect(0, 0, 3, 1), AARect(0, 1, 1, 2))
        for orientation in ORIENTATIONS
            placed = transform(orientation, shape)
            @test area(placed) == area(shape)
            @test length(pieces(placed)) == length(pieces(shape))
            @test transform(inv(orientation), placed) == shape
        end
        @test transform(R0, shape) == shape
        @test transform(R180, Footprint(AARect(0, 0, 2, 1))) ==
            Footprint(AARect(-2, -1, 0, 0))
        @test isempty(transform(R90, Footprint()))
    end

    @testset "a placed region is renormalised, not carried across" begin
        # A quarter turn takes vertical strips to horizontal ones, so the rectangles a
        # region is held as afterwards are not the images of the ones it held before.
        shape = Footprint(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        turned = transform(R90, shape)
        @test length(turned.rects) == length(shape.rects)
        @test turned.rects != [transform(R90, rect) for rect in shape.rects]
        @test turned == Footprint([transform(R90, rect) for rect in shape.rects])
    end

    @testset "how a coordinate was written does not survive either" begin
        @test Footprint(AARect(0, 0, 2, 1)) == Footprint(AARect(0.0, 0.0, 2.0, 1.0))
        @test hash(Footprint(AARect(0, 0, 2, 1))) ==
            hash(Footprint(AARect(0.0, 0.0, 2.0, 1.0)))
        @test Footprint(AARect(0, 0, 1, 1), AARect(1.0, 0, 2, 1)) ==
            Footprint(AARect(0, 0, 2, 1))
    end
end

@testset "footprint regressions" begin
    @testset "a region touching the origin survives being mirrored" begin
        # Reflecting a coordinate of zero gives -0.0, which compares equal to 0.0 but is not
        # `isequal` to it. A set of coordinates therefore kept both, and the column between
        # them was a rectangle of no width -- so placing any region with an edge on an axis
        # threw rather than placing it.
        for shape in (
            Footprint(AARect(0, 0, 3, 1)),
            Footprint(AARect(0, 0, 3, 1), AARect(0, 1, 1, 2)),
            Footprint(AARect(-2, -2, 0, 0), AARect(0, 0, 2, 2)),
        )
            for orientation in ORIENTATIONS
                placed = transform(orientation, shape)
                @test area(placed) ≈ area(shape)
                @test transform(inv(orientation), placed) == shape
            end
        end
    end

    @testset "scaling holds the handle it is given still" begin
        # A handle is read on the bounding box, so it holds still even where the region does
        # not reach it.
        notched = Footprint(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        for handle in HANDLES
            placed = scale(notched, 3; about=handle)
            @test handle_point(bounds(placed), handle) ==
                handle_point(bounds(notched), handle)
        end
    end

    @testset "scaling multiplies the area by the product of the factors" begin
        shape = Footprint(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        @test area(scale(shape, 3, 2)) ≈ 6 * area(shape)
        @test area(scale(shape, 2)) ≈ 4 * area(shape)
    end

    @testset "scaling keeps the strips it had, where transforming re-cuts them" begin
        # A positive scale is monotone on each axis on its own, so it moves the strip
        # boundaries without reordering or merging them. A quarter turn is not: it takes
        # vertical strips to horizontal ones and the region is cut again.
        for shape in (
            Footprint(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4)),
            Footprint(AARect(0, 0, 1, 1), AARect(3, 0, 4, 1)),
            Footprint(AARect(0, 0, 3, 1), AARect(1, 1, 2, 3), AARect(0, 3, 3, 4)),
        )
            fixed = handle_point(bounds(shape), CENTRE)
            for (east, north) in ((2, 2), (3, 0.5), (0.25, 7))
                placed = scale(shape, east, north)
                @test rects(placed) ==
                    [scale(rect, east, north; about=fixed) for rect in rects(shape)]
            end
        end
    end

    @testset "scaling preserves how many pieces a region is in" begin
        apart = Footprint(AARect(0, 0, 1, 1), AARect(3, 0, 4, 1))
        @test length(pieces(apart)) == 2
        @test length(pieces(scale(apart, 2))) == 2
        # Shrinking about the centre moves the two further apart in absolute terms but cannot
        # join them: an affine map takes disjoint sets to disjoint sets.
        @test length(pieces(scale(apart, 0.25))) == 2
    end

    @testset "scaling a region is scaling every rectangle about one point" begin
        @test scale(Footprint(AARect(0, 0, 4, 2)), 2; about=SOUTH_WEST) ==
            Footprint(AARect(0, 0, 8, 4))
        @test scale(Footprint(AARect(0, 0, 4, 2)), 2; about=Point(10, 10)) ==
            Footprint(AARect(-10, -10, -2, -6))
    end

    @testset "scaling by one is the identity" begin
        shape = Footprint(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        for handle in HANDLES
            @test scale(shape, 1; about=handle) == shape
        end
    end

    @testset "an empty region scales to itself rather than asking for its bounds" begin
        # `bounds` throws on an empty footprint, so reaching for the fixed point before
        # checking for emptiness would turn a no-op into an error.
        @test scale(Footprint(), 2) == Footprint()
        @test scale(Footprint(), 2; about=SOUTH_WEST) == Footprint()
    end

    @testset "scaling rejects a factor that is not positive" begin
        shape = Footprint(AARect(0, 0, 4, 2))
        @test_throws ArgumentError scale(shape, 0)
        @test_throws ArgumentError scale(shape, -1)
        # Checked before the emptiness shortcut, so an empty region reports it too.
        @test_throws ArgumentError scale(Footprint(), -1)
    end
end

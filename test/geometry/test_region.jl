# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    AARegion,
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
    boundingbox,
    handle_point,
    shapes,
    scale,
    transform,
    translate
using Test

@testset "region" begin
    @testset "how a region was drawn does not survive being built" begin
        # The same 2-by-1 region, drawn three ways. If any of these kept what it was given,
        # the number of pieces and the thermal model that follows would depend on the
        # author's pen rather than on the chip.
        whole = AARegion(AARect(0, 0, 2, 1))
        halves = AARegion(AARect(0, 0, 1, 1), AARect(1, 0, 2, 1))
        overlapping = AARegion(AARect(0, 0, 1.5, 1), AARect(0.5, 0, 2, 1))
        thirds = AARegion(AARect(0, 0, 1, 1), AARect(1, 0, 1.5, 1), AARect(1.5, 0, 2, 1))
        @test halves == whole
        @test thirds == whole
        @test overlapping == AARegion(AARect(0.0, 0.0, 2.0, 1.0))
        @test hash(halves) == hash(whole)
        @test length(whole.rects) == 1
        @test length(thirds.rects) == 1
    end

    @testset "a region keeps only the rectangles its shape needs" begin
        # An L cannot be one rectangle, and the canonical form is vertical strips.
        shape = AARegion(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        @test shape.rects == [AARect(0, 0, 1, 2), AARect(1, 0, 2, 1)]
        @test area(shape) == 3
    end

    @testset "area counts no point twice" begin
        # Drawn as 4 + 4 with 1 shared; the answer is the region's, not the drawing's.
        @test area(AARegion(AARect(0, 0, 2, 2), AARect(1, 1, 3, 3))) == 7
        @test area(AARegion()) == 0
        @test area(AARegion(AARect(0, 0, 4, 3))) == 12
    end

    @testset "an empty region is a region, not a missing one" begin
        empty = AARegion()
        @test isempty(empty)
        @test area(empty) == 0
        @test empty == setdiff(AARegion(AARect(0, 0, 1, 1)), AARegion(AARect(0, 0, 1, 1)))
        @test_throws "no bounding box" boundingbox(empty)
    end

    @testset "the bounding box encloses every part" begin
        @test boundingbox(AARegion(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5))) ==
            AARect(0, 0, 4, 5)
        @test boundingbox(AARegion(AARect(1, 2, 3, 4))) == AARect(1, 2, 3, 4)
        # And it is a claim about extent that a bounding box cannot make: the gap between the
        # two pieces is inside the box and outside the region.
        scattered = AARegion(AARect(0, 0, 1, 1), AARect(3, 2, 4, 5))
        @test area(boundingbox(scattered)) > area(scattered)
    end

    @testset "the set operations behave like set operations" begin
        a = AARegion(AARect(0, 0, 2, 2))
        b = AARegion(AARect(1, 1, 3, 3))
        empty = AARegion()
        @test union(a, a) == a
        @test intersect(a, a) == a
        @test setdiff(a, a) == empty
        @test union(a, empty) == a
        @test intersect(a, empty) == empty
        @test setdiff(a, empty) == a
        @test setdiff(empty, a) == empty
        @test union(a, b) == union(b, a)
        @test intersect(a, b) == intersect(b, a)
        @test intersect(a, b) == AARegion(AARect(1, 1, 2, 2))
        @test area(union(a, b)) + area(intersect(a, b)) == area(a) + area(b)
        @test union(setdiff(a, b), intersect(a, b)) == a
        @test a ∪ b == union(a, b)
        @test a ∩ b == intersect(a, b)
    end

    @testset "touching regions share no area" begin
        # Two rects meeting along an edge intersect in a line, which has no area and so
        # normalises away rather than becoming a zero-width rectangle.
        left = AARegion(AARect(0, 0, 2, 2))
        right = AARegion(AARect(2, 0, 4, 2))
        @test isempty(intersect(left, right))
        @test area(union(left, right)) == 8
        @test union(left, right) == AARegion(AARect(0, 0, 4, 2))
    end

    @testset "cutting a hole leaves more rectangles than it started with" begin
        holed = setdiff(AARegion(AARect(0, 0, 3, 3)), AARegion(AARect(1, 1, 2, 2)))
        @test area(holed) == 8
        @test length(holed.rects) == 4
        @test isempty(intersect(holed, AARect(1, 1, 2, 2)))
    end

    @testset "the three-argument forms fold" begin
        a = AARegion(AARect(0, 0, 1, 1))
        b = AARegion(AARect(1, 0, 2, 1))
        c = AARegion(AARect(2, 0, 3, 1))
        @test union(a, b, c) == AARegion(AARect(0, 0, 3, 1))
        @test setdiff(AARegion(AARect(0, 0, 3, 1)), b, c) == a
        @test isempty(intersect(a, b, c))
    end

    @testset "inside, within the tolerance" begin
        tolerance = 1e-9
        box = AARegion(AARect(0, 0, 10, 10))
        @test issubset(AARect(1, 1, 5, 7), box; tolerance)
        @test !issubset(AARect(8, 1, 12, 7), box; tolerance)
        @test issubset(AARect(6, 1, 10, 7), box; tolerance)
        @test issubset(AARect(6, 1, 10 + 1e-12, 7), box; tolerance)
        @test !issubset(AARect(6, 1, 10 + 1e-3, 7), box; tolerance)
        two = AARegion(AARect(0, 0, 4, 4), AARect(6, 0, 10, 4))
        @test issubset(two, box; tolerance)
        @test !issubset(box, two; tolerance)
        @test issubset(AARegion(), box; tolerance)
        @test_throws UndefKeywordError issubset(two, box)
    end

    @testset "a staircase of slivers reaching far outside is outside" begin
        # Each step is half the tolerance wide, so each piece outside is a sliver, but the
        # last step lies 500 tolerances east of the box.
        tolerance = 1e-9
        box = AARegion(AARect(0, 0, 10, 10))
        step = tolerance / 2
        steps = [
            AARect(10 + (k - 1) * step, 0, 10 + k * step, 10 - k * 1e-3) for k in 1:1000
        ]
        staircase = AARegion(AARect(0, 0, 10, 10), steps...)
        @test !issubset(staircase, box; tolerance)
        # Within the tolerance everywhere, it is inside.
        @test issubset(AARegion(AARect(0, 0, 10, 10), steps[1:2]...), box; tolerance)
    end

    @testset "moving a region changes where it is and nothing else" begin
        shape = AARegion(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        moved = translate(shape, (10, -5))
        @test area(moved) == area(shape)
        @test length(shapes(moved)) == length(shapes(shape))
        @test translate(moved, (-10, 5)) == shape
        @test boundingbox(moved) == AARect(10, -5, 12, -3)
        @test isempty(translate(AARegion(), (1, 1)))
    end

    @testset "placing a region preserves what a region is" begin
        shape = AARegion(AARect(0, 0, 3, 1), AARect(0, 1, 1, 2))
        for orientation in ORIENTATIONS
            placed = transform(shape, orientation)
            @test area(placed) == area(shape)
            @test transform(placed, inv(orientation)) == shape
        end
        @test transform(shape, R0) == shape
        @test transform(AARegion(AARect(0, 0, 2, 1)), R180) ==
            AARegion(AARect(-2, -1, 0, 0))
        @test isempty(transform(AARegion(), R90))
    end

    @testset "a placed region is renormalised, not carried across" begin
        # A quarter turn takes vertical strips to horizontal ones, so the rectangles a
        # region is held as afterwards are not the images of the ones it held before.
        shape = AARegion(AARect(0, 0, 2, 1), AARect(0, 1, 1, 2))
        turned = transform(shape, R90)
        @test length(turned.rects) == length(shape.rects)
        @test turned.rects != [transform(rect, R90) for rect in shape.rects]
        @test turned == AARegion([transform(rect, R90) for rect in shape.rects])
    end

    @testset "how a coordinate was written does not survive either" begin
        @test AARegion(AARect(0, 0, 2, 1)) == AARegion(AARect(0.0, 0.0, 2.0, 1.0))
        @test hash(AARegion(AARect(0, 0, 2, 1))) ==
            hash(AARegion(AARect(0.0, 0.0, 2.0, 1.0)))
        @test AARegion(AARect(0, 0, 1, 1), AARect(1.0, 0, 2, 1)) ==
            AARegion(AARect(0, 0, 2, 1))
    end
end

@testset "region regressions" begin
    @testset "a region touching the origin survives being mirrored" begin
        # Reflecting a coordinate of zero gives -0.0, which compares equal to 0.0 but is not
        # `isequal` to it. A set of coordinates therefore kept both, and the column between
        # them was a rectangle of no width -- so placing any region with an edge on an axis
        # threw rather than placing it.
        for shape in (
            AARegion(AARect(0, 0, 3, 1)),
            AARegion(AARect(0, 0, 3, 1), AARect(0, 1, 1, 2)),
            AARegion(AARect(-2, -2, 0, 0), AARect(0, 0, 2, 2)),
        )
            for orientation in ORIENTATIONS
                placed = transform(shape, orientation)
                @test area(placed) ≈ area(shape)
                @test transform(placed, inv(orientation)) == shape
            end
        end
    end

    @testset "scaling holds the handle it is given still" begin
        # A handle is read on the bounding box, so it holds still even where the region does
        # not reach it.
        notched = AARegion(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        for handle in HANDLES
            placed = scale(notched, 3; about=handle)
            @test handle_point(boundingbox(placed), handle) ==
                handle_point(boundingbox(notched), handle)
        end
    end

    @testset "scaling multiplies the area by the product of the factors" begin
        shape = AARegion(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        @test area(scale(shape, (3, 2))) ≈ 6 * area(shape)
        @test area(scale(shape, 2)) ≈ 4 * area(shape)
    end

    @testset "scaling keeps the strips it had, where transforming re-cuts them" begin
        # A positive scale is monotone on each axis on its own, so it moves the strip
        # boundaries without reordering or merging them. A quarter turn is not: it takes
        # vertical strips to horizontal ones and the region is cut again.
        for shape in (
            AARegion(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4)),
            AARegion(AARect(0, 0, 1, 1), AARect(3, 0, 4, 1)),
            AARegion(AARect(0, 0, 3, 1), AARect(1, 1, 2, 3), AARect(0, 3, 3, 4)),
        )
            fixed = handle_point(boundingbox(shape), CENTRE)
            for (east, north) in ((2, 2), (3, 0.5), (0.25, 7))
                placed = scale(shape, (east, north))
                @test shapes(placed) ==
                    [scale(rect, (east, north); about=fixed) for rect in shapes(shape)]
            end
        end
    end

    @testset "scaling a region is scaling every rectangle about one point" begin
        @test scale(AARegion(AARect(0, 0, 4, 2)), 2; about=SOUTH_WEST) ==
            AARegion(AARect(0, 0, 8, 4))
        @test scale(AARegion(AARect(0, 0, 4, 2)), 2; about=Point(10, 10)) ==
            AARegion(AARect(-10, -10, -2, -6))
    end

    @testset "scaling by one is the identity" begin
        shape = AARegion(AARect(0, 0, 4, 2), AARect(0, 2, 1, 4))
        for handle in HANDLES
            @test scale(shape, 1; about=handle) == shape
        end
    end

    @testset "an empty region scales to itself rather than asking for its bounds" begin
        # `boundingbox` throws on an empty region, so reaching for the fixed point before
        # checking for emptiness would turn a no-op into an error.
        @test scale(AARegion(), 2) == AARegion()
        @test scale(AARegion(), 2; about=SOUTH_WEST) == AARegion()
    end

    @testset "scaling rejects a factor of zero" begin
        shape = AARegion(AARect(0, 0, 4, 2))
        @test_throws "cannot be zero" scale(shape, 0)
        # Checked before the emptiness shortcut, so an empty region reports it too.
        @test_throws "cannot be zero" scale(AARegion(), 0)
    end
end

@testset "a negative scale mirrors a region across the line through `about`" begin
    notched = AARect(0, 0, 2, 1) ∪ AARect(0, 1, 1, 2)
    mirrored = scale(notched, (-1, 1); about=CENTRE)
    @test mirrored == AARect(0, 0, 2, 1) ∪ AARect(1, 1, 2, 2)
    @test mirrored == transform(notched, CalvanaEngine.Geometry.MY; about=CENTRE)
    @test area(mirrored) == area(notched)
end

@testset "every shape is a region, so region operations take one" begin
    a = AARect(0, 0, 2, 2)
    b = AARect(1, 1, 3, 3)
    @test a ∪ b isa AARegion
    @test area(a ∪ b) == 7
    @test a ∩ b == AARegion(AARect(1, 1, 2, 2))
    @test setdiff(a, b) == setdiff(AARegion(a), AARegion(b))
    @test union(a, AARegion(b), AARect(10, 10, 11, 11)) ==
        union(AARegion(a), AARegion(b), AARect(10, 10, 11, 11))
    @test area(a) == area(AARegion(a))
    @test boundingbox(a ∪ b) == AARect(0, 0, 3, 3)
end

@testset "a handle on a region is read on its bounding box" begin
    # The notch is in the north-east corner, so that handle is a point the region lacks.
    notched = AARect(0, 0, 2, 1) ∪ AARect(0, 1, 1, 2)
    @test handle_point(notched, CalvanaEngine.Geometry.NORTH_EAST) == Point(2, 2)
    @test isempty(intersect(notched, AARect(1.5, 1.5, 2, 2)))
    @test_throws "an empty region has no bounding box" handle_point(AARegion(), CENTRE)
end

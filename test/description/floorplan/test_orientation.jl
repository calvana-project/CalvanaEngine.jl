# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Floorplan:
    MX,
    MXR90,
    MY,
    MYR90,
    ORIENTATIONS,
    Orientation,
    R0,
    R90,
    R180,
    R270,
    isreflection,
    transform
using Test

# An L-tetromino. Its symmetry group is trivial, so the eight orientations send it to eight
# shapes that can be told apart -- which is the whole point of the shape. A rectangle, a
# square or an L-tromino is fixed by at least one non-identity orientation, and a table with
# two entries interchanged would place it correctly and pass.
const L_CELLS = [(0, 0), (1, 0), (2, 0), (0, 1)]

"""Cells of `L_CELLS` under `orientation`, pulled back against the axes and sorted."""
function _placed(orientation::Orientation)
    cells = [transform(orientation, x, y) for (x, y) in L_CELLS]
    left = minimum(first, cells)
    bottom = minimum(last, cells)
    return sort!([(x - left, y - bottom) for (x, y) in cells])
end

@testset "orientation" begin
    @testset "each orientation places an asymmetric shape where it is written to" begin
        # Read as pictures, `#` for an occupied cell and `y` increasing upwards:
        #
        #   R0   #..   R90   .#    R180  ###   R270  ##
        #        ###         .#          ..#         #.
        #                    ##                      #.
        #
        #   MX   ###   MY    ..#   MXR90 #.    MYR90 ##
        #        #..         ###         #.          .#
        #                                ##          .#
        @test _placed(R0) == [(0, 0), (0, 1), (1, 0), (2, 0)]
        @test _placed(R90) == [(0, 0), (1, 0), (1, 1), (1, 2)]
        @test _placed(R180) == [(0, 1), (1, 1), (2, 0), (2, 1)]
        @test _placed(R270) == [(0, 0), (0, 1), (0, 2), (1, 2)]
        @test _placed(MX) == [(0, 0), (0, 1), (1, 1), (2, 1)]
        @test _placed(MY) == [(0, 0), (1, 0), (2, 0), (2, 1)]
        @test _placed(MXR90) == [(0, 0), (0, 1), (0, 2), (1, 0)]
        @test _placed(MYR90) == [(0, 2), (1, 0), (1, 1), (1, 2)]
    end

    @testset "no two orientations place it the same way" begin
        @test length(unique(_placed(o) for o in ORIENTATIONS)) == 8
    end

    @testset "R90 turns counter-clockwise" begin
        # The one fact the eight names do not carry, and the one sources disagree about: a
        # point on the positive x axis goes to the positive y axis, not the negative one.
        @test transform(R90, 1, 0) == (0, 1)
        @test transform(R270, 1, 0) == (0, -1)
    end

    @testset "the eight are closed under composition" begin
        @test length(ORIENTATIONS) == 8
        for left in ORIENTATIONS, right in ORIENTATIONS
            @test (left * right) isa Orientation
        end
        @test Set(left * right for left in ORIENTATIONS for right in ORIENTATIONS) ==
            Set(ORIENTATIONS)
    end

    @testset "composing is applying one after the other" begin
        # What `*` means, stated as behaviour rather than as a table: `left * right` has to
        # move a point exactly where applying `right` and then `left` moves it.
        point = (3, 7)
        for left in ORIENTATIONS, right in ORIENTATIONS
            @test transform(left * right, point...) ==
                transform(left, transform(right, point...)...)
        end
    end

    @testset "composition is associative and has R0 as its identity" begin
        @test one(Orientation) === R0
        for orientation in ORIENTATIONS
            @test R0 * orientation === orientation
            @test orientation * R0 === orientation
        end
        for a in ORIENTATIONS, b in ORIENTATIONS, c in ORIENTATIONS
            @test (a * b) * c === a * (b * c)
        end
    end

    @testset "every orientation has an inverse" begin
        for orientation in ORIENTATIONS
            @test orientation * inv(orientation) === R0
            @test inv(orientation) * orientation === R0
        end
        @test inv(R90) === R270
        @test inv(R270) === R90
        @test inv(R180) === R180
        # Every reflection is its own inverse; among the rotations only R0 and R180 are.
        for orientation in (MX, MY, MXR90, MYR90)
            @test inv(orientation) === orientation
        end
    end

    @testset "the product does not commute" begin
        # The reason the field carries one name instead of a rotation and a mirror: a reader
        # given both would have to be told which is applied first, and the two answers differ.
        @test R90 * MX === MXR90
        @test MX * R90 === MYR90
        @test R90 * MX !== MX * R90
    end

    @testset "the reflection names say what they are made of" begin
        @test MXR90 === R90 * MX
        @test MYR90 === R90 * MY
    end

    @testset "reflections are the four that reverse handedness" begin
        for orientation in (MX, MY, MXR90, MYR90)
            @test isreflection(orientation)
        end
        for orientation in (R0, R90, R180, R270)
            @test !isreflection(orientation)
        end
        # A reflection composed with a rotation is still a reflection; two reflections are not.
        for orientation in ORIENTATIONS
            @test isreflection(MX * orientation) != isreflection(orientation)
        end
    end

    @testset "orientations are looked up by name" begin
        for orientation in ORIENTATIONS
            @test Orientation(Symbol(orientation)) === orientation
            @test Orientation(string(orientation)) === orientation
        end
    end

    @testset "a compass spelling is rejected, naming the eight" begin
        for name in (:N, :S, :E, :W, :FN, :FS, :FE, :FW)
            @test_throws ArgumentError Orientation(name)
        end
        @test_throws "is not an orientation" Orientation(:N)
        @test_throws "`R0`, `R90`, `R180`, `R270`, `MX`, `MY`, `MXR90`, `MYR90`" Orientation(
            :FE
        )
        # The short spellings other tools accept for the two composed reflections.
        @test_throws ArgumentError Orientation(:MX90)
        @test_throws ArgumentError Orientation(:MY90)
        @test_throws ArgumentError Orientation(:r90)
    end

    @testset "a transformed point keeps the type it was given" begin
        @test transform(MX, 3, 4) === (3, -4)
        @test transform(R90, 2.0, 1.0) === (-1.0, 2.0)
        @test transform(R0, 1//2, 3//4) === (1//2, 3//4)
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry:
    CENTRE,
    EAST,
    HANDLES,
    Handle,
    MX,
    MXR90,
    MY,
    MYR90,
    NORTH,
    NORTH_EAST,
    NORTH_WEST,
    ORIENTATIONS,
    Orientation,
    R0,
    R90,
    R180,
    R270,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    opposite,
    transform
using Test

@testset "handle" begin
    @testset "the nine name the nine points of an extent" begin
        @test length(HANDLES) == 9
        @test length(unique(HANDLES)) == 9
        @test Set(HANDLES) == Set(instances(Handle))
    end

    @testset "a placed handle lands where the shape carrying it does" begin
        # North is +y and east is +x, so under a counter-clockwise quarter turn the corner
        # that was north-east ends up north-west. Pinned per handle: a permutation table with
        # two entries interchanged still permutes, and nothing else here would catch it.
        @test transform(NORTH_EAST, R90) === NORTH_WEST
        @test transform(NORTH_WEST, R90) === SOUTH_WEST
        @test transform(SOUTH_WEST, R90) === SOUTH_EAST
        @test transform(SOUTH_EAST, R90) === NORTH_EAST
        @test transform(NORTH, R90) === WEST
        @test transform(EAST, R90) === NORTH
        @test transform(NORTH_EAST, MX) === SOUTH_EAST
        @test transform(NORTH, MX) === SOUTH
        @test transform(EAST, MX) === EAST
        @test transform(NORTH_EAST, MY) === NORTH_WEST
        @test transform(NORTH_WEST, MXR90) === SOUTH_EAST
        @test transform(NORTH_EAST, MYR90) === SOUTH_WEST
    end

    @testset "every orientation permutes the handles" begin
        for orientation in ORIENTATIONS
            placed = [transform(handle, orientation) for handle in HANDLES]
            @test Set(placed) == Set(HANDLES)
        end
    end

    @testset "placing handles follows placing the shapes that carry them" begin
        # The reason this is not a table of its own: it has to agree with what the
        # orientations do to points, for every pair of orientations and every handle.
        for left in ORIENTATIONS, right in ORIENTATIONS, handle in HANDLES
            @test transform(handle, left * right) ===
                transform(transform(handle, right), left)
        end
    end

    @testset "R0 moves no handle and the centre is moved by none" begin
        for handle in HANDLES
            @test transform(handle, R0) === handle
        end
        for orientation in ORIENTATIONS
            @test transform(CENTRE, orientation) === CENTRE
        end
        # And the centre is the only one that stands still under every orientation.
        for handle in HANDLES
            handle === CENTRE && continue
            @test any(transform(handle, o) !== handle for o in ORIENTATIONS)
        end
    end

    @testset "corners stay corners and edge midpoints stay edge midpoints" begin
        corners = (SOUTH_WEST, SOUTH_EAST, NORTH_WEST, NORTH_EAST)
        edges = (SOUTH, WEST, EAST, NORTH)
        for orientation in ORIENTATIONS
            @test Set(transform(handle, orientation) for handle in corners) == Set(corners)
            @test Set(transform(handle, orientation) for handle in edges) == Set(edges)
        end
    end

    @testset "opposite crosses the extent and undoes itself" begin
        @test opposite(NORTH) === SOUTH
        @test opposite(SOUTH_EAST) === NORTH_WEST
        @test opposite(NORTH_EAST) === SOUTH_WEST
        @test opposite(EAST) === WEST
        @test opposite(CENTRE) === CENTRE
        for handle in HANDLES
            @test opposite(opposite(handle)) === handle
            handle === CENTRE || @test opposite(handle) !== handle
        end
        # Crossing the extent is a half turn, which is what R180 does to the shape.
        for handle in HANDLES
            @test opposite(handle) === transform(handle, R180)
        end
    end

    @testset "handles are looked up by name" begin
        for handle in HANDLES
            @test Handle(Symbol(handle)) === handle
            @test Handle(string(handle)) === handle
        end
    end

    @testset "an unknown handle is rejected, naming the nine" begin
        @test_throws "is not a handle" Handle(:MIDDLE)
        @test_throws "`CENTRE`" Handle(:CENTER)
        @test_throws ArgumentError Handle(:NE)
        @test_throws ArgumentError Handle(:north)
        @test_throws ArgumentError Handle(:TOP_LEFT)
    end
end

@testset "a corrupted handle table was reported as the caller's mistake" begin
    # No step of a handle, turned or negated, leaves -1:1, so a pair outside it is a bug.
    @test_throws AssertionError CalvanaEngine.Geometry._handle(2, 0)
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Geometry: AARect, AARegion, area, grid
using Test

@testset "grid" begin
    @testset "a rectangle is cut into equal cells, row by row from the south-west" begin
        cells = grid(AARect(0, 0, 4, 2), 2, 2)
        @test cells == [
            AARegion(AARect(0, 0, 2, 1)),
            AARegion(AARect(2, 0, 4, 1)),
            AARegion(AARect(0, 1, 2, 2)),
            AARegion(AARect(2, 1, 4, 2)),
        ]
    end

    @testset "the grid is laid over the bounding box, and empty cells are dropped" begin
        # An L: the north-east quarter of its bounding box holds nothing of it.
        l_shape = AARegion(AARect(0, 0, 4, 2), AARect(0, 2, 2, 4))
        cells = grid(l_shape, 2, 2)
        @test length(cells) == 3
        @test sum(area, cells) == area(l_shape)
    end

    @testset "a cell may be two separate pieces of a region that is not a rectangle" begin
        # A U open to the north: the two arms fall in one column of a 1 × 2 grid.
        u_shape = AARegion(AARect(0, 0, 6, 1), AARect(0, 1, 1, 4), AARect(5, 1, 6, 4))
        north = last(grid(u_shape, 1, 2))
        @test north == AARegion(AARect(0, 2, 1, 4), AARect(5, 2, 6, 4))
    end

    @testset "the cells cover the region exactly, with no overlap" begin
        region = AARegion(AARect(1, 1, 7, 4), AARect(3, 4, 5, 9))
        cells = grid(region, 3, 3)
        @test sum(area, cells) == area(region)
        @test reduce(union, cells) == region
    end

    @testset "an empty region has no cells, and a grid needs a column and a row" begin
        @test isempty(grid(AARegion(), 2, 2))
        @test_throws "at least one column and one row" grid(AARect(0, 0, 1, 1), 0, 2)
    end
end

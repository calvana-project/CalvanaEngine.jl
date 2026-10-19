# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test
using CalvanaEngine: ChipFloorplan, emit_floorplan, load_floorplan, parse_floorplan
using CalvanaEngine.Floorplan:
    Site,
    bind!,
    extent,
    footprint,
    geometry,
    haspath,
    orient!,
    scale!,
    template,
    transform!,
    translate!,
    validate_floorplan
using CalvanaEngine.Geometry:
    AARect,
    AARegion,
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
    Orientation,
    Point,
    R0,
    R180,
    R270,
    R90,
    SOUTH,
    SOUTH_EAST,
    SOUTH_WEST,
    WEST,
    area,
    boundingbox,
    transform,
    translate
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Floorplan: FlatFloorplan, Subdivision

@testset "floorplan" begin
    region(rects...) = AARegion(AARect[AARect(r...) for r in rects])
    # A region of `site`'s own frame, carried into its parent's frame.
    carry(r, site) = translate(transform(r, site.orientation), site.origin)
    bypath(site, p) = only(filter(s -> s.path == NodePath(p), site.contains))
    unboundchild(site) = only(filter(s -> !haspath(s), site.contains))
    errmsg(f) =
        try
            f()
            "(nothing was thrown)"
        catch err
            err isa ArgumentError || rethrow()
            err.msg
        end
    roundtrip(text) = emit_floorplan(parse_floorplan(text))

    nesting = """
    floorplan:
      - layer: DIE
        extent: [0, 0, 50, 30]
        contains:
          - path: /S0/C0
            origin: [2, 2]
            contains:
              - path: CORE_0
                footprint: [0, 0, 4, 6]
              - origin: [11, 0]
                orientation: R90
                contains:
                  - path: CORE_1
                    footprint: [0, 0, 4, 6]
          - extent: [30, 0, 50, 30]
            contains:
              - path: /S1/HBM_0
                origin: [32, 2]
                footprint: [0, 0, 8, 10]
    """

    mirrored = """
    vocabulary:
      adjacency_distance: 0.5
    floorplan:
      - layer: DIE
        extent: [0, 0, 40, 20]
        contains:
          - path: /S0/CCD_0
            origin: {handle: SOUTH_WEST, at: SOUTH_WEST, offset: [1, 1]}
            from: ccd
          - path: /S0/CCD_1
            origin: {handle: SOUTH_WEST, of: /S0/CCD_0, at: SOUTH_EAST, offset: 2}
            orientation: MY
            from: ccd
    templates:
      ccd:
        extent: [0, 0, 14, 13.5]
        contains:
          - path: CORE_0
            footprint: [0.2, 2.5, 3.2, 7.5]
          - path: CORE_1
            footprint: [3.6, 2.5, 6.6, 7.5]
    """

    # Nesting, relative paths, and an unbound frame: the sites A to F.
    parts(fp) = begin
        die = fp.layers[:DIE]
        a = bypath(die, "/S0/C0")
        b = bypath(a, "CORE_0")
        c = unboundchild(a)
        d = bypath(c, "CORE_1")
        e = unboundchild(die)
        f = bypath(e, "/S1/HBM_0")
        (; die, a, b, c, d, e, f)
    end

    @testset "a region is one rectangle as four edges, or a list of them" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                footprint: [0, 0, 4, 6]
              - path: /B
                footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]
        """)
        die = fp.layers[:DIE]
        @test footprint(bypath(die, "/A")) == region((0, 0, 4, 6))
        @test footprint(bypath(die, "/B")) == region((0, 0, 2, 6), (2, 0, 8, 8))
        @test footprint(Site(; path="/X", footprint=AARect(0, 0, 1, 1))) isa AARegion
    end

    @testset "a region drawn in overlapping or abutting pieces is one region" begin
        two = """
        floorplan:
          - layer: DIE
            contains:
              - path: /L
                footprint: [[0, 0, 2, 6], [2, 0, 8, 8]]
        """
        three = """
        floorplan:
          - layer: DIE
            contains:
              - path: /L
                footprint: [[0, 0, 2, 6], [2, 0, 5, 8], [5, 0, 8, 8]]
        """
        l2 = footprint(only(parse_floorplan(two).layers[:DIE].contains))
        l3 = footprint(only(parse_floorplan(three).layers[:DIE].contains))
        @test l2 == l3
        @test roundtrip(two) == roundtrip(three)
        overlapping = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /O
                footprint: [[0, 0, 2, 2], [1, 0, 3, 2]]
        """)
        @test footprint(only(overlapping.layers[:DIE].contains)) == region((0, 0, 3, 2))
    end

    @testset "a rectangle needs west below east and south below north" begin
        for edges in ("[4, 0, 0, 6]", "[0, 6, 4, 0]", "[0, 0, 0, 6]")
            @test_throws ArgumentError parse_floorplan("""
            floorplan:
              - layer: DIE
                contains:
                  - path: /A
                    footprint: $edges
            """)
        end
        @test_throws ArgumentError AARect(4, 0, 0, 6)
    end

    @testset "the eight orientations map points as their table says" begin
        p = Point(2, 1)
        @test transform(p, R0) == Point(2, 1)
        @test transform(p, R90) == Point(-1, 2)
        @test transform(p, R180) == Point(-2, -1)
        @test transform(p, R270) == Point(1, -2)
        @test transform(p, MX) == Point(2, -1)
        @test transform(p, MY) == Point(-2, 1)
        @test transform(p, MXR90) == Point(1, 2)
        @test transform(p, MYR90) == Point(-1, -2)
        @test transform(transform(p, MX), R90) == transform(p, MXR90)
        @test transform(transform(p, MY), R90) == transform(p, MYR90)
    end

    @testset "orientations compose in matrix order and do not commute" begin
        @test R90 * MX == MXR90
        @test MX * R90 == MYR90
        @test R90 * MX != MX * R90
    end

    @testset "compass names are not orientations" begin
        for name in (:N, :FE)
            @test_throws ArgumentError Orientation(name)
        end
        @test occursin("MXR90", errmsg(() -> Orientation(:N)))
        for name in ("N", "FE")
            @test_throws ArgumentError parse_floorplan("""
            floorplan:
              - layer: DIE
                contains:
                  - path: /A
                    orientation: $name
                    footprint: [0, 0, 1, 1]
            """)
        end
        for name in ("R0", "R90", "R180", "R270", "MX", "MY", "MXR90", "MYR90")
            fp = parse_floorplan("""
            floorplan:
              - layer: DIE
                contains:
                  - path: /A
                    orientation: $name
                    footprint: [0, 0, 1, 1]
            """)
            @test only(fp.layers[:DIE].contains).orientation == Orientation(Symbol(name))
        end
    end

    @testset "there are nine handles, and an unknown name is refused" begin
        @test collect(HANDLES) == [
            SOUTH_WEST, SOUTH, SOUTH_EAST, WEST, CENTRE, EAST, NORTH_WEST, NORTH, NORTH_EAST
        ]
        @test Handle(:SOUTH_EAST) == SOUTH_EAST
        @test_throws ArgumentError Handle(:MIDDLE)
        @test occursin("NORTH_EAST", errmsg(() -> Handle(:MIDDLE)))
    end

    @testset "a child's point p is origin + orientation(p) in its parent's frame" begin
        parent = Site()
        child = Site(;
            path="/X", footprint=AARect(1, 0, 2, 1), origin=(10, 0), orientation=R90
        )
        push!(parent, child)
        # Turned about the child's own (0, 0) first, then moved: not the other way round.
        @test extent(parent) == region((9, 1, 10, 2))
        @test child.origin == Point(10, 0)
    end

    @testset "one region value is different silicon under a different parent" begin
        shape = AARect(0, 0, 1, 1)
        top = Site()
        left = Site(; path="/L")
        right = Site(; path="/R", origin=(20, 0))
        push!(left, Site(; path="X", footprint=shape))
        push!(right, Site(; path="X", footprint=shape))
        push!(top, left)
        push!(top, right)
        @test extent(top) == region((0, 0, 1, 1), (20, 0, 21, 1))
    end

    @testset "extents of nested sites, each in its own frame" begin
        s = parts(parse_floorplan(nesting))
        @test extent(s.b) == region((0, 0, 4, 6))
        @test extent(s.d) == region((0, 0, 4, 6))
        @test extent(s.c) == region((0, 0, 4, 6))
        @test extent(s.a) == region((0, 0, 4, 6), (5, 0, 11, 4))
        @test extent(s.f) == region((0, 0, 8, 10))
        @test extent(s.e) == region((30, 0, 50, 30))
        @test extent(s.die) == region((0, 0, 50, 30))
        @test carry(extent(s.c), s.c) == region((5, 0, 11, 4))
    end

    @testset "a claim is the extent carried into the global frame" begin
        s = parts(parse_floorplan(nesting))
        @test carry(extent(s.a), s.a) == region((2, 2, 6, 8), (7, 2, 13, 6))
        @test carry(carry(extent(s.b), s.b), s.a) == region((2, 2, 6, 8))
        @test carry(carry(carry(extent(s.d), s.d), s.c), s.a) == region((7, 2, 13, 6))
        @test carry(carry(extent(s.f), s.f), s.e) == region((32, 2, 40, 12))
    end

    @testset "an absolute path must start with its base, segment by segment" begin
        fp = parse_floorplan(nesting)
        push!(parts(fp).a, Site(; path="/S0/C1/CORE_1", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(fp)
        @test occursin(
            "on layer `DIE`, `/S0/C1/CORE_1` does not start with `/S0/C0`, " *
            "the node named by the nearest site above it",
            errmsg(() -> validate_floorplan(fp)),
        )

        prefix = parse_floorplan(nesting)
        push!(parts(prefix).a, Site(; path="/S0/C00/X", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(prefix)

        inside = parse_floorplan(nesting)
        push!(parts(inside).a, Site(; path="/S0/C0/X", footprint=AARect(0, 0, 1, 1)))
        @test validate_floorplan(inside) === inside
    end

    @testset "an unbound site is passed over when finding the base" begin
        under_c = parse_floorplan(nesting)
        push!(parts(under_c).c, Site(; path="/S1/X", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(under_c)
        @test occursin("/S0/C0", errmsg(() -> validate_floorplan(under_c)))

        inside_c = parse_floorplan(nesting)
        push!(parts(inside_c).c, Site(; path="/S0/C0/X", footprint=AARect(0, 0, 1, 1)))
        @test validate_floorplan(inside_c) === inside_c

        under_e = parse_floorplan(nesting)
        push!(parts(under_e).e, Site(; path="/S2/X", footprint=AARect(0, 0, 1, 1)))
        @test validate_floorplan(under_e) === under_e
    end

    @testset "on one layer each node is named by at most one site" begin
        twice = parse_floorplan(nesting)
        push!(twice.layers[:DIE], Site(; path="/S0/C0", extent=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError validate_floorplan(twice)
        @test occursin(
            "on layer `DIE`, two sites name the node `/S0/C0`",
            errmsg(() -> validate_floorplan(twice)),
        )

        # `CORE_0` under A already names this node, relatively.
        spelled = parse_floorplan(nesting)
        push!(
            parts(spelled).a, Site(; path="/S0/C0/CORE_0", footprint=AARect(20, 20, 21, 21))
        )
        @test_throws ArgumentError validate_floorplan(spelled)

        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/C0
                extent: [0, 0, 5, 5]
              - path: /S0/C0
                extent: [6, 0, 9, 5]
        """)

        layers = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/C0
                extent: [0, 0, 5, 5]
          - layer: TOP
            contains:
              - path: /S0/C0
                extent: [0, 0, 5, 5]
        """)
        @test validate_floorplan(layers) === layers
    end

    @testset "an unbound site may not carry a footprint" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - extent: [30, 0, 50, 30]
                contains:
                  - footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(text)
        message = errmsg(() -> parse_floorplan(text))
        @test occursin("has a footprint and no `path:`", message)

        fp = ChipFloorplan()
        fp.layers[:DIE] = Site(; extent=AARect(0, 0, 10, 10))
        loose = Site(; footprint=AARect(0, 0, 1, 1))
        push!(fp.layers[:DIE], loose)
        @test !haspath(loose)
        @test_throws ArgumentError validate_floorplan(fp)
    end

    @testset "a finished site must state something" begin
        only_origin = """
        floorplan:
          - layer: DIE
            contains:
              - origin: [1, 1]
        """
        @test_throws ArgumentError parse_floorplan(only_origin)
        message = errmsg(() -> parse_floorplan(only_origin))
        for key in ("footprint", "extent", "contains", "from")
            @test occursin(key, message)
        end

        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/X
        """)

        # While it is built in Julia, a site may state nothing.
        fp = ChipFloorplan()
        fp.layers[:DIE] = Site(; extent=AARect(0, 0, 10, 10))
        push!(fp.layers[:DIE], Site())
        @test length(fp.layers[:DIE].contains) == 1
        @test_throws ArgumentError validate_floorplan(fp)
        @test_throws ArgumentError emit_floorplan(fp)

        each = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                footprint: [0, 0, 1, 1]
              - path: /B
                extent: [2, 0, 3, 1]
              - path: /C
                contains:
                  - path: X
                    footprint: [4, 0, 5, 1]
              - path: /D
                from: t
        templates:
          t:
            footprint: [0, 0, 1, 1]
        """)
        @test validate_floorplan(each) === each
    end

    @testset "a footprint on a node with children is not refused when read" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/C0
                footprint: [0, 0, 10, 10]
                contains:
                  - path: CORE_0
                    footprint: [0, 0, 1, 1]
        """)
        @test validate_floorplan(fp) === fp
    end

    @testset "a declared region is the extent, whatever the site holds" begin
        s = Site(; path="/G", extent=AARect(0, 0, 1, 1))
        push!(s, Site(; path="X", footprint=AARect(5, 5, 6, 6)))
        @test extent(s) == region((0, 0, 1, 1))
        leaf = Site(; path="/L", extent=AARect(0, 0, 9, 9), footprint=AARect(1, 1, 2, 2))
        @test extent(leaf) == region((0, 0, 9, 9))
    end

    @testset "extent boundingbox is the box around what is held, empty for nothing" begin
        empty = Site(; extent=:boundingbox)
        @test isempty(extent(empty))
        s = Site(; path="/G", extent=:boundingbox)
        push!(s, Site(; path="X", footprint=AARect(0, 0, 1, 1)))
        push!(s, Site(; path="Y", footprint=AARect(3, 2, 4, 5)))
        @test extent(s) == region((0, 0, 4, 5))
    end

    @testset "an undeclared extent is exactly what is held, empty for nothing" begin
        @test isempty(extent(Site()))
        group = Site(; origin=(10, 0))
        push!(group, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5)))
        push!(group, Site(; path="CORE_1", footprint=AARect(0, 0, 3, 5), origin=(4, 0)))
        @test extent(group) == region((0, 0, 3, 5), (4, 0, 7, 5))
        own = Site(; path="/L", footprint=AARect(0, 0, 2, 2))
        push!(own, Site(; path="X", footprint=AARect(5, 0, 6, 1)))
        @test extent(own) == region((0, 0, 2, 2), (5, 0, 6, 1))
        @test area(extent(own)) == 5
    end

    @testset "an extent follows every edit below the site" begin
        top = Site()
        middle = Site(; path="/M")
        push!(top, middle)
        @test isempty(extent(top))
        leaf = Site(; path="X", footprint=AARect(0, 0, 1, 1))
        push!(middle, leaf)
        @test extent(top) == region((0, 0, 1, 1))
        translate!(leaf, (2, 0))
        @test extent(top) == region((2, 0, 3, 1))
        boxed = Site(; extent=:boundingbox)
        push!(boxed, Site(; path="/A", footprint=AARect(0, 0, 1, 1)))
        push!(boxed, Site(; path="/B", footprint=AARect(4, 4, 5, 5)))
        @test extent(boxed) == region((0, 0, 5, 5))
    end

    @testset "an extent word other than boundingbox is refused" begin
        @test_throws ArgumentError Site(; extent=:bbox)
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                extent: box
        """)
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                extent: boundingbox
                contains:
                  - path: X
                    footprint: [0, 0, 1, 1]
        """)
        @test extent(only(fp.layers[:DIE].contains)) == region((0, 0, 1, 1))
    end

    @testset "a handle is read on the declared extent, else on the footprint" begin
        parent = Site(; extent=AARect(0, 0, 50, 50))
        declared = Site(;
            path="/X", extent=AARect(0, 0, 10, 10), footprint=AARect(2, 2, 4, 4)
        )
        push!(parent, declared; handle=NORTH_EAST, at=NORTH_EAST)
        @test declared.origin == Point(40, 40)
        bare = Site(; path="/Y", footprint=AARect(2, 2, 4, 4))
        push!(parent, bare; handle=NORTH_EAST, at=NORTH_EAST)
        @test bare.origin == Point(46, 46)
    end

    @testset "a handle names the same side of a part whichever way it faces" begin
        parent = Site(; extent=AARect(0, 0, 20, 20))
        turned = Site(; path="/T", footprint=AARect(0, 0, 4, 2), orientation=R90)
        push!(parent, turned; handle=SOUTH_WEST, at=SOUTH_WEST)
        @test turned.origin == Point(2, 0)
        @test boundingbox(carry(footprint(turned), turned)) == AARect(0, 0, 2, 4)
        flipped = Site(; path="/F", footprint=AARect(0, 0, 4, 2), orientation=MY)
        push!(parent, flipped; handle=SOUTH_WEST, at=SOUTH_WEST)
        @test flipped.origin == Point(4, 0)
        @test boundingbox(carry(footprint(flipped), flipped)) == AARect(0, 0, 4, 2)
    end

    @testset "a number offset is a clearance along the direction the handles name" begin
        parent = Site(; extent=AARect(0, 0, 40, 40))
        target = Site(; path="/T", footprint=AARect(0, 0, 10, 10), origin=(10, 10))
        push!(parent, target)
        part(p) = Site(; path=p, footprint=AARect(0, 0, 4, 2))

        east = part("/E")
        push!(parent, east; handle=SOUTH_WEST, of=target, at=SOUTH_EAST, offset=1)
        @test east.origin == Point(21, 10)

        # The other side changes the handles, not the sign.
        west = part("/W")
        push!(parent, west; handle=SOUTH_EAST, of=target, at=SOUTH_WEST, offset=1)
        @test west.origin == Point(5, 10)

        north = part("/N")
        push!(parent, north; handle=SOUTH_WEST, of=target, at=NORTH_WEST, offset=1)
        @test north.origin == Point(10, 21)

        south = part("/S")
        push!(parent, south; handle=NORTH, of=target, at=SOUTH, offset=2)
        @test south.origin == Point(13, 6)

        overlap = part("/O")
        push!(parent, overlap; handle=SOUTH_WEST, of=target, at=SOUTH_EAST, offset=-1)
        @test overlap.origin == Point(19, 10)
    end

    @testset "a number offset between handles naming no single direction is refused" begin
        parent = Site(; extent=AARect(0, 0, 40, 40))
        @test_throws ArgumentError push!(
            parent,
            Site(; path="/C", footprint=AARect(0, 0, 2, 2));
            handle=CENTRE,
            at=CENTRE,
            offset=1,
        )
        message = errmsg(
            () -> push!(
                parent,
                Site(; path="/D", footprint=AARect(0, 0, 2, 2));
                handle=SOUTH_WEST,
                at=NORTH_EAST,
                offset=1,
            ),
        )
        @test occursin("SOUTH_WEST", message)
        @test occursin("NORTH_EAST", message)
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            extent: [0, 0, 40, 40]
            contains:
              - path: /C
                origin: {handle: CENTRE, at: CENTRE, offset: 2}
                footprint: [0, 0, 2, 2]
        """)
    end

    @testset "a pair offset is a displacement in the parent's axes" begin
        parent = Site(; extent=AARect(0, 0, 10, 10))
        s = Site(; path="/C", footprint=AARect(0, 0, 2, 2))
        push!(parent, s; handle=CENTRE, at=CENTRE, offset=(1, -2))
        @test s.origin == Point(5, 2)
    end

    @testset "a template placed twice by handle, once mirrored, lands as described" begin
        fp = parse_floorplan(mirrored)
        die = fp.layers[:DIE]
        ccd_0 = bypath(die, "/S0/CCD_0")
        ccd_1 = bypath(die, "/S0/CCD_1")
        @test ccd_0.origin == Point(1, 1)
        @test ccd_1.origin == Point(31, 1)
        @test ccd_1.orientation == MY
        @test carry(extent(ccd_0), ccd_0) == region((1, 1, 15, 14.5))
        @test carry(extent(ccd_1), ccd_1) == region((17, 1, 31, 14.5))
    end

    @testset "the same placement built in Julia gives the same origins and document" begin
        ccd = Site(; name=:ccd, extent=AARect(0, 0, 14, 13.5))
        push!(ccd, Site(; path="CORE_0", footprint=AARect(0.2, 2.5, 3.2, 7.5)))
        push!(ccd, Site(; path="CORE_1", footprint=AARect(3.6, 2.5, 6.6, 7.5)))
        die = Site(; extent=AARect(0, 0, 40, 20))
        ccd_0 = Site(; from=ccd, path="/S0/CCD_0")
        push!(die, ccd_0; handle=SOUTH_WEST, at=SOUTH_WEST, offset=(1, 1))
        ccd_1 = Site(; from=ccd, path="/S0/CCD_1", orientation=MY)
        push!(die, ccd_1; handle=SOUTH_WEST, of=ccd_0, at=SOUTH_EAST, offset=2)
        @test ccd_0.origin == Point(1, 1)
        @test ccd_1.origin == Point(31, 1)
        fp = ChipFloorplan(; adjacency_distance=0.5)
        fp.layers[:DIE] = die
        @test emit_floorplan(fp) == roundtrip(mirrored)
    end

    @testset "siblings are placed in the order their of requires, however written" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /S0
                extent: [0, 0, 20, 10]
                contains:
                  - path: CORE_1
                    origin: {handle: WEST, of: CORE_0, at: EAST, offset: 1}
                    footprint: [0, 0, 4, 4]
                  - path: CORE_0
                    origin: [2, 3]
                    footprint: [0, 0, 4, 4]
        """)
        s0 = only(fp.layers[:DIE].contains)
        @test bypath(s0, "CORE_1").origin == Point(7, 3)

        reversed = parse_floorplan("""
        floorplan:
          - layer: DIE
            extent: [0, 0, 40, 20]
            contains:
              - path: /S0/CCD_1
                origin: {handle: SOUTH_WEST, of: /S0/CCD_0, at: SOUTH_EAST, offset: 2}
                orientation: MY
                from: ccd
              - path: /S0/CCD_0
                origin: {handle: SOUTH_WEST, at: SOUTH_WEST, offset: [1, 1]}
                from: ccd
        templates:
          ccd:
            extent: [0, 0, 14, 13.5]
        """)
        @test bypath(reversed.layers[:DIE], "/S0/CCD_1").origin == Point(31, 1)
    end

    @testset "siblings placed against each other in a cycle are refused" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                origin: {handle: WEST, of: /B, at: EAST}
                footprint: [0, 0, 1, 1]
              - path: /B
                origin: {handle: WEST, of: /A, at: EAST}
                footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(text)
        message = errmsg(() -> parse_floorplan(text))
        @test occursin("/A", message) && occursin("/B", message)
    end

    @testset "an of naming no sibling is refused, naming the siblings there are" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - path: /ALPHA
                footprint: [0, 0, 1, 1]
              - path: /BETA
                origin: {handle: WEST, of: /NOPE, at: EAST}
                footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(text)
        @test occursin("/ALPHA", errmsg(() -> parse_floorplan(text)))
    end

    @testset "a site with no box has no handles, and placing against it is refused" begin
        a = parts(parse_floorplan(nesting)).a
        s = Site(; path="X", footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError push!(a, s; handle=WEST, at=EAST)

        parent = Site(; extent=AARect(0, 0, 40, 40))
        # A box grown from what a site holds never counts.
        grown = Site(; path="/G", extent=:boundingbox)
        push!(grown, Site(; path="X", footprint=AARect(0, 0, 1, 1)))
        @test_throws ArgumentError push!(parent, grown; handle=WEST, at=WEST)
        push!(parent, grown)
        @test_throws ArgumentError push!(
            parent,
            Site(; path="/H", footprint=AARect(0, 0, 1, 1));
            handle=WEST,
            of=grown,
            at=EAST,
        )

        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            extent: [0, 0, 40, 40]
            contains:
              - path: /G
                origin: {handle: WEST, at: WEST}
                contains:
                  - path: X
                    footprint: [0, 0, 1, 1]
        """)
    end

    @testset "a handle placement is resolved once and does not follow its neighbour" begin
        parent = Site(; extent=AARect(0, 0, 40, 40))
        target = Site(; path="/T", footprint=AARect(0, 0, 10, 10))
        push!(parent, target)
        placed = Site(; path="/P", footprint=AARect(0, 0, 4, 2))
        push!(parent, placed; handle=WEST, of=target, at=EAST)
        @test placed.origin == Point(10, 4)
        translate!(target, (5, 0))
        @test placed.origin == Point(10, 4)
    end

    @testset "push! returns the parent and inserts the site itself, not a copy" begin
        parent = Site()
        s = Site(; path="/A", footprint=AARect(0, 0, 1, 1))
        @test push!(parent, s) === parent
        @test any(x -> x === s, parent.contains)
        translate!(s, (3, 0))
        @test extent(parent) == region((3, 0, 4, 1))
        boxed = Site(; extent=AARect(0, 0, 10, 10))
        t = Site(; path="/B", footprint=AARect(0, 0, 1, 1))
        @test push!(boxed, t; handle=CENTRE, at=CENTRE) === boxed
    end

    @testset "a placement shows its template's geometry in its own frame" begin
        core = Site(; name=:core, footprint=AARect(0, 0, 3, 5))
        placed = Site(; from=core, path="CORE_1", origin=(4, 0), orientation=R90)
        @test footprint(placed) == region((0, 0, 3, 5))
        @test extent(placed) == region((0, 0, 3, 5))
        @test haspath(core) == false
        @test haspath(placed) == true
        @test template(placed) === core
        @test template(core) === nothing
        @test geometry(placed) === core
        @test geometry(core) === core
        parent = Site()
        push!(parent, placed)
        @test extent(parent) == region((-1, 0, 4, 3))
    end

    @testset "a placement carries only a path, an origin and an orientation" begin
        t = Site(; name=:t, footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError Site(; from=t, footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError Site(; from=t, extent=AARect(0, 0, 1, 1))
        @test_throws ArgumentError Site(; from=t, subdivision=Subdivision(:grid_2x2))
        @test_throws ArgumentError Site(; from=t, vertical_coupling=2)
        @test template(Site(; from=t, path="/A", origin=(1, 1), orientation=R90)) === t

        placement(extra) =
            "floorplan:\n  - layer: DIE\n    contains:\n      - path: /A\n" *
            "        from: t\n        $extra\ntemplates:\n  t:\n" *
            "    footprint: [0, 0, 1, 1]\n"
        for extra in (
            "footprint: [0, 0, 1, 1]",
            "extent: [0, 0, 1, 1]",
            "subdivision: grid_2x2",
            "vertical_coupling: 2",
        )
            @test_throws ArgumentError parse_floorplan(placement(extra))
        end
        message = errmsg(() -> parse_floorplan(placement("footprint: [0, 0, 1, 1]")))
        @test occursin("footprint", message)
        with_contains = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: t
                contains:
                  - path: X
                    footprint: [0, 0, 1, 1]
        templates:
          t:
            footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(with_contains)
    end

    @testset "a template may not write a path, an origin or an orientation" begin
        for (key, value) in (("path", "X"), ("origin", "[1, 1]"), ("orientation", "R90"))
            text = """
            floorplan:
              - layer: DIE
                contains:
                  - path: /A
                    from: ccd
            templates:
              ccd:
                $key: $value
                footprint: [0, 0, 1, 1]
            """
            @test_throws ArgumentError parse_floorplan(text)
            message = errmsg(() -> parse_floorplan(text))
            @test occursin("ccd", message)
            @test occursin(key, message)
        end
    end

    @testset "a from naming no template is refused, naming it" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: nosuch
        templates:
          ccd:
            footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(text)
        @test occursin("nosuch", errmsg(() -> parse_floorplan(text)))
    end

    @testset "a template placed inside itself, however deeply, is refused" begin
        deep = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: alpha
        templates:
          alpha:
            contains:
              - path: INNER
                from: beta
          beta:
            contains:
              - path: INNER
                from: alpha
        """
        @test_throws ArgumentError parse_floorplan(deep)
        message = errmsg(() -> parse_floorplan(deep))
        @test occursin("alpha", message) && occursin("beta", message)
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: selfish
        templates:
          selfish:
            from: selfish
        """)
    end

    @testset "a template may itself be a placement of another template" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: big
        templates:
          core:
            footprint: [0, 0, 3, 5]
          big:
            from: core
        """)
        a = only(fp.layers[:DIE].contains)
        @test footprint(a) == region((0, 0, 3, 5))
        @test template(a) !== nothing
        @test geometry(a) === template(template(a))
        @test roundtrip(emit_floorplan(fp)) == emit_floorplan(fp)
        @test footprint(only(parse_floorplan(emit_floorplan(fp)).layers[:DIE].contains)) ==
            region((0, 0, 3, 5))
    end

    @testset "paths inside a template are named from each placement" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - path: /S0/CCD_0
                from: ccd
              - path: /S0/CCD_1
                origin: [20, 0]
                from: ccd
        templates:
          ccd:
            contains:
              - path: CORE_0
                footprint: [0, 0, 1, 1]
        """
        fp = parse_floorplan(text)
        @test validate_floorplan(fp) === fp
        push!(
            fp.layers[:DIE], Site(; path="/S0/CCD_0/CORE_0", footprint=AARect(40, 0, 41, 1))
        )
        @test_throws ArgumentError validate_floorplan(fp)
        @test occursin("/S0/CCD_0/CORE_0", errmsg(() -> validate_floorplan(fp)))
    end

    @testset "editing inside a placement gives it its own copy, sparing the template" begin
        t = Site(; name=:ccd, extent=AARect(0, 0, 10, 10))
        push!(t, Site(; path="CORE_0", footprint=AARect(0, 0, 2, 2)))
        p1 = Site(; from=t, path="/S0/A")
        p2 = Site(; from=t, path="/S0/B")
        push!(p1, Site(; path="CORE_1", footprint=AARect(3, 0, 5, 2)))
        @test template(p1) === nothing
        @test length(p1.contains) == 2
        @test all(c -> c !== only(t.contains), p1.contains)
        @test extent(p1) == region((0, 0, 10, 10))
        @test length(t.contains) == 1
        @test template(p2) === t
        @test extent(p2) == region((0, 0, 10, 10))
    end

    @testset "scaling a placement, or a site above one, gives it its own copy" begin
        t = Site(; name=:ccd, extent=AARect(0, 0, 10, 10))
        p = Site(; from=t, path="/S0/A")
        other = Site(; from=t, path="/S0/B")
        scale!(p, 2)
        @test template(p) === nothing
        @test extent(p) == region((-5, -5, 15, 15))
        @test extent(t) == region((0, 0, 10, 10))
        @test template(other) === t

        unit = Site(; extent=AARect(0, 0, 40, 40))
        inner = Site(; from=t, path="/S0/C")
        push!(unit, inner)
        scale!(unit, 2; about=SOUTH_WEST)
        @test template(inner) === nothing
        @test extent(inner) == region((0, 0, 20, 20))
        @test extent(t) == region((0, 0, 10, 10))
    end

    @testset "moving, turning or binding a placement keeps it a placement" begin
        t = Site(; name=:t, footprint=AARect(0, 0, 1, 1))
        p = Site(; from=t, path="/S0/X")
        translate!(p, (1, 1))
        @test template(p) === t
        orient!(p, R90)
        @test template(p) === t
        transform!(p, MX)
        @test template(p) === t
        bind!(p, "/S0/Y")
        @test template(p) === t
        bind!(p, nothing)
        @test template(p) === t
    end

    @testset "a placement follows edits to its template" begin
        t = Site(; name=:grow)
        push!(t, Site(; path="A", footprint=AARect(0, 0, 1, 1)))
        p = Site(; from=t, path="/S0/X")
        @test extent(p) == region((0, 0, 1, 1))
        push!(t, Site(; path="B", footprint=AARect(2, 0, 3, 1)))
        @test extent(p) == region((0, 0, 1, 1), (2, 0, 3, 1))
    end

    @testset "bind! gives, replaces and removes a site's path" begin
        s = Site(; footprint=AARect(0, 0, 4, 22))
        @test !haspath(s)
        @test bind!(s, "/S0/HBM_0") === s
        @test haspath(s)
        @test s.path == NodePath("/S0/HBM_0")
        bind!(s, :CORE_0)
        @test s.path == NodePath("CORE_0")
        @test !s.path.absolute
        bind!(s, NodePath("/A"))
        @test s.path == NodePath("/A")
        @test !haspath(bind!(s, nothing))
        @test_throws ArgumentError bind!(s, "")
    end

    @testset "an empty path, or one with an empty segment, is refused" begin
        @test_throws ArgumentError Site(; path="")
        @test_throws ArgumentError Site(; path="A//B")
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: "A//B"
                footprint: [0, 0, 1, 1]
        """)
    end

    @testset "translate! moves only the origin" begin
        s = Site(; path="/A", footprint=AARect(0, 0, 1, 1), origin=(1, 2), orientation=R90)
        @test translate!(s, (3, -1)) === s
        @test s.origin == Point(4, 1)
        translate!(s, Point(1, 1))
        @test s.origin == Point(5, 2)
        @test s.orientation == R90
        @test footprint(s) == region((0, 0, 1, 1))
    end

    @testset "orient! replaces the orientation and leaves the origin" begin
        s = Site(; path="/A", footprint=AARect(0, 0, 1, 1), origin=(3, 4))
        @test orient!(s, R90) === s
        orient!(s, MX)
        @test s.orientation == MX
        @test s.origin == Point(3, 4)
    end

    @testset "transform! composes on top of the orientation, about a chosen point" begin
        core = Site(; footprint=AARect(0, 0, 4, 2), origin=(10, 10))
        @test transform!(core, R90; about=CENTRE) === core
        @test core.origin == Point(13, 9)
        @test core.orientation == R90
        transform!(core, R90; about=CENTRE)
        @test core.orientation == R180

        s = Site(; path="/A", footprint=AARect(0, 0, 1, 1), origin=(3, 4), orientation=MX)
        transform!(s, R90)
        @test s.orientation == R90 * MX
        @test s.origin == Point(3, 4)

        @test_throws ArgumentError transform!(Site(; path="/B"), R90; about=CENTRE)
    end

    @testset "scale! resizes what a site holds and leaves its own origin" begin
        unit = Site(; extent=AARect(0, 0, 10, 10), origin=(5, 5))
        core = Site(; footprint=AARect(0, 0, 2, 2), origin=(4, 4))
        next = Site(; footprint=AARect(0, 0, 2, 2), origin=(7, 4))
        push!(unit, core)
        push!(unit, next)
        @test scale!(unit, 2; about=SOUTH_WEST) === unit
        @test core.origin == Point(8, 8)
        @test footprint(core) == region((0, 0, 4, 4))
        # A clearance of one becomes one of two.
        @test next.origin == Point(14, 8)
        @test unit.origin == Point(5, 5)
        @test extent(unit) == region((0, 0, 20, 20))
        @test_throws ArgumentError scale!(Site(; extent=AARect(0, 0, 1, 1)), 0)
        @test_throws ArgumentError scale!(Site(; extent=AARect(0, 0, 1, 1)), -1)
        @test_throws ArgumentError scale!(Site(; path="/X"), 2; about=NORTH)
    end

    @testset "a layer's root has no path, origin or orientation" begin
        for root in (
            Site(; path="/S0", extent=AARect(0, 0, 5, 5)),
            Site(; origin=(1, 0), extent=AARect(0, 0, 5, 5)),
            Site(; orientation=R90, extent=AARect(0, 0, 5, 5)),
        )
            fp = ChipFloorplan()
            fp.layers[:DIE] = root
            @test_throws ArgumentError validate_floorplan(fp)
            @test occursin("DIE", errmsg(() -> validate_floorplan(fp)))
            @test_throws ArgumentError emit_floorplan(fp)
        end
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - layer: DIE
            path: /S0
            extent: [0, 0, 5, 5]
        """)
    end

    @testset "a layer's subdivision cuts its outline, and is refused beside footprints" begin
        sink = """
        floorplan:
          - layer: SINK
            extent: [0, 0, 10, 10]
            subdivision: grid_2x2
            contains:
              - extent: [0, 0, 5, 5]
        """
        fp = parse_floorplan(sink)
        @test validate_floorplan(fp) === fp
        @test occursin("subdivision", roundtrip(sink))
        @test roundtrip(roundtrip(sink)) == roundtrip(sink)

        direct = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 10, 10]
            subdivision: grid_2x2
            contains:
              - path: /S0
                footprint: [0, 0, 1, 1]
        """
        nested = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 10, 10]
            subdivision: grid_2x2
            contains:
              - extent: [0, 0, 5, 5]
                contains:
                  - path: /S0
                    footprint: [0, 0, 1, 1]
        """
        # A subdivision is not inherited, so on a layer with footprints the layer's cuts nothing.
        for text in (direct, nested)
            @test occursin(
                "has a subdivision and footprints", errmsg(() -> parse_floorplan(text))
            )
        end
        # An unbound site with a subdivision and no footprint would cut nothing.
        idle = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 10, 10]
            contains:
              - extent: [0, 0, 5, 5]
                subdivision: grid_2x2
        """
        @test_throws ArgumentError parse_floorplan(idle)
        @test occursin("cuts nothing", errmsg(() -> parse_floorplan(idle)))
    end

    @testset "one site object in two places, or holding itself, is refused" begin
        fp = ChipFloorplan()
        die = fp.layers[:DIE] = Site(; extent=AARect(0, 0, 10, 10))
        shared = Site(; path="/S0/X", footprint=AARect(0, 0, 1, 1))
        group = Site(; extent=AARect(5, 5, 9, 9))
        push!(die, shared)
        push!(die, group)
        push!(group, shared)
        @test_throws ArgumentError validate_floorplan(fp)

        own = ChipFloorplan()
        a = Site(; path="/A", extent=AARect(0, 0, 1, 1))
        own.layers[:DIE] = Site(; extent=AARect(0, 0, 10, 10))
        push!(own.layers[:DIE], a)
        push!(a, a)
        @test_throws ArgumentError validate_floorplan(own)

        deep = ChipFloorplan()
        outer = Site(; path="/A", extent=AARect(0, 0, 1, 1))
        inner = Site(; path="B", extent=AARect(0, 0, 1, 1))
        deep.layers[:DIE] = Site(; extent=AARect(0, 0, 10, 10))
        push!(deep.layers[:DIE], outer)
        push!(outer, inner)
        push!(inner, outer)
        @test_throws ArgumentError validate_floorplan(deep)
    end

    @testset "layers are checked in the order of their names" begin
        fp = ChipFloorplan()
        fp.layers[:B_LAYER] = Site(; extent=AARect(0, 0, 1, 1))
        fp.layers[:A_LAYER] = Site(; extent=AARect(0, 0, 1, 1))
        push!(fp.layers[:B_LAYER], Site())
        push!(fp.layers[:A_LAYER], Site())
        message = errmsg(() -> validate_floorplan(fp))
        @test occursin("A_LAYER", message)
        @test !occursin("B_LAYER", message)
    end

    @testset "floorplan settings are read, stored and written back" begin
        text = """
        vocabulary:
          adjacency_distance: 0.5
          tolerance: 0.001
        floorplan:
          - layer: DIE
            extent: [0, 0, 1, 1]
        """
        fp = parse_floorplan(text)
        @test fp.adjacency_distance == 0.5
        @test fp.tolerance == 0.001
        written = emit_floorplan(fp)
        @test occursin("adjacency_distance: 0.5", written)
        @test occursin("tolerance: 0.001", written)
        again = parse_floorplan(written)
        @test again.adjacency_distance == 0.5
        @test again.tolerance == 0.001

        zero = parse_floorplan("""
        vocabulary:
          adjacency_distance: 0
          tolerance: 0
        """)
        @test zero.adjacency_distance == 0
        @test zero.tolerance == 0
    end

    @testset "left-out settings mean no limit and no tolerance, and are not written" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            extent: [0, 0, 1, 1]
        """)
        @test fp.adjacency_distance == Inf
        @test fp.tolerance === nothing
        @test ChipFloorplan().adjacency_distance == Inf
        @test ChipFloorplan().tolerance === nothing
        written = emit_floorplan(fp)
        @test !occursin("vocabulary", written)
        @test !occursin("adjacency_distance", written)
        @test !occursin("tolerance", written)
    end

    @testset "a negative or NaN setting is refused" begin
        @test_throws ArgumentError ChipFloorplan(; adjacency_distance=-1)
        @test_throws ArgumentError ChipFloorplan(; tolerance=-1)
        @test_throws ArgumentError ChipFloorplan(; adjacency_distance=NaN)
        @test_throws ArgumentError ChipFloorplan(; tolerance=NaN)
        for key in ("adjacency_distance", "tolerance")
            text = """
            vocabulary:
              $key: -0.5
            """
            @test_throws ArgumentError parse_floorplan(text)
            @test occursin("-0.5", errmsg(() -> parse_floorplan(text)))
        end
        @test_throws ArgumentError parse_floorplan("""
        vocabulary:
          tolerance: small
        """)
    end

    @testset "vertical coupling defaults to one, and may not be negative" begin
        fp = parse_floorplan("""
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                vertical_coupling: 1
                footprint: [0, 0, 1, 1]
              - path: /B
                vertical_coupling: 2.5
                footprint: [2, 0, 3, 1]
        """)
        written = emit_floorplan(fp)
        @test count("vertical_coupling", written) == 1
        @test occursin("vertical_coupling: 2.5", written)
        @test roundtrip(written) == written
        @test_throws ArgumentError Site(; path="/A", vertical_coupling=-1)
        negative = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                vertical_coupling: -2
                footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(negative)
        @test occursin("-2", errmsg(() -> parse_floorplan(negative)))
    end

    @testset "sections may come in any order, and any may be left out" begin
        fp = parse_floorplan("""
        templates:
          t:
            footprint: [0, 0, 1, 1]
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: t
        vocabulary:
          tolerance: 0.1
        """)
        @test footprint(only(fp.layers[:DIE].contains)) == region((0, 0, 1, 1))
        @test fp.tolerance == 0.1
        settings_only = parse_floorplan("""
        vocabulary:
          tolerance: 0.1
        """)
        @test isempty(settings_only.layers)
        layers_only = parse_floorplan("""
        floorplan:
          - layer: DIE
            extent: [0, 0, 1, 1]
        """)
        @test collect(keys(layers_only.layers)) == [:DIE]
    end

    @testset "an unknown section or key is refused, naming the keys there are" begin
        cases = (
            (
                """
                floorplans:
                  - layer: DIE
                """,
                "floorplans",
                ("floorplan", "templates", "vocabulary"),
            ),
            (
                """
                vocabulary:
                  tolerence: 0.1
                """,
                "tolerence",
                ("tolerance", "adjacency_distance"),
            ),
            (
                """
                floorplan:
                  - layer: DIE
                    extnt: [0, 0, 1, 1]
                """,
                "extnt",
                ("extent", "contains"),
            ),
            (
                """
                floorplan:
                  - layer: DIE
                    contains:
                      - path: /A
                        footprnt: [0, 0, 1, 1]
                """,
                "footprnt",
                ("footprint", "origin"),
            ),
            (
                """
                floorplan:
                  - layer: DIE
                    extent: [0, 0, 9, 9]
                    contains:
                      - path: /A
                        origin: {handle: WEST, at: WEST, ofset: 1}
                        footprint: [0, 0, 1, 1]
                """,
                "ofset",
                ("offset", "handle"),
            ),
        )
        for (text, refused, known) in cases
            @test_throws ArgumentError parse_floorplan(text)
            message = errmsg(() -> parse_floorplan(text))
            @test occursin(refused, message)
            for key in known
                @test occursin(key, message)
            end
        end
    end

    @testset "an unknown key on a placed template is refused; an unplaced one is not read" begin
        unplaced = """
        templates:
          t:
            footprnt: [0, 0, 1, 1]
        """
        placed = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                from: t
        templates:
          t:
            extent: [0, 0, 1, 1]
            footprnt: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(placed)
        @test occursin("footprnt", errmsg(() -> parse_floorplan(placed)))
        @test occursin("footprint", errmsg(() -> parse_floorplan(placed)))
        # A template nothing places is not read, so not checked, and not written back.
        @test emit_floorplan(parse_floorplan(unplaced)) ==
            emit_floorplan(parse_floorplan(""))
    end

    @testset "a key written twice is refused, and so is overriding a merged key" begin
        twice = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                footprint: [0, 0, 1, 1]
                footprint: [0, 0, 2, 2]
        """
        @test_throws ArgumentError parse_floorplan(twice)
        @test occursin("footprint", errmsg(() -> parse_floorplan(twice)))
        @test_throws ArgumentError parse_floorplan("""
        templates:
          base: &base
            footprint: [0, 0, 1, 1]
          other:
            <<: *base
            footprint: [0, 0, 2, 2]
        """)
    end

    @testset "a layer written twice, or with no layer key, is refused" begin
        twice = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 1, 1]
          - layer: DIE
            extent: [0, 0, 2, 2]
        """
        @test_throws ArgumentError parse_floorplan(twice)
        @test occursin("DIE", errmsg(() -> parse_floorplan(twice)))
        @test_throws ArgumentError parse_floorplan("""
        floorplan:
          - extent: [0, 0, 1, 1]
        """)
    end

    @testset "a name written as a bare boolean is refused, and quoted it is a name" begin
        bare = """
        floorplan:
          - layer: true
            extent: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(bare)
        @test occursin("boolean", lowercase(errmsg(() -> parse_floorplan(bare))))
        quoted = parse_floorplan("""
        floorplan:
          - layer: "true"
            extent: [0, 0, 1, 1]
        """)
        @test haskey(quoted.layers, Symbol("true"))
    end

    @testset "a value that does not read as its key's is refused, naming the key" begin
        site(line) = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 9, 9]
            contains:
              - path: /A
                footprint: [0, 0, 1, 1]
                $line
        """
        cases = (
            ("origin: [1, 2, 3]", "origin"),
            ("orientation: R45", "orientation"),
            ("vertical_coupling: lots", "vertical_coupling"),
            ("subdivision: [1, 2]", "subdivision"),
        )
        for (line, key) in cases
            @test_throws ArgumentError parse_floorplan(site(line))
            @test occursin(key, errmsg(() -> parse_floorplan(site(line))))
        end
        @test occursin("R45", errmsg(() -> parse_floorplan(site("orientation: R45"))))
        bad_region = """
        floorplan:
          - layer: DIE
            contains:
              - path: /A
                footprint: [0, 0, 1]
        """
        @test_throws ArgumentError parse_floorplan(bad_region)
        @test occursin("footprint", errmsg(() -> parse_floorplan(bad_region)))
        bad_handle = """
        floorplan:
          - layer: DIE
            extent: [0, 0, 9, 9]
            contains:
              - path: /A
                origin: {handle: MIDDLE, at: WEST}
                footprint: [0, 0, 1, 1]
        """
        @test_throws ArgumentError parse_floorplan(bad_handle)
        @test occursin("MIDDLE", errmsg(() -> parse_floorplan(bad_handle)))
    end

    @testset "a document that is not a mapping of sections is refused" begin
        @test_throws ArgumentError parse_floorplan("- a\n- b\n")
        @test_throws ArgumentError parse_floorplan("floorplan: 5\n")
    end

    @testset "read, written, read and written again gives the same text" begin
        for text in (nesting, mirrored)
            written = emit_floorplan(parse_floorplan(text))
            @test emit_floorplan(parse_floorplan(written)) == written
        end
    end

    @testset "a floorplan writes back to the same text on a second round" begin
        for text in (nesting, mirrored)
            once = roundtrip(text)
            @test roundtrip(once) == once
        end
    end

    @testset "a handle placement is written back as the origin it resolved to" begin
        written = roundtrip(mirrored)
        expected = """
              - path: /S0/CCD_0
                origin: [1, 1]
                from: ccd
              - path: /S0/CCD_1
                origin: [31, 1]
                orientation: MY
                from: ccd
        """
        @test occursin(expected, written)
        @test !occursin("handle", written)
        @test !occursin("SOUTH_WEST", written)
    end

    @testset "writing drops comments and every default" begin
        written = roundtrip("""
        # a note on the whole document
        floorplan:
          - layer: DIE   # a note on the layer
            extent: [0, 0, 10, 10]
            contains:
              - origin: [0, 0]
                orientation: R0
                contains:
                  - path: /S0/X
                    origin: [0, 0]
                    orientation: R0
                    vertical_coupling: 1
                    footprint: [0, 0, 1, 1]
        """)
        @test !occursin("#", written)
        @test !occursin("origin", written)
        @test !occursin("orientation", written)
        @test !occursin("R0", written)
        @test !occursin("vertical_coupling", written)
        @test count("path:", written) == 1
    end

    @testset "sections, layers and templates are written in a fixed order" begin
        written = roundtrip("""
        templates:
          zeta:
            footprint: [0, 0, 1, 1]
          alpha:
            footprint: [0, 0, 1, 1]
        floorplan:
          - layer: Z_TOP
            contains:
              - path: /A
                from: zeta
          - layer: A_BASE
            contains:
              - path: /A
                from: alpha
        vocabulary:
          tolerance: 0.1
        """)
        position(s) = first(findfirst(s, written))
        @test position("vocabulary:") < position("floorplan:") < position("templates:")
        @test position("A_BASE") < position("Z_TOP")
        @test position("alpha:") < position("zeta:")
    end

    @testset "a region is written as its canonical rectangles" begin
        fp = ChipFloorplan()
        die = fp.layers[:DIE_0] = Site(; extent=AARect(0, 0, 8, 8))
        push!(die, Site(; path="/S0/CORE_0", footprint=AARect(0, 0, 3, 5)))
        @test strip(emit_floorplan(fp)) == strip("""
        floorplan:
          - layer: DIE_0
            extent: [0, 0, 8, 8]
            contains:
              - path: /S0/CORE_0
                footprint: [0, 0, 3, 5]
        """)
        l_shape = roundtrip("""
        floorplan:
          - layer: DIE
            contains:
              - path: /L
                footprint: [[0, 0, 2, 6], [2, 0, 5, 8], [5, 0, 8, 8]]
        """)
        @test occursin("[0, 0, 2, 6]", l_shape)
        @test occursin("[2, 0, 8, 8]", l_shape)
        @test !occursin("[2, 0, 5, 8]", l_shape)
    end

    @testset "an extent is written as declared, so a computed one still follows" begin
        text = """
        floorplan:
          - layer: DIE
            contains:
              - path: /G
                extent: boundingbox
                contains:
                  - path: X
                    footprint: [0, 0, 1, 1]
              - path: /H
                contains:
                  - path: Y
                    footprint: [5, 5, 6, 6]
        """
        written = roundtrip(text)
        @test occursin("extent: boundingbox", written)
        @test count("extent:", written) == 1
        again = parse_floorplan(written)
        g = bypath(again.layers[:DIE], "/G")
        push!(g, Site(; path="Z", footprint=AARect(3, 3, 4, 4)))
        @test extent(g) == region((0, 0, 4, 4))
        h = bypath(again.layers[:DIE], "/H")
        push!(h, Site(; path="W", footprint=AARect(7, 5, 8, 6)))
        @test extent(h) == region((5, 5, 6, 6), (7, 5, 8, 6))
    end

    @testset "nesting and relative paths survive a round trip" begin
        s = parts(parse_floorplan(roundtrip(nesting)))
        @test s.b.path == NodePath("CORE_0")
        @test !s.b.path.absolute
        @test s.d.path == NodePath("CORE_1")
        @test !haspath(s.c)
        @test s.c.orientation == R90
        @test s.f.origin == Point(32, 2)
    end

    @testset "writing refuses what could not be read back" begin
        layer(site) = begin
            fp = ChipFloorplan()
            fp.layers[:DIE] = Site(; extent=AARect(0, 0, 50, 50))
            push!(fp.layers[:DIE], site)
            fp
        end
        nameless = Site(; footprint=AARect(0, 0, 1, 1))
        @test_throws ArgumentError emit_floorplan(layer(Site(; from=nameless, path="/X")))

        one_ccd = Site(; name=:ccd, footprint=AARect(0, 0, 1, 1))
        other_ccd = Site(; name=:ccd, footprint=AARect(0, 0, 2, 2))
        both = layer(Site(; from=one_ccd, path="/X"))
        push!(both.layers[:DIE], Site(; from=other_ccd, path="/Y", origin=(10, 0)))
        @test_throws ArgumentError emit_floorplan(both)

        for key in ((; path="CORE"), (; origin=(1, 1)), (; orientation=R90))
            carrying = Site(; name=:t, footprint=AARect(0, 0, 1, 1), key...)
            @test_throws ArgumentError emit_floorplan(
                layer(Site(; from=carrying, path="/Z"))
            )
        end

        coupled = ChipFloorplan()
        coupled.layers[:DIE] = Site(; extent=AARect(0, 0, 5, 5), vertical_coupling=2)
        @test_throws ArgumentError emit_floorplan(coupled)

        placed = ChipFloorplan()
        placed.layers[:DIE] = Site(; from=Site(; name=:t, extent=AARect(0, 0, 5, 5)))
        @test_throws ArgumentError emit_floorplan(placed)
    end

    @testset "a file reads as its text does, and a missing file is a SystemError" begin
        mktempdir() do dir
            file = joinpath(dir, "floorplan.yaml")
            write(file, mirrored)
            @test emit_floorplan(load_floorplan(file)) == roundtrip(mirrored)
            @test_throws SystemError load_floorplan(joinpath(dir, "missing.yaml"))
        end
    end
end

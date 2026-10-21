# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test
using Aqua
using JET

# `CalvanaEngine` exports only the chip document's entry names, so the test files reach the
# rest the way a user does. Imported once here because every included file runs in `Main`.
using CalvanaEngine.Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModel,
    VoltageDomain,
    declare!
using CalvanaEngine.Paths: NodePath
using CalvanaEngine.Tree:
    NodeKind,
    Selection,
    add_node!,
    resolved_attribute,
    clock_domain,
    define_domain!,
    resolve_node,
    select,
    voltage_domain
using CalvanaEngine.Description: Grammar
using CalvanaEngine.Format: emit_config, parse_config
using CalvanaEngine: Format
using CalvanaEngine.Geometry: AARect, AARegion, R90
using CalvanaEngine.Floorplan: ChipFloorplan, Site, Subdivision

# Helpers shared by the test files. Every file is included into `Main`, so a helper defined in
# two files is one function defined twice, and Julia warns that the second overwrites the first.

"""Node names of a selection result, for terse assertions."""
_names(result) = [String(node.name) for node in result]

"""A region of one rectangle, for tests that do not care what shape it is."""
_box(west, south, east, north) = AARegion(AARect(west, south, east, north))

# A die of six regions over a heatsink of four quarters under the ambient, for the facing and
# overlap tests: the first two cores, one whole and one cut in four, then a memory stack two
# units further east.

"""The die: six regions on one plane."""
function _die()
    return [
        _box(1, 1, 5, 7),
        _box(6, 1, 8, 4),
        _box(8, 1, 10, 4),
        _box(6, 4, 8, 7),
        _box(8, 4, 10, 7),
        _box(12, 1, 19, 9),
    ]
end

"""The heatsink under the die: four quarters."""
function _heatsink()
    return [_box(0, 0, 10, 5), _box(10, 0, 20, 5), _box(0, 5, 10, 10), _box(10, 5, 20, 10)]
end

"""A layer's root big enough that nothing in these tests runs out of room."""
_plane() = Site(; extent=AARect(0, 0, 50, 30))

"""A floorplan holding `root` as its one layer, `DIE`."""
_one_layer(root) = ChipFloorplan(; layers=Dict(:DIE => root))

# The worked example: one layer, a chiplet holding one core directly and one inside an
# unbound frame, and a memory stack inside an unbound outline.
#
#   DIE, extent [0, 0, 50, 30]
#   ├── A  /S0/C0 at (2, 2)
#   │   ├── B  CORE_0, footprint [0, 0, 4, 6]
#   │   └── C  unbound, at (11, 0), turned R90
#   │       └── D  CORE_1, footprint [0, 0, 4, 6]
#   └── E  unbound, extent [30, 0, 50, 30]
#       └── F  /S1/HBM_0 at (32, 2), footprint [0, 0, 8, 10]
"""
    _example() -> (ChipFloorplan, NamedTuple)

Return the worked example's floorplan and its sites by letter.
"""
function _example()
    die = Site(; extent=AARect(0, 0, 50, 30))
    a = Site(; path="/S0/C0", origin=(2, 2))
    b = Site(; path="CORE_0", footprint=AARect(0, 0, 4, 6))
    c = Site(; origin=(11, 0), orientation=R90)
    d = Site(; path="CORE_1", footprint=AARect(0, 0, 4, 6))
    e = Site(; extent=AARect(30, 0, 50, 30))
    f = Site(; path="/S1/HBM_0", origin=(32, 2), footprint=AARect(0, 0, 8, 10))
    push!(c, d)
    push!(a, b)
    push!(a, c)
    push!(e, f)
    push!(die, a)
    push!(die, e)
    floorplan = ChipFloorplan()
    floorplan.layers[:DIE] = die
    return floorplan, (; die, a, b, c, d, e, f)
end

# Every `test_*.jl` below this directory, deepest paths included.
function _test_files()
    found = String[]
    for (root, _, files) in walkdir(@__DIR__)
        for file in files
            startswith(file, "test_") && endswith(file, ".jl") || continue
            push!(found, joinpath(root, file))
        end
    end
    return found
end

@testset "CalvanaEngine.jl" begin
    @testset "Code quality (Aqua.jl)" begin
        Aqua.test_all(CalvanaEngine)
    end
    @testset "Code linting (JET.jl)" begin
        # Two passes, each blind to what the other sees. The first reports problems raised in
        # the package's own lines, such as a call with no matching method; the second, an
        # undefined name or a misspelt field, which fails inside Base and the first filters
        # out. Unfiltered, JET also analyses every method at its declared argument types and
        # reports errors deep inside Base on paths no value can take, which change with each
        # new dependency and Julia release.
        JET.test_package(CalvanaEngine; target_modules=(CalvanaEngine,))
        JET.test_package(CalvanaEngine; mode=:typo)
    end
    # Every `test_*.jl` under this directory runs, discovered rather than listed: a listing
    # is a second place to edit when a file is added, and forgetting it fails silently, since
    # the new file simply never runs. Sorted so the order is the same on every machine.
    for path in sort!(_test_files())
        @testset "$(relpath(path, @__DIR__))" begin
            include(path)
        end
    end
end

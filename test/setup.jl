# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# What every test file shares: the names it imports and the helpers it calls. `runtests.jl`
# loads this file into each test file's module before the file runs, and each file runs in a
# module of its own, so nothing one test file defines reaches another.

using CalvanaEngine

# `CalvanaEngine` exports only the chip document's and the run's entry names, so the test files
# reach the rest the way a user does.
using CalvanaEngine.Vocabulary:
    AbstractTypedSymbol,
    ChipVocabulary,
    Class,
    ClockDomain,
    PowerModelType,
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

# Helpers shared by the test files.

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

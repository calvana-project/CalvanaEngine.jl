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
    Subdivision,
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
using CalvanaEngine.Geometry: AARect, AARegion
using CalvanaEngine.Floorplan: ChipFloorplan, Site

# Helpers shared by the test files. Every file is included into `Main`, so a helper defined in
# two files is one function defined twice, and Julia warns that the second overwrites the first.

"""Node names of a selection result, for terse assertions."""
_names(result) = [String(node.name) for node in result]

"""A region of one rectangle, for tests that do not care what shape it is."""
_box(west, south, east, north) = AARegion(AARect(west, south, east, north))

"""A layer's root big enough that nothing in these tests runs out of room."""
_plane() = Site(; extent=AARect(0, 0, 50, 30))

"""A floorplan holding `root` as its one layer, `DIE`."""
_one_layer(root) = ChipFloorplan(; layers=Dict(:DIE => root))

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
        JET.test_package(CalvanaEngine)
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

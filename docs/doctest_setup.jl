# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# `CalvanaEngine` exports only the chip document's and the run's entry names, so the examples
# import the rest the way a user does. Keep this list in step with what the docstrings actually use, and
# with `docs/src/index.md` §Running the examples, which shows the same lines to a reader: change
# the two together.
#
# This lives in its own file because `doctest(CalvanaEngine)` on a bare REPL applies no setup
# at all: without it every example that uses an unexported name fails with `UndefVarError`,
# which looks like a broken docstring rather than a missing import. `make.jl` and
# `doctests.jl` both include this, so the two cannot drift.

using CalvanaEngine
using Documenter

DocMeta.setdocmeta!(
    CalvanaEngine,
    :DocTestSetup,
    quote
        using CalvanaEngine
        using CalvanaEngine.Vocabulary:
            ChipVocabulary, Class, ClockDomain, PowerModelType, VoltageDomain, declare!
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
            set_attribute!,
            voltage_domain
        using CalvanaEngine: Floorplan, Geometry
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
            ORIENTATIONS,
            Orientation,
            Point,
            R0,
            R90,
            R180,
            R270,
            SOUTH,
            SOUTH_EAST,
            SOUTH_WEST,
            Super,
            WEST,
            area,
            boundingbox,
            distance,
            find_adjacency,
            find_overlap,
            grid,
            handle_origin,
            handle_point,
            height,
            isreflection,
            opposite,
            scale,
            shapes,
            transform,
            translate,
            width
        using CalvanaEngine.Floorplan:
            ChipFloorplan,
            FlatFloorplan,
            FlatSite,
            Site,
            Subdivision,
            bind!,
            claims,
            cut,
            extent,
            footprint,
            geometry,
            haspath,
            orient!,
            scale!,
            template,
            tolerance,
            transform!,
            translate!,
            validate_floorplan
        using CalvanaEngine.Compile:
            CompiledChip,
            TileGraph,
            compile_chip,
            edges,
            lateral,
            neighbors,
            nstates,
            ntiles,
            power_weight,
            power_weights,
            region,
            regions,
            validate_chip,
            vertical
        using CalvanaEngine.Catalog:
            CompiledCatalog,
            align,
            describe,
            layername,
            leafpath,
            resolve_workload_streams,
            tiles
        using CalvanaEngine.Stack:
            ChipStack, Interface, Layer, Material, contacts, elevation, validate_stack
        using CalvanaEngine.Description: ChipDescription
        using CalvanaEngine.Format:
            emit_config, emit_floorplan, load_floorplan, parse_config, parse_floorplan
    end;
    recursive=true,
)

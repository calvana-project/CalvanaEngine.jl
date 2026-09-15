# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# `CalvanaEngine` exports two names by design, so the examples import the rest the way a user
# does. Keep this list in step with what the docstrings actually use.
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
            ChipVocabulary,
            Class,
            ClockDomain,
            PowerModel,
            Subdivision,
            VoltageDomain,
            declare!
        using CalvanaEngine.Layout:
            NodeKind,
            NodePath,
            Selection,
            add_node!,
            resolved_attribute,
            clock_domain,
            define_domain!,
            resolve_node,
            select,
            voltage_domain
        using CalvanaEngine.Floorplan:
            CENTRE,
            EAST,
            Footprint,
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
            Rect,
            SOUTH,
            SOUTH_EAST,
            SOUTH_WEST,
            WEST,
            area,
            bounds,
            handle_point,
            height,
            isreflection,
            opposite,
            overlaps,
            pieces,
            transform,
            translate,
            width
        using CalvanaEngine.Format: emit_config, parse_config
    end;
    recursive=true,
)

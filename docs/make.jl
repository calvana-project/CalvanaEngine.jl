# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

include(joinpath(@__DIR__, "doctest_setup.jl"))

makedocs(;
    modules=[
        CalvanaEngine,
        CalvanaEngine.Geometry,
        CalvanaEngine.Description,
        CalvanaEngine.Grammar,
        CalvanaEngine.Vocabulary,
        CalvanaEngine.Paths,
        CalvanaEngine.Tree,
        CalvanaEngine.Floorplan,
        CalvanaEngine.Stack,
        CalvanaEngine.Format,
    ],
    authors="gv.bambini@gmail.com",
    sitename="CalvanaEngine.jl",
    format=Documenter.HTML(;
        canonical="https://calvana-project.github.io/CalvanaEngine.jl",
        edit_link="main",
        assets=String[],
        # Raised from Documenter's 100 KiB default because `api/geometry.md` is one
        # `@autodocs` block over a module that has outgrown a single page. The fix is to split
        # it by concept, the way the Tree API is split into module/kinds/tree/selection/
        # domains; this only buys room until then. The hard limit that fails the build stays
        # at Documenter's 200 KiB default, so the headroom is deliberately small.
        size_threshold_warn=150 * 2^10,
    ),
    pages=[
        "Home" => "index.md",
        "The description layer" => "description-layer.md",
        "API" => [
            "CalvanaEngine" => "api/engine.md",
            "Description" => "api/description.md",
            "Grammar" => "api/grammar.md",
            "Vocabulary" => "api/vocabulary.md",
            "Paths" => "api/paths.md",
            "Tree" => [
                "Overview" => "api/tree/module.md",
                "Kinds" => "api/tree/kinds.md",
                "Nodes" => "api/tree/tree.md",
                "Selection" => "api/tree/selection.md",
                "Domains" => "api/tree/domains.md",
            ],
            "Floorplan" => "api/floorplan.md",
            "Stack" => "api/stack.md",
            "Format" => "api/format.md",
            "Geometry" => "api/geometry.md",
        ],
    ],
)

deploydocs(; repo="github.com/calvana-project/CalvanaEngine.jl", devbranch="main")

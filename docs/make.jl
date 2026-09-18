# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

include(joinpath(@__DIR__, "doctest_setup.jl"))

makedocs(;
    modules=[
        CalvanaEngine,
        CalvanaEngine.Description,
        CalvanaEngine.Grammar,
        CalvanaEngine.Vocabulary,
        CalvanaEngine.Layout,
        CalvanaEngine.Floorplan,
        CalvanaEngine.Format,
    ],
    authors="gv.bambini@gmail.com",
    sitename="CalvanaEngine.jl",
    format=Documenter.HTML(;
        canonical="https://calvana-project.github.io/CalvanaEngine.jl",
        edit_link="main",
        assets=String[],
        # Raised from Documenter's 100 KiB default because `api/floorplan.md` is one
        # `@autodocs` block over a module that has outgrown a single page. The fix is to split
        # it by concept, the way the Layout API is split into module/kinds/tree/paths/
        # selection/domains; this only buys room until then. The hard limit that fails the
        # build stays at Documenter's 200 KiB default, so the headroom is deliberately small.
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
            "Layout" => [
                "Overview" => "api/layout/module.md",
                "Kinds" => "api/layout/kinds.md",
                "Tree" => "api/layout/tree.md",
                "Paths" => "api/layout/paths.md",
                "Selection" => "api/layout/selection.md",
                "Domains" => "api/layout/domains.md",
            ],
            "Floorplan" => "api/floorplan.md",
            "Format" => "api/format.md",
        ],
    ],
)

deploydocs(; repo="github.com/calvana-project/CalvanaEngine.jl", devbranch="main")

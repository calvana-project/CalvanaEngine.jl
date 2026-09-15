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

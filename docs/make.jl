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
    ),
    pages=[
        "Home" => "index.md",
        "The description" => [
            "Overview" => "description/overview.md",
            "The logical tree" => "description/tree.md",
            "The stack" => "description/stack.md",
            "The floorplan" => "description/floorplan.md",
            "Future features" => "description/future.md",
        ],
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
            "Compile" => "api/compile.md",
            "Catalog" => "api/catalog.md",
        ],
    ],
)

deploydocs(; repo="github.com/calvana-project/CalvanaEngine.jl", devbranch="main")

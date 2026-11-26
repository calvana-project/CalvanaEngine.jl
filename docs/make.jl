# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

include(joinpath(@__DIR__, "doctest_setup.jl"))
using Markdown

"""
    study_file(path::AbstractString) -> Markdown.MD

Return the file at `path` in the example study of `docs/src/run/example_study/` as a code
block, for a page's `@eval` block: the page shows the file the docs build reads.
"""
function study_file(path::AbstractString)
    text = read(joinpath(@__DIR__, "src", "run", "example_study", path), String)
    language = endswith(path, ".csv") ? "text" : "yaml"
    return Markdown.MD(Markdown.Code(language, rstrip(text)))
end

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
        "The run" => ["The files of a run" => "run/files.md"],
        "How the parts fit" => "developer.md",
        "How the workload is built" => "workload/structure.md",
        "The roofline" => "workload/roofline.md",
        "The simulation" => [
            "Overview" => "simulation/overview.md",
            "Discretizations" => "simulation/discretizations.md",
        ],
        "API" => [
            "CalvanaEngine" => "api/engine.md",
            "Description" => "api/description.md",
            "Grammar" => [
                "Overview" => "api/grammar/module.md",
                "Internals" => "api/grammar/internals.md",
            ],
            "Vocabulary" => [
                "Overview" => "api/vocabulary/module.md",
                "Internals" => "api/vocabulary/internals.md",
            ],
            "Paths" => [
                "Overview" => "api/paths/module.md",
                "Internals" => "api/paths/internals.md",
            ],
            "Tree" => [
                "Overview" => "api/tree/module.md",
                "Kinds" => "api/tree/kinds.md",
                "The tree" => "api/tree/tree.md",
                "Selection" => "api/tree/selection.md",
                "Domains" => "api/tree/domains.md",
            ],
            "Floorplan" => [
                "Overview" => "api/floorplan/module.md",
                "Sites and placement" => "api/floorplan/sites.md",
                "Editing" => "api/floorplan/editing.md",
                "The floorplan" => "api/floorplan/floorplan.md",
            ],
            "Stack" => [
                "Overview" => "api/stack/module.md",
                "Internals" => "api/stack/internals.md",
            ],
            "Format" => [
                "Overview" => "api/format/module.md",
                "Reading" => "api/format/reading.md",
                "Writing" => "api/format/writing.md",
                "YAML and values" => "api/format/yaml.md",
            ],
            "Geometry" => [
                "Overview" => "api/geometry/module.md",
                "Space" => "api/geometry/space.md",
                "Regions" => "api/geometry/regions.md",
                "Topology" => "api/geometry/topology.md",
            ],
            "Compile" => [
                "Overview" => "api/compile/module.md",
                "Link" => "api/compile/link.md",
                "Number" => "api/compile/number.md",
                "Build" => "api/compile/build.md",
            ],
            "Catalog" => [
                "Overview" => "api/catalog/module.md",
                "Internals" => "api/catalog/internals.md",
            ],
            "Thermal" => [
                "Overview" => "api/thermal/module.md",
                "Internals" => "api/thermal/internals.md",
            ],
            "Conductance" => [
                "Overview" => "api/conductance/module.md",
                "Internals" => "api/conductance/internals.md",
            ],
            "Power" => [
                "Overview" => "api/power/module.md",
                "Internals" => "api/power/internals.md",
            ],
            "Workload" => [
                "Overview" => "api/workload/module.md",
                "Writing a model" => "api/workload/interface.md",
                "The shipped models" => "api/workload/models.md",
                "Internals: setup" => "api/workload/setup.md",
                "Internals: the step" => "api/workload/stepping.md",
            ],
            "Simulation" => [
                "Overview" => "api/simulation/module.md",
                "Internals" => "api/simulation/internals.md",
            ],
            "Roofline" => "api/roofline.md",
            "Utilities" => "api/utilities.md",
        ],
    ],
)

deploydocs(; repo="github.com/calvana-project/CalvanaEngine.jl", devbranch="main")

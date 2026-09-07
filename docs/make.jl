# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Documenter

DocMeta.setdocmeta!(CalvanaEngine, :DocTestSetup, :(using CalvanaEngine); recursive=true)

makedocs(;
    modules=[CalvanaEngine],
    authors="gv.bambini@gmail.com",
    sitename="CalvanaEngine.jl",
    format=Documenter.HTML(;
        canonical="https://calvana-project.github.io/CalvanaEngine.jl",
        edit_link="main",
        assets=String[],
    ),
    pages=["Home" => "index.md"],
)

deploydocs(; repo="github.com/calvana-project/CalvanaEngine.jl", devbranch="main")

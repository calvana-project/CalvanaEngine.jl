# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using Test

@testset "the hot path, each call first compiled under a fold over a generator" begin
    # On Julia 1.12, a Base fold inside a call, such as `sum` over a tuple or `count` over a
    # range, can be matched by the compiler's recursion limit against a fold over a generator
    # in the caller's code, such as `foldl(min, (run() for _ in 1:3))`; the calls in between
    # are then left unspecialised, and each allocates every time it is made. How a call is
    # compiled is settled by its first call in a process, and this process has made every
    # call already, so `hot_path_under_a_fold.jl` makes them in a fresh one.
    #
    # A call that allocates is reported, not failed: the cause is Julia's compiler, and a
    # Julia release or a dependency can bring it back anywhere. The report is a warning here
    # and, on GitHub Actions, a warning annotation on the run and a table on the job's summary
    # page, beside the benchmarks'. Only the script failing to run fails the test.
    script = joinpath(@__DIR__, "hot_path_under_a_fold.jl")
    julia = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project())`
    out, err = IOBuffer(), IOBuffer()
    process = run(pipeline(ignorestatus(`$julia $script`); stdout=out, stderr=err))
    success(process) || print(stderr, String(take!(err)))
    @test success(process)

    rows = map(eachline(IOBuffer(take!(out)))) do line
        name, bytes = split(line, '\t')
        return (name=String(name), bytes=parse(Int, bytes))
    end
    @test !isempty(rows)
    allocating = filter(row -> row.bytes > 0, rows)
    system = if Sys.iswindows()
        "Windows"
    elseif Sys.isapple()
        "macOS"
    else
        "Linux"
    end
    where_run = "Julia $(VERSION), $(system)"

    # One line when nothing allocates, since every job of the matrix writes its own; the
    # calls that allocate, as a table, otherwise.
    summary = get(ENV, "GITHUB_STEP_SUMMARY", "")
    if !isempty(summary)
        open(summary, "a") do io
            title = "The hot path, first compiled under a fold over a generator ($(where_run))"
            if isempty(allocating)
                println(
                    io, "✅ ", title, ": none of its $(length(rows)) calls allocates.\n"
                )
            else
                println(io, "### ⚠️ ", title, "\n")
                println(io, "These calls allocate, once their first call was made inside a")
                println(io, "fold over a generator: Julia compiled the calls below them")
                println(io, "unspecialised.\n")
                println(io, "| Call | Bytes a call |\n|---|---:|")
                for (; name, bytes) in allocating
                    println(io, "| `", name, "` | ", bytes, " |")
                end
                println(io)
            end
        end
    end

    if !isempty(allocating)
        listed = join(("$(row.name): $(row.bytes) B a call" for row in allocating), "; ")
        @warn "The hot path allocates when first compiled under a fold over a generator " *
            "($(where_run)): $(listed)"
        if get(ENV, "GITHUB_ACTIONS", "") == "true"
            println(
                "::warning title=The hot path allocates under a fold ($(where_run))::",
                replace(listed, '%' => "%25", '\r' => "%0D", '\n' => "%0A"),
            )
        end
    end
end

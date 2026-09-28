# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test

# Every ```yaml block in the reference page is a COMPLETE, loadable document, and this
# test is what keeps that true. Fragments and grammar sketches use ```text instead, so
# they are not picked up here.
const DOC = joinpath(@__DIR__, "..", "docs", "src", "description-layer.md")

"""Return every fenced ```yaml block in `path`, in order."""
function yaml_blocks(path)
    blocks = String[]
    current = nothing
    for line in eachline(path)
        if current === nothing
            strip(line) == "```yaml" && (current = String[])
        elseif strip(line) == "```"
            push!(blocks, join(current, "\n"))
            current = nothing
        else
            push!(current, line)
        end
    end
    current === nothing || error("unterminated ```yaml block in $(path)")
    return blocks
end

@testset "documented examples" begin
    @test isfile(DOC)
    blocks = yaml_blocks(DOC)

    @testset "the page still carries its examples" begin
        # A floor, not an exact count: adding an example must not require editing this.
        @test length(blocks) >= 5
    end

    @testset "every documented example parses" begin
        for (index, block) in enumerate(blocks)
            # Example D documents a failure, and must fail with the message the page shows.
            if occursin("VC_B", block) && occursin("VC_A", block)
                @test_throws "is claimed by 2 VoltageDomain selections" parse_config(block)
                continue
            end
            # Example C is non-strict on purpose and warns as documented; silence it
            # here rather than adding a test dependency just to assert on log level.
            description = Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
                parse_config(block)
            end
            @test description isa ChipDescription
            # A documented example that cannot round-trip is a broken example.
            @test parse_config(emit_config(description)) == description
        end
    end
end

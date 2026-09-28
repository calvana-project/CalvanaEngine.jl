# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test

# Every ```yaml block on the description pages is a whole document, and this test is what keeps
# that true. Fragments and sketches use ```text instead, so they are not read here. A ```yaml
# block followed directly by a ```text block starting `ArgumentError:` is an example that must
# fail, and with that message.
const PAGES = joinpath(@__DIR__, "..", "docs", "src", "description")

"""Return every fenced block of the page at `path`, in order, as `(language, text)`."""
function fenced_blocks(path)
    blocks = Tuple{String,String}[]
    language = nothing
    lines = String[]
    for line in eachline(path)
        if language === nothing
            startswith(line, "```") || continue
            language = strip(line[4:end])
            empty!(lines)
        elseif strip(line) == "```"
            push!(blocks, (language, join(lines, "\n")))
            language = nothing
        else
            push!(lines, line)
        end
    end
    language === nothing || error("unterminated ``` block in $(path)")
    return blocks
end

"""Return each ```yaml block of `blocks` with the message it must fail with, or `nothing`."""
function yaml_examples(blocks)
    examples = Tuple{String,Union{Nothing,String}}[]
    for (index, (language, text)) in enumerate(blocks)
        language == "yaml" || continue
        next = get(blocks, index + 1, ("", ""))
        message = nothing
        if next[1] == "text" && startswith(next[2], "ArgumentError: ")
            message = chopprefix(first(split(next[2], '\n')), "ArgumentError: ")
        end
        push!(examples, (text, message))
    end
    return examples
end

"""Read `text` with `read`, with the warnings a non-strict example gives silenced."""
function quietly(read, text)
    return Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
        return read(text)
    end
end

# Each page holds one kind of document. A chip description read back is compared with the one
# first read; a floorplan, which defines no `==`, by the text a second writing gives.
const READERS = Dict(
    "tree.md" => (CalvanaEngine.parse_config, CalvanaEngine.emit_config, :value),
    "stack.md" => (CalvanaEngine.parse_config, CalvanaEngine.emit_config, :value),
    "floorplan.md" => (CalvanaEngine.parse_floorplan, CalvanaEngine.emit_floorplan, :text),
)

@testset "documented examples" begin
    pages = sort!(filter(endswith(".md"), readdir(PAGES)))
    @test issubset(keys(READERS), pages)

    for page in pages
        examples = yaml_examples(fenced_blocks(joinpath(PAGES, page)))
        @testset "$(page)" begin
            if !haskey(READERS, page)
                # A page with no reader of its own must not carry a document nobody reads.
                @test isempty(examples)
                continue
            end
            @test !isempty(examples)
            read, write, compared = READERS[page]
            for (text, refused) in examples
                if refused !== nothing
                    @test_throws refused quietly(read, text)
                    continue
                end
                first_read = quietly(read, text)
                written = write(first_read)
                again = quietly(read, written)
                # A documented example that cannot round-trip is a broken example.
                if compared === :value
                    @test again == first_read
                else
                    @test write(again) == written
                end
            end
        end
    end
end

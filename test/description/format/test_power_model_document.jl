# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine.Format:
    emit_power_model_document, load_power_model_document, parse_power_model_document
using Test

"""A power model document with a static model of `static`, its key and parameters."""
_document(static) = "dynamic: {type: cmos_dynamic}\nstatic: {$(static)}\n"

@testset "reading and writing a power model document" begin
    @testset "each model is read as its key and its parameters, sorted by name" begin
        value = parse_power_model_document("""
        dynamic:
          type: cmos_dynamic
        static:
          type: exponential_static
          vexp: 1
          icc: 1.0e4
        """)
        @test value.dynamic == (type=:cmos_dynamic, parameters=(;))
        @test value.static.type === :exponential_static
        @test value.static.parameters === (icc=1.0e4, vexp=1.0)
    end

    @testset "a key is read as written, not looked up" begin
        value = parse_power_model_document(_document("type: anything_at_all"))
        @test value.static.type === :anything_at_all
    end

    @testset "writing gives a document read back to the same value" begin
        value = (
            dynamic=(type=:roofline_dynamic, parameters=(;)),
            static=(type=:exponential_static, parameters=(icc=1.5e4, tnom=318.0, vexp=1.0)),
        )
        text = emit_power_model_document(value)
        @test text == """
        dynamic:
          type: roofline_dynamic
        static:
          type: exponential_static
          icc: 15000
          tnom: 318
          vexp: 1
        """
        @test parse_power_model_document(text) == value
    end

    @testset "a file is read as its text is, its errors naming the path" begin
        mktempdir() do folder
            path = joinpath(folder, "model.yaml")
            write(path, _document("type: no_static"))
            @test load_power_model_document(path) ==
                parse_power_model_document(read(path, String))
            write(path, _document("type: no_static, icc: high"))
            @test_throws "power model document `$(path)`" load_power_model_document(path)
        end
        @test_throws SystemError load_power_model_document(tempname())
    end

    @testset "a document of the wrong shape is refused, naming what is wrong" begin
        extra = _document("type: no_static") * "leakage: {}\n"
        bare = "dynamic: {type: cmos_dynamic}\nstatic: no_static\n"
        cases = [
            "- dynamic" => "a power model document must be a mapping of sections",
            extra => "unknown section: `leakage`; the sections are `dynamic`, `static`",
            "dynamic: {type: cmos_dynamic}" => "has no `static:`; a power model has",
            "static: {type: no_static}" => "has no `dynamic:`",
            "" => "has no `dynamic:`",
            bare => "the `static:` of the power model document must be a mapping",
            _document("icc: 1.0e4") => "the `static:` of the power model document has no",
        ]
        for (text, refused) in cases
            @test_throws refused parse_power_model_document(text)
        end
    end

    @testset "a parameter that is not a number is refused, naming it" begin
        refused = "the `icc:` of the `static:` of the power model document must be a number"
        @test_throws refused parse_power_model_document(
            _document("type: exponential_static, icc: high")
        )
        @test_throws "is the boolean `true`, not a number" parse_power_model_document(
            _document("type: exponential_static, icc: true")
        )
    end

    @testset "a key written twice is refused" begin
        @test_throws "writes the key `type` twice" parse_power_model_document(
            "dynamic: {type: cmos_dynamic}\nstatic:\n  type: no_static\n  type: no_static\n"
        )
    end
end

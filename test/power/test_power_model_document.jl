# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine: CalvanaEngine, parse_config
using CalvanaEngine.Power:
    AbstractDynamicModel,
    CMOSDynamic,
    DYNAMIC_MODELS,
    ExponentialStatic,
    ExponentialStaticLaw,
    NoDynamic,
    NoStatic,
    PowerModel,
    RooflineDynamic,
    STATIC_MODELS,
    emit_power_model,
    instantiate,
    load_power_model,
    load_power_models,
    model_parameter_names,
    model_parameters,
    parse_power_model,
    power_model_library
using Test

"""A dynamic model the engine does not ship, so no document can name it."""
struct _UnshippedDynamic <: AbstractDynamicModel end

"""A dynamic model whose parameter, `k`, is not its field, the capacitance it gives."""
struct _ScaledDynamic <: AbstractDynamicModel
    capacitance::Float64
end
_ScaledDynamic(; k) = _ScaledDynamic(k * 1e-9)
CalvanaEngine.Power.model_parameter_names(::Type{_ScaledDynamic}) = (:k,)
CalvanaEngine.Power.model_parameters(m::_ScaledDynamic) = (k=m.capacitance / 1e-9,)

"""The text of a power model document whose two models are `dynamic` and `static`."""
_document(dynamic, static) = "dynamic: {$(dynamic)}\nstatic: {$(static)}\n"

"""A chip document declaring `names` as power models and binding each of `files` to one."""
function _bound_chip(names, files)
    lines = ["vocabulary:", "  power_models: [$(join(names, ", "))]", "power_models:"]
    for (name, file) in files
        push!(lines, "  $(name): {file: \"$(file)\"}")
    end
    return parse_config(join(lines, "\n"))
end

@testset "power models read from and written to their documents" begin
    @testset "each key is its model's name in snake_case, one table per family" begin
        @test DYNAMIC_MODELS === (
            cmos_dynamic=CMOSDynamic, roofline_dynamic=RooflineDynamic, no_dynamic=NoDynamic
        )
        @test STATIC_MODELS ===
            (exponential_static=ExponentialStaticLaw, no_static=NoStatic)
    end

    @testset "a document builds the model its keys name, with its parameters" begin
        model = parse_power_model(
            _document(
                "type: roofline_dynamic",
                "type: exponential_static, icc: 1.0e4, vexp: 1, vbase: 2, vnom: 0.8, " *
                "vstep: 0.1, tbase: 2, tnom: 318, tstep: 25",
            ),
        )
        @test model == PowerModel(RooflineDynamic(), power_model_library()[:default].static)
        @test parse_power_model(_document("type: no_dynamic", "type: no_static")) ==
            PowerModel(NoDynamic(), NoStatic())
    end

    @testset "every model the engine ships is written and read back to itself" begin
        for (name, model) in power_model_library()
            @test parse_power_model(emit_power_model(model)) == model
        end
    end

    @testset "every model the key tables name meets the parameters interface" begin
        law = ExponentialStaticLaw(;
            icc=1e4,
            vexp=1.0,
            vbase=2.0,
            vnom=0.8,
            vstep=0.1,
            tbase=2.0,
            tnom=318.0,
            tstep=25.0,
        )
        examples = Dict{Type,Any}(
            CMOSDynamic => CMOSDynamic(),
            RooflineDynamic => RooflineDynamic(),
            NoDynamic => NoDynamic(),
            ExponentialStaticLaw => law,
            NoStatic => NoStatic(),
        )
        # A type added to a table with no example here fails, rather than going unchecked.
        @test Set(Type[values(DYNAMIC_MODELS)..., values(STATIC_MODELS)...]) ==
            Set(keys(examples))
        @testset "$(T)" for (T, m) in examples
            parameters = model_parameters(m)
            @test keys(parameters) == model_parameter_names(T)
            @test all(x -> x isa Real, values(parameters))
            @test T(; parameters...) == m
        end
    end

    @testset "a document reads and writes a model's parameters, not its fields" begin
        # Every shipped model's parameters are its fields, so only a model whose parameters
        # differ shows that the reader and the writer ask the interface.
        table = (scaled=_ScaledDynamic,)
        entry = (type=:scaled, parameters=(k=2.0,))
        m = CalvanaEngine.Power._model(table, :dynamic, entry, "the document")
        @test m == _ScaledDynamic(; k=2.0)
        @test CalvanaEngine.Power._entry(table, :dynamic, m) == entry
        @test_throws "takes the parameters `k`; got `capacitance`" CalvanaEngine.Power._model(
            table, :dynamic, (type=:scaled, parameters=(capacitance=2e-9,)), "the document"
        )
    end

    @testset "a key not in its family's table is refused, listing the family's keys" begin
        refused =
            "dynamic model is `exponential_static`, which names no dynamic model; the " *
            "dynamic models are `cmos_dynamic`, `roofline_dynamic`, `no_dynamic`"
        @test_throws refused parse_power_model(
            _document("type: exponential_static", "type: no_static")
        )
        refused = "the static models are `exponential_static`, `no_static`"
        @test_throws refused parse_power_model(
            _document("type: cmos_dynamic", "type: exponential_leakage")
        )
    end

    @testset "parameters other than the type's are refused, listing the type's" begin
        refused = "dynamic model `cmos_dynamic` takes no parameters; got `ceq`"
        @test_throws refused parse_power_model(
            _document("type: cmos_dynamic, ceq: 1.0e-9", "type: no_static")
        )
        refused =
            "takes the parameters `icc`, `vexp`, `vbase`, `vnom`, `vstep`, `tbase`, " *
            "`tnom`, `tstep`; got `icc`"
        @test_throws refused parse_power_model(
            _document("type: cmos_dynamic", "type: exponential_static, icc: 1.0e4")
        )
    end

    @testset "the type's own refusals pass through" begin
        static =
            "type: exponential_static, icc: 1.0e4, vexp: 1, vbase: -2, vnom: 0.8, " *
            "vstep: 0.1, tbase: 2, tnom: 318, tstep: 25"
        @test_throws "`vbase` is -2.0; a base must not be negative" parse_power_model(
            _document("type: cmos_dynamic", static)
        )
    end

    @testset "a file's errors name its path" begin
        mktempdir() do folder
            path = joinpath(folder, "model.yaml")
            write(path, _document("type: cmos", "type: no_static"))
            refused = "the power model document `$(path)`'s dynamic model is `cmos`"
            @test_throws refused load_power_model(path)
        end
    end

    @testset "a model no table names is not written, since no document could name it" begin
        refused =
            "the dynamic model _UnshippedDynamic has no key to write after `type:`, so " *
            "the document could not be read back"
        @test_throws refused emit_power_model(PowerModel(_UnshippedDynamic(), NoStatic()))
        built = instantiate(power_model_library()[:default].static, (; area=[1e-6]))
        @test_throws "the static model ExponentialStatic has no key" emit_power_model(
            PowerModel(CMOSDynamic(), built)
        )
    end
end

@testset "a chip document's power model documents, loaded by name" begin
    @testset "each name bound to a file is loaded, from the chip document's folder" begin
        mktempdir() do folder
            mkdir(joinpath(folder, "power_models"))
            write(
                joinpath(folder, "power_models", "sram.yaml"),
                _document("type: cmos_dynamic", "type: no_static"),
            )
            description = _bound_chip(
                [:default, :sram], [:sram => "power_models/sram.yaml"]
            )
            library = load_power_models(description, folder)
            @test library == Dict(:sram => PowerModel(CMOSDynamic(), NoStatic()))
            # A name given no file is the caller's to add, here the shipped `default`.
            @test sort!(collect(keys(merge(power_model_library(), library)))) ==
                [:default, :none, :roofline, :sram]
        end
    end

    @testset "an absolute file is read as written, whatever the folder" begin
        mktempdir() do folder
            path = joinpath(folder, "sram.yaml")
            write(path, _document("type: cmos_dynamic", "type: no_static"))
            description = _bound_chip([:sram], [:sram => path])
            @test haskey(load_power_models(description, tempname()), :sram)
        end
    end

    @testset "a chip document binding no file loads nothing" begin
        @test isempty(load_power_models(_bound_chip([:default], []), tempname()))
    end

    @testset "a file that does not exist is refused, naming the model and both paths" begin
        mktempdir() do folder
            description = _bound_chip([:sram], [:sram => "power_models/sram.yaml"])
            looked = joinpath(folder, "power_models/sram.yaml")
            refused =
                "the power model `:sram` names the file `power_models/sram.yaml`, which " *
                "does not exist: looked for at `$(looked)`"
            @test_throws refused load_power_models(description, folder)
        end
    end
end

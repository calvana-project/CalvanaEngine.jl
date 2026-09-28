# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Stack: Interface, Layer, Material
using Test

@testset "materials" begin
    @testset "a material holds its three properties" begin
        copper = Material(; conductivity=400, density=8960, specific_heat=385)
        @test copper.conductivity === 400.0
        @test copper.density === 8960.0
        @test copper.specific_heat === 385.0
    end

    @testset "an ambient stores any heat: density and specific heat may be infinite" begin
        ambient = Material(; conductivity=25, density=Inf, specific_heat=Inf)
        @test ambient.density == Inf
        @test ambient.specific_heat == Inf
    end

    @testset "a property that is not positive is refused" begin
        for bad in (0, -1, NaN)
            @test_throws ArgumentError Material(;
                conductivity=bad, density=1, specific_heat=1
            )
            @test_throws ArgumentError Material(;
                conductivity=1, density=bad, specific_heat=1
            )
            @test_throws ArgumentError Material(;
                conductivity=1, density=1, specific_heat=bad
            )
        end
    end

    @testset "an infinite conductivity is refused" begin
        @test_throws "positive and finite" Material(;
            conductivity=Inf, density=1, specific_heat=1
        )
    end

    @testset "the positional form checks as the keyword form does" begin
        @test_throws ArgumentError Material(-1, 1, 1)
    end
end

@testset "interfaces" begin
    @testset "an interface is on a face, of a material, a thickness thick" begin
        paste = Interface(:bottom; material=:paste, thickness=0.1)
        @test paste.face === :bottom
        @test paste.material === :paste
        @test paste.thickness === 0.1
        @test isempty(paste.with)
    end

    @testset "the layers of `with` are held sorted, so their order carries nothing" begin
        a = Interface(:top; material=:paste, thickness=0.1, with=[:IOD, :CCD_0])
        b = Interface(:top; material=:paste, thickness=0.1, with=[:CCD_0, :IOD])
        @test a.with == [:CCD_0, :IOD]
        @test a == b
        @test hash(a) == hash(b)
    end

    @testset "`with` is copied, so the caller's list can change afterwards" begin
        names = [:B, :A]
        interface = Interface(:top; material=:paste, thickness=0.1, with=names)
        push!(names, :C)
        @test interface.with == [:A, :B]
    end

    @testset "a face other than top or bottom is refused" begin
        @test_throws "`:top` or `:bottom`" Interface(:side; material=:paste, thickness=0.1)
    end

    @testset "a thickness that is not positive and finite is refused" begin
        for bad in (0, -0.1, NaN, Inf)
            @test_throws ArgumentError Interface(:top; material=:paste, thickness=bad)
        end
    end

    @testset "a layer named twice in `with` is refused" begin
        @test_throws "twice" Interface(:top; material=:paste, thickness=0.1, with=[:A, :A])
    end
end

@testset "layers" begin
    @testset "a layer states exactly one of datum, on and below" begin
        @test Layer(:DIE; material=:si, thickness=0.7, datum=true).on === nothing
        @test Layer(:LID; material=:cu, thickness=1, on=:DIE).on === :DIE
        @test Layer(:BASE; material=:si, thickness=1, below=:DIE).below === :DIE
        @test_throws "none of" Layer(:DIE; material=:si, thickness=0.7)
        @test_throws "more than one" Layer(
            :DIE; material=:si, thickness=0.7, datum=true, on=:X
        )
        @test_throws "more than one" Layer(
            :DIE; material=:si, thickness=0.7, on=:X, below=:Y
        )
    end

    @testset "a layer resting on itself is refused" begin
        @test_throws "rests on itself" Layer(:DIE; material=:si, thickness=0.7, on=:DIE)
        @test_throws "rests on itself" Layer(:DIE; material=:si, thickness=0.7, below=:DIE)
    end

    @testset "a thickness that is not positive and finite is refused" begin
        for bad in (0, -0.7, NaN, Inf)
            @test_throws ArgumentError Layer(:DIE; material=:si, thickness=bad, datum=true)
        end
    end

    @testset "the positional form refuses both supports" begin
        @test_throws "both" Layer(:DIE, :si, 0.7, :A, :B, Interface[])
    end

    @testset "interfaces are held sorted, so their order carries nothing" begin
        top = Interface(:top; material=:paste, thickness=0.1)
        bottom = Interface(:bottom; material=:paste, thickness=0.1)
        a = Layer(:LID; material=:cu, thickness=1, on=:DIE, interfaces=[top, bottom])
        b = Layer(:LID; material=:cu, thickness=1, on=:DIE, interfaces=[bottom, top])
        @test a.interfaces == [bottom, top]
        @test a == b
        @test hash(a) == hash(b)
    end

    @testset "one face may carry several interfaces, each for its own layers" begin
        indium = Interface(:bottom; material=:indium, thickness=0.05, with=[:CCD_0])
        paste = Interface(:bottom; material=:paste, thickness=0.1, with=[:IOD])
        lid = Layer(:LID; material=:cu, thickness=1, on=:CCD_0, interfaces=[paste, indium])
        @test [interface.material for interface in lid.interfaces] == [:indium, :paste]
    end

    @testset "two interfaces on one face covering one contact are refused" begin
        whole = Interface(:bottom; material=:paste, thickness=0.1)
        named = Interface(:bottom; material=:indium, thickness=0.05, with=[:CCD_0])
        @test_throws "covers the whole face" Layer(
            :LID; material=:cu, thickness=1, on=:CCD_0, interfaces=[whole, named]
        )
        again = Interface(:bottom; material=:paste, thickness=0.1, with=[:CCD_0, :IOD])
        @test_throws "two interfaces for layer `CCD_0`" Layer(
            :LID; material=:cu, thickness=1, on=:CCD_0, interfaces=[named, again]
        )
    end

    @testset "the two faces are independent" begin
        up = Interface(:top; material=:paste, thickness=0.1)
        down = Interface(:bottom; material=:paste, thickness=0.1)
        layer = Layer(:MID; material=:cu, thickness=1, on=:DIE, interfaces=[up, down])
        @test length(layer.interfaces) == 2
    end
end

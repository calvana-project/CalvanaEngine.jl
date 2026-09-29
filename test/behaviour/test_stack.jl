# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine: ChipStack, ChipVocabulary, emit_config, parse_config
using CalvanaEngine.Stack: Interface, Layer, Material, elevation, validate_stack
using Test

@testset "the stack" begin
    # The message of the ArgumentError `f` throws, or a note saying none was thrown.
    function argerr(f)
        try
            f()
        catch e
            e isa ArgumentError && return e.msg
            return "not an ArgumentError: $(sprint(showerror, e))"
        end
        return "nothing thrown"
    end

    silicon() = Material(; conductivity=150, density=2330, specific_heat=700)
    copper() = Material(; conductivity=400, density=8960, specific_heat=385)
    paste() = Material(; conductivity=5, density=2600, specific_heat=800)

    function stack_of(
        layers...; materials=(:silicon => silicon(), :copper => copper(), :paste => paste())
    )
        stack = ChipStack()
        for (name, material) in materials
            stack.materials[name] = material
        end
        isempty(layers) || push!(stack, layers...)
        return stack
    end

    # The body of the `materials:` and `stack:` sections of an emitted chip document.
    function stack_sections(text)
        first_line = findfirst("\nmaterials:\n", text)
        next_section = findfirst("\nvoltage_domains:", text)
        return text[(first(first_line) + 1):first(next_section)]
    end

    # A stack of two dies, written out of order on purpose.
    shuffled_stack = """
        stack:
          - layer: SUBSTRATE
            material: silicon
            thickness: 1
            below: CCD_0
          - layer: LID
            material: copper
            thickness: 1
            on: CCD_0
            interface:
              - {face: bottom, material: tim_paste, thickness: 0.1}
          - layer: AMBIENT
            material: ambient
            thickness: 10
            on: HEATSINK
          - layer: IOD
            material: silicon
            thickness: 0.5
            datum: true
          - layer: HEATSINK
            material: copper
            thickness: 6
            on: LID
          - layer: CCD_0
            material: silicon
            thickness: 0.7
            datum: true
        materials:
          tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
          silicon: {conductivity: 150, density: 2330, specific_heat: 700}
          ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
          copper: {conductivity: 400, density: 8960, specific_heat: 385}
        """

    @testset "a material holds its three properties" begin
        m = Material(; conductivity=400, density=8960, specific_heat=385)
        @test m.conductivity == 400
        @test m.density == 8960
        @test m.specific_heat == 385
    end

    @testset "density and specific heat may be infinite" begin
        ambient = Material(; conductivity=25, density=Inf, specific_heat=Inf)
        @test ambient.density == Inf
        @test ambient.specific_heat == Inf
    end

    @testset "a material property that is zero, negative or NaN is refused" begin
        @test_throws ArgumentError Material(; conductivity=0, density=1, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=-1, density=1, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=NaN, density=1, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=1, density=0, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=1, density=-2, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=1, density=NaN, specific_heat=1)
        @test_throws ArgumentError Material(; conductivity=1, density=1, specific_heat=0)
        @test_throws ArgumentError Material(; conductivity=1, density=1, specific_heat=-3)
        @test_throws ArgumentError Material(; conductivity=1, density=1, specific_heat=NaN)
    end

    @testset "an infinite conductivity is refused" begin
        @test_throws ArgumentError Material(; conductivity=Inf, density=1, specific_heat=1)
    end

    @testset "a layer states exactly one of datum, on and below" begin
        m = argerr(() -> Layer(:LID; material=:copper, thickness=1.0))
        @test m ==
            "layer `LID` states none of `datum`, `on` and `below`; a layer is a " *
              "datum, or rests on another layer"
        @test_throws ArgumentError Layer(:X; material=:copper, thickness=1.0, datum=false)
        @test occursin(
            "X",
            argerr(() -> Layer(:X; material=:copper, thickness=1.0, datum=true, on=:DIE)),
        )
        @test_throws ArgumentError Layer(
            :X; material=:copper, thickness=1.0, datum=true, below=:DIE
        )
        @test_throws ArgumentError Layer(
            :X; material=:copper, thickness=1.0, on=:DIE, below=:BASE
        )
        @test_throws ArgumentError Layer(
            :X; material=:copper, thickness=1.0, datum=true, on=:DIE, below=:BASE
        )
        lid = Layer(:LID; material=:copper, thickness=1.0, on=:CCD_0)
        @test (lid.on, lid.below) == (:CCD_0, nothing)
        base = Layer(:BASE; material=:copper, thickness=1.0, below=:CCD_0)
        @test (base.on, base.below) == (nothing, :CCD_0)
    end

    @testset "a layer may not rest on itself" begin
        @test_throws ArgumentError Layer(:X; material=:copper, thickness=1.0, on=:X)
        @test_throws ArgumentError Layer(:X; material=:copper, thickness=1.0, below=:X)
    end

    @testset "a layer's thickness must be positive and finite" begin
        for t in (0, -1.0, Inf, NaN)
            @test_throws ArgumentError Layer(:X; material=:copper, thickness=t, datum=true)
        end
    end

    @testset "a layer checks nothing against a stack when it is made" begin
        # The material and the support are checked later, by the stack.
        @test Layer(:X; material=:unobtainium, thickness=1.0, on=:NOWHERE).on == :NOWHERE
    end

    @testset "an interface is on the top or the bottom face" begin
        @test Interface(:top; material=:paste, thickness=0.1).face == :top
        @test Interface(:bottom; material=:paste, thickness=0.1).face == :bottom
        @test_throws ArgumentError Interface(:side; material=:paste, thickness=0.1)
        @test_throws ArgumentError Interface(:left; material=:paste, thickness=0.1)
    end

    @testset "an interface's thickness must be positive and finite" begin
        for t in (0, -0.1, Inf, NaN)
            @test_throws ArgumentError Interface(:top; material=:paste, thickness=t)
        end
    end

    @testset "an interface may not name one layer twice in with" begin
        @test_throws ArgumentError Interface(
            :top; material=:paste, thickness=0.1, with=[:A, :A]
        )
    end

    @testset "an interface holds with sorted, and empty by default" begin
        film = Interface(:bottom; material=:tim_paste, thickness=0.1, with=[:IOD, :CCD_0])
        @test film.with == [:CCD_0, :IOD]
        @test isempty(Interface(:top; material=:paste, thickness=0.1).with)
    end

    @testset "a layer holds its interfaces sorted by face, then by the layers named" begin
        top = Interface(:top; material=:paste, thickness=0.1)
        b_on_b = Interface(:bottom; material=:paste, thickness=0.1, with=[:B])
        b_on_a = Interface(:bottom; material=:paste, thickness=0.1, with=[:A])
        layer = Layer(
            :X;
            material=:copper,
            thickness=1.0,
            datum=true,
            interfaces=[top, b_on_b, b_on_a],
        )
        @test [(i.face, i.with) for i in layer.interfaces] == [(:bottom, [:A]), (:bottom, [:B]), (:top, Symbol[])]
    end

    @testset "two interfaces on one face may not cover one contact" begin
        whole = Interface(:top; material=:paste, thickness=0.1)
        on_a = Interface(:top; material=:paste, thickness=0.1, with=[:A])
        on_ab = Interface(:top; material=:paste, thickness=0.1, with=[:A, :B])
        on_b = Interface(:top; material=:paste, thickness=0.1, with=[:B])
        make(fs) = Layer(:X; material=:copper, thickness=1.0, datum=true, interfaces=fs)
        @test_throws ArgumentError make([whole, whole])
        @test_throws ArgumentError make([whole, on_a])
        @test_throws ArgumentError make([on_a, on_ab])
        @test length(make([on_a, on_b]).interfaces) == 2
        bottom = Interface(:bottom; material=:paste, thickness=0.1)
        @test length(make([whole, bottom]).interfaces) == 2
    end

    @testset "layers may be pushed before the layer they rest on" begin
        stack = stack_of()
        lid = Layer(:LID; material=:copper, thickness=1.0, on=:DIE)
        push!(stack, lid, Layer(:DIE; material=:silicon, thickness=0.7, datum=true))
        @test elevation(stack, :LID) ≈ 0.7
        @test validate_stack(stack) === stack
        @test Set(keys(stack.layers)) == Set([:LID, :DIE])
    end

    @testset "push! refuses a name the stack already holds" begin
        stack = stack_of(Layer(:DIE; material=:silicon, thickness=0.7, datum=true))
        @test_throws ArgumentError push!(
            stack, Layer(:DIE; material=:copper, thickness=1.0, datum=true)
        )
    end

    @testset "push! refuses a material the stack does not hold" begin
        stack = stack_of()
        @test_throws ArgumentError push!(
            stack, Layer(:DIE; material=:gold, thickness=0.7, datum=true)
        )
    end

    @testset "a datum is at elevation 0, whatever its thickness" begin
        stack = stack_of(
            Layer(:CCD_0; material=:silicon, thickness=0.7, datum=true),
            Layer(:IOD; material=:silicon, thickness=0.5, datum=true),
        )
        @test elevation(stack, :CCD_0) == 0
        @test elevation(stack, :IOD) == 0
        @test validate_stack(stack) === stack
    end

    @testset "a layer's elevation adds the thicknesses down to a datum" begin
        stack = stack_of(
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true),
            Layer(:LID; material=:copper, thickness=1.0, on=:DIE),
            Layer(:SINK; material=:copper, thickness=6.0, on=:LID),
        )
        @test elevation(stack, :LID) ≈ 0.7
        @test elevation(stack, :SINK) ≈ 1.7
        @test elevation(stack, :SINK) + stack.layers[:SINK].thickness ≈ 7.7
    end

    @testset "a layer hung below another may be at a negative elevation" begin
        stack = stack_of(
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true),
            Layer(:BASE; material=:silicon, thickness=1.5, below=:DIE),
            Layer(:BOARD; material=:copper, thickness=2.0, below=:BASE),
        )
        @test elevation(stack, :BASE) ≈ -1.5
        @test elevation(stack, :BOARD) ≈ -3.5
        # A layer resting on one hung below starts at that one's top.
        push!(stack, Layer(:SPACER; material=:silicon, thickness=0.1, on=:BOARD))
        @test elevation(stack, :SPACER) ≈ -1.5
    end

    @testset "elevation refuses a name the stack does not hold" begin
        stack = stack_of(Layer(:DIE; material=:silicon, thickness=0.7, datum=true))
        @test_throws ArgumentError elevation(stack, :GHOST)
    end

    @testset "elevation refuses a missing support along the way, naming it" begin
        stack = stack_of(
            Layer(:TOP; material=:copper, thickness=1.0, on=:MID),
            Layer(:MID; material=:copper, thickness=1.0, on=:GHOST),
        )
        @test occursin("GHOST", argerr(() -> elevation(stack, :TOP)))
    end

    @testset "elevation refuses layers resting on each other in a cycle" begin
        stack = stack_of(
            Layer(:A; material=:copper, thickness=1.0, on=:B),
            Layer(:B; material=:copper, thickness=1.0, on=:A),
        )
        m = argerr(() -> elevation(stack, :A))
        @test occursin("A", m) && occursin("B", m)
    end

    @testset "validate_stack returns the stack it checked" begin
        stack = stack_of(Layer(:DIE; material=:silicon, thickness=0.7, datum=true))
        @test validate_stack(stack) === stack
        @test validate_stack(ChipStack()) isa ChipStack
    end

    @testset "validate_stack refuses a support the stack does not hold" begin
        stack = stack_of(Layer(:LID; material=:copper, thickness=1.0, on=:GHOST))
        m = argerr(() -> validate_stack(stack))
        @test occursin("LID", m) && occursin("GHOST", m)
    end

    @testset "validate_stack refuses layers resting on each other in a cycle" begin
        stack = stack_of(
            Layer(:A; material=:copper, thickness=1.0, on=:B),
            Layer(:B; material=:copper, thickness=1.0, below=:A),
        )
        @test_throws ArgumentError validate_stack(stack)
    end

    @testset "validate_stack checks layers in the order of their names" begin
        stack = stack_of(
            Layer(:B; material=:copper, thickness=1.0, on=:GHOST_B),
            Layer(:A; material=:copper, thickness=1.0, on=:GHOST_A),
        )
        m = argerr(() -> validate_stack(stack))
        @test occursin("GHOST_A", m) && !occursin("GHOST_B", m)
    end

    @testset "validate_stack refuses a layer held under another name" begin
        stack = stack_of()
        stack.layers[:OTHER] = Layer(:DIE; material=:silicon, thickness=0.7, datum=true)
        @test_throws ArgumentError validate_stack(stack)
    end

    @testset "validate_stack refuses a layer's material the stack no longer holds" begin
        stack = stack_of(Layer(:DIE; material=:silicon, thickness=0.7, datum=true))
        delete!(stack.materials, :silicon)
        @test_throws ArgumentError validate_stack(stack)
    end

    @testset "validate_stack refuses a film of a material the stack does not hold" begin
        film = Interface(:top; material=:unobtainium, thickness=0.1)
        @test_throws ArgumentError begin
            stack = stack_of(
                Layer(
                    :DIE; material=:silicon, thickness=0.7, datum=true, interfaces=[film]
                ),
                Layer(:LID; material=:copper, thickness=1.0, on=:DIE),
            )
            validate_stack(stack)
        end
    end

    @testset "an interface on a face meeting no layer is refused" begin
        film = Interface(:top; material=:paste, thickness=0.1)
        stack = stack_of(
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true),
            Layer(:LID; material=:silicon, thickness=1.0, datum=true, interfaces=[film]),
        )
        @test argerr(() -> validate_stack(stack)) ==
            "the top face of layer `LID` carries an interface, and meets no layer"
        under = Interface(:bottom; material=:paste, thickness=0.1)
        lone = stack_of(
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true, interfaces=[under])
        )
        m = argerr(() -> validate_stack(lone))
        @test occursin("bottom", m) && occursin("DIE", m)
    end

    @testset "an interface naming a layer its face does not meet is refused" begin
        film = Interface(:bottom; material=:paste, thickness=0.1, with=[:IOD])
        stack = stack_of(
            Layer(:CCD_0; material=:silicon, thickness=0.7, datum=true),
            Layer(:IOD; material=:silicon, thickness=0.5, datum=true),
            Layer(:LID; material=:copper, thickness=1.0, on=:CCD_0, interfaces=[film]),
        )
        m = argerr(() -> validate_stack(stack))
        @test occursin("bottom", m) && occursin("IOD", m)
    end

    @testset "an interface naming a layer not in the stack is refused" begin
        film = Interface(:top; material=:paste, thickness=0.1, with=[:GHOST])
        stack = stack_of(
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true, interfaces=[film]),
            Layer(:LID; material=:copper, thickness=1.0, on=:DIE),
        )
        m = argerr(() -> validate_stack(stack))
        @test occursin("top", m) && occursin("GHOST", m)
    end

    @testset "one contact covered from both its faces is refused" begin
        under_lid = Interface(:bottom; material=:paste, thickness=0.1)
        over_die = Interface(:top; material=:paste, thickness=0.1)
        stack = stack_of(
            Layer(
                :CCD_0; material=:silicon, thickness=0.7, datum=true, interfaces=[over_die]
            ),
            Layer(:LID; material=:copper, thickness=1.0, on=:CCD_0, interfaces=[under_lid]),
        )
        m = argerr(() -> validate_stack(stack))
        @test occursin("CCD_0", m) && occursin("LID", m)
    end

    @testset "contacts follow elevations, not what a layer was written against" begin
        # SUBSTRATE hangs below CCD_0, yet its top meets IOD too, since both dies are at 0.
        film = Interface(:top; material=:paste, thickness=0.1, with=[:IOD])
        stack = stack_of(
            Layer(:CCD_0; material=:silicon, thickness=0.7, datum=true),
            Layer(:IOD; material=:silicon, thickness=0.5, datum=true),
            Layer(
                :SUBSTRATE;
                material=:silicon,
                thickness=1.0,
                below=:CCD_0,
                interfaces=[film],
            ),
        )
        @test validate_stack(stack) === stack
        # A film under CCD_0 covers another contact of the same face, so both may stand.
        stack.layers[:CCD_0] = Layer(
            :CCD_0;
            material=:silicon,
            thickness=0.7,
            datum=true,
            interfaces=[Interface(:bottom; material=:paste, thickness=0.1)],
        )
        @test validate_stack(stack) === stack
        # A film under IOD covers the contact the substrate's film already covers.
        stack.layers[:IOD] = Layer(
            :IOD;
            material=:silicon,
            thickness=0.5,
            datum=true,
            interfaces=[Interface(:bottom; material=:paste, thickness=0.1)],
        )
        @test_throws ArgumentError validate_stack(stack)
    end

    @testset "faces meet despite the rounding of sums of thicknesses" begin
        # 0.1 + 0.2 is not 0.3 in Float64, yet the two faces are at one elevation.
        film = Interface(:top; material=:paste, thickness=0.01, with=[:CAP])
        stack = stack_of(
            Layer(:THICK; material=:silicon, thickness=0.3, datum=true),
            Layer(:CAP; material=:copper, thickness=1.0, on=:THICK),
            Layer(:THIN; material=:silicon, thickness=0.1, datum=true),
            Layer(:SHIM; material=:silicon, thickness=0.2, on=:THIN, interfaces=[film]),
        )
        @test validate_stack(stack) === stack
    end

    @testset "the chip document's stack is read whatever order its entries are in" begin
        description = parse_config(shuffled_stack)
        stack = description.stack
        @test Set(keys(stack.materials)) == Set([:ambient, :copper, :silicon, :tim_paste])
        @test Set(keys(stack.layers)) ==
            Set([:AMBIENT, :HEATSINK, :LID, :CCD_0, :IOD, :SUBSTRATE])
        @test elevation(stack, :AMBIENT) ≈ 7.7
        @test elevation(stack, :HEATSINK) ≈ 1.7
        @test elevation(stack, :LID) ≈ 0.7
        @test elevation(stack, :CCD_0) == 0
        @test elevation(stack, :IOD) == 0
        @test elevation(stack, :SUBSTRATE) ≈ -1
        @test stack.materials[:ambient].density == Inf
        @test stack.materials[:ambient].specific_heat == Inf
        @test stack.layers[:SUBSTRATE].below == :CCD_0
        film = only(stack.layers[:LID].interfaces)
        @test (film.face, film.material, film.thickness) == (:bottom, :tim_paste, 0.1)
    end

    @testset "the chip document's stack reads as its Julia equivalent" begin
        description = parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              copper: {conductivity: 400, density: 8960, specific_heat: 385}
            stack:
              - layer: LID
                material: copper
                thickness: 1
                on: DIE
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
            """)
        stack = ChipStack()
        stack.materials[:silicon] = silicon()
        stack.materials[:copper] = copper()
        push!(
            stack,
            Layer(:DIE; material=:silicon, thickness=0.7, datum=true),
            Layer(:LID; material=:copper, thickness=1, on=:DIE),
        )
        @test description.stack == stack
    end

    @testset "a document without materials or stack has an empty stack" begin
        description = parse_config("")
        @test isempty(description.stack.materials)
        @test isempty(description.stack.layers)
    end

    @testset "a single interface mapping is read as a list of one" begin
        description = parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              paste: {conductivity: 5, density: 2600, specific_heat: 800}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
              - layer: LID
                material: silicon
                thickness: 1
                on: DIE
                interface: {face: bottom, material: paste, thickness: 0.1}
            """)
        film = only(description.stack.layers[:LID].interfaces)
        @test film.face == :bottom
        @test film.material == :paste
    end

    @testset "an interface's with is read from the document" begin
        description = parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              paste: {conductivity: 5, density: 2600, specific_heat: 800}
            stack:
              - layer: CCD_0
                material: silicon
                thickness: 0.7
                datum: true
              - layer: IOD
                material: silicon
                thickness: 0.7
                datum: true
              - layer: LID
                material: silicon
                thickness: 1
                on: CCD_0
                interface:
                  - {face: bottom, with: [IOD, CCD_0], material: paste, thickness: 0.1}
            """)
        @test only(description.stack.layers[:LID].interfaces).with == [:CCD_0, :IOD]
    end

    @testset "an interface on a face meeting no layer fails the read" begin
        text = """
            materials:
              copper: {conductivity: 400, density: 8960, specific_heat: 385}
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
            stack:
              - layer: HEATSINK
                material: copper
                thickness: 6
                on: LID
                interface:
                  - {face: top, material: tim_paste, thickness: 0.1}
              - layer: LID
                material: copper
                thickness: 1
                on: CCD_0
              - layer: CCD_0
                material: silicon
                thickness: 0.7
                datum: true
            """
        @test argerr(() -> parse_config(text)) ==
            "the top face of layer `HEATSINK` carries an interface, and meets no layer"
    end

    @testset "a material property missing, not a number, or not positive names both" begin
        for props in (
            "{density: 2330, specific_heat: 700}",
            "{conductivity: high, density: 2330, specific_heat: 700}",
            "{conductivity: -150, density: 2330, specific_heat: 700}",
            "{conductivity: 0, density: 2330, specific_heat: 700}",
            "{conductivity: .inf, density: 2330, specific_heat: 700}",
        )
            m = argerr(() -> parse_config("materials:\n  silicon: $props\n"))
            @test occursin("silicon", m) && occursin("conductivity", m)
        end
        m = argerr(
            () ->
                parse_config("materials:\n  silicon: {conductivity: 150, density: 2330}\n"),
        )
        @test occursin("silicon", m) && occursin("specific_heat", m)
    end

    @testset "an unknown key in a material names it and the keys there are" begin
        m = argerr(
            () -> parse_config("""
     materials:
       silicon: {conductivity: 150, density: 2330, specific_heat: 700, colour: grey}
     """)
        )
        @test occursin("colour", m)
        @test occursin("conductivity", m) &&
            occursin("density", m) &&
            occursin("specific_heat", m)
    end

    @testset "a misspelled stack section names the sections there are" begin
        m = argerr(() -> parse_config("""
            material:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            """))
        @test occursin("material", m) && occursin("materials", m) && occursin("stack", m)
    end

    @testset "a material written twice is refused, naming it" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              silicon: {conductivity: 140, density: 2330, specific_heat: 700}
            """))
        @test occursin("silicon", m)
    end

    @testset "a key written twice in a stack entry is refused, naming it" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                thickness: 0.8
                datum: true
            """))
        @test occursin("thickness", m)
    end

    @testset "a stack entry with no layer key is refused" begin
        @test_throws ArgumentError parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - material: silicon
                thickness: 0.7
                datum: true
            """)
    end

    @testset "an unknown key in a stack entry names it and the keys there are" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
                colour: grey
            """))
        @test occursin("colour", m)
        @test occursin("material", m) && occursin("thickness", m) && occursin("below", m)
    end

    @testset "an unknown key in an interface names it and the keys there are" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
                interface:
                  - {face: top, material: silicon, thickness: 0.1, colour: grey}
              - layer: LID
                material: silicon
                thickness: 1
                on: DIE
            """))
        @test occursin("colour", m)
        @test occursin("face", m) && occursin("with", m)
    end

    @testset "an interface face other than top or bottom is refused in a document" begin
        @test_throws ArgumentError parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
                interface: {face: side, material: silicon, thickness: 0.1}
            """)
    end

    @testset "a thickness not positive and finite names the layer and the value" begin
        for t in ("-2", "0", ".inf")
            m = argerr(() -> parse_config("""
                materials:
                  silicon: {conductivity: 150, density: 2330, specific_heat: 700}
                stack:
                  - layer: DIE
                    material: silicon
                    thickness: $t
                    datum: true
                """))
            @test occursin("DIE", m)
        end
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: -2
                datum: true
            """))
        @test occursin("-2", m)
    end

    @testset "a stack entry with none or two of datum, on and below names the layer" begin
        placements = (
            "",
            "datum: true\n    on: BASE",
            "on: BASE\n    below: BASE",
            "datum: false",
            "datum: false\n    on: BASE",
        )
        for placement in placements
            text =
                """
             materials:
               silicon: {conductivity: 150, density: 2330, specific_heat: 700}
             stack:
               - layer: BASE
                 material: silicon
                 thickness: 1
                 datum: true
               - layer: DIE
                 material: silicon
                 thickness: 0.7
             """ * (isempty(placement) ? "" : "    " * placement * "\n")
            @test occursin("DIE", argerr(() -> parse_config(text)))
        end
    end

    @testset "a layer written twice in a document is refused, naming it" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
              - layer: DIE
                material: silicon
                thickness: 0.5
                datum: true
            """))
        @test occursin("DIE", m)
    end

    @testset "an undefined material names the layer, the material and those defined" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: copper
                thickness: 0.7
                datum: true
            """))
        @test occursin("DIE", m) && occursin("copper", m) && occursin("silicon", m)
    end

    @testset "a support no entry writes names the layer and the support" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: LID
                material: silicon
                thickness: 1
                on: GHOST
            """))
        @test occursin("LID", m) && occursin("GHOST", m)
    end

    @testset "layers resting on each other in a cycle are named as a chain" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: A
                material: silicon
                thickness: 1
                on: B
              - layer: B
                material: silicon
                thickness: 1
                on: A
            """))
        @test occursin(r"A`? → `?B`? → `?A", m)
    end

    @testset "a with naming a layer the face does not meet names the face and layer" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: CCD_0
                material: silicon
                thickness: 0.7
                datum: true
              - layer: IOD
                material: silicon
                thickness: 0.5
                datum: true
              - layer: LID
                material: silicon
                thickness: 1
                on: CCD_0
                interface: {face: bottom, with: [IOD], material: silicon, thickness: 0.1}
            """))
        @test occursin("bottom", m) && occursin("IOD", m)
    end

    @testset "one contact covered by two interfaces names both layers" begin
        m = argerr(() -> parse_config("""
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: DIE
                material: silicon
                thickness: 0.7
                datum: true
                interface: {face: top, material: silicon, thickness: 0.1}
              - layer: LID
                material: silicon
                thickness: 1
                on: DIE
                interface: {face: bottom, material: silicon, thickness: 0.1}
            """))
        @test occursin("DIE", m) && occursin("LID", m)
    end

    @testset "a layer name written as a bare boolean or number must be quoted" begin
        body = """
            materials:
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
            stack:
              - layer: NAME
                material: silicon
                thickness: 0.7
                datum: true
            """
        for (word, read_as) in
            (("true", "boolean"), ("False", "boolean"), ("010", "number"))
            quoted = parse_config(replace(body, "NAME" => "\"$word\""))
            @test haskey(quoted.stack.layers, Symbol(word))
            m = argerr(() -> parse_config(replace(body, "NAME" => word)))
            @test (word, occursin(read_as, m)) == (word, true)
        end
        # Only `true` and `false` are booleans here; the writer quotes `NO` and `on` anyway,
        # since other YAML readers take them for booleans.
        for word in ("NO", "on")
            bare = parse_config(replace(body, "NAME" => word))
            @test haskey(bare.stack.layers, Symbol(word))
            @test occursin("layer: \"$word\"", emit_config(bare))
        end
    end

    @testset "the writer puts the stack in canonical order" begin
        written = emit_config(parse_config(shuffled_stack))
        @test stack_sections(written) == """
            materials:
              ambient: {conductivity: 25, density: .inf, specific_heat: .inf}
              copper: {conductivity: 400, density: 8960, specific_heat: 385}
              silicon: {conductivity: 150, density: 2330, specific_heat: 700}
              tim_paste: {conductivity: 5, density: 2600, specific_heat: 800}
            stack:
              - layer: AMBIENT
                material: ambient
                thickness: 10
                on: HEATSINK
              - layer: HEATSINK
                material: copper
                thickness: 6
                on: LID
              - layer: LID
                material: copper
                thickness: 1
                on: CCD_0
                interface:
                  - {face: bottom, material: tim_paste, thickness: 0.1}
              - layer: CCD_0
                material: silicon
                thickness: 0.7
                datum: true
              - layer: IOD
                material: silicon
                thickness: 0.5
                datum: true
              - layer: SUBSTRATE
                material: silicon
                thickness: 1
                below: CCD_0
            """
    end

    @testset "the writer interleaves a tall branch with a short one by elevation" begin
        stack = stack_of(
            Layer(:A; material=:silicon, thickness=1.0, datum=true),
            Layer(:A2; material=:silicon, thickness=1.0, on=:A),
            Layer(:B; material=:silicon, thickness=0.5, datum=true),
            Layer(:B2; material=:silicon, thickness=3.0, on=:B),
        )
        written = emit_config(ChipDescription(ChipTree(ChipVocabulary()), stack))
        order = [m[1] for m in eachmatch(r"^  - layer: (\S+)$"m, stack_sections(written))]
        @test order == ["A2", "B2", "A", "B"]
    end

    @testset "the writer puts interfaces one per line, by face, then by layers named" begin
        grease = Interface(:top; material=:paste, thickness=0.05, with=[:HEATSINK])
        under = Interface(:bottom; material=:paste, thickness=0.1)
        stack = stack_of(
            Layer(:CCD_0; material=:silicon, thickness=0.7, datum=true),
            Layer(
                :LID; material=:copper, thickness=1, on=:CCD_0, interfaces=[grease, under]
            ),
            Layer(:HEATSINK; material=:copper, thickness=6, on=:LID),
        )
        written = stack_sections(
            emit_config(ChipDescription(ChipTree(ChipVocabulary()), stack))
        )
        @test occursin(
            """
       - layer: LID
         material: copper
         thickness: 1
         on: CCD_0
         interface:
           - {face: bottom, material: paste, thickness: 0.1}
           - {face: top, with: [HEATSINK], material: paste, thickness: 0.05}
     """,
            written,
        )
    end

    @testset "a chip document read, written and read again gives an equal description" begin
        description = parse_config(shuffled_stack)
        @test parse_config(emit_config(description)) == description
    end

    @testset "a stack built in Julia is written and read back equal" begin
        film = Interface(:bottom; material=:paste, thickness=0.1, with=[:IOD, :CCD_0])
        stack = stack_of(
            Layer(:CCD_0; material=:silicon, thickness=0.7, datum=true),
            Layer(:IOD; material=:silicon, thickness=0.7, datum=true),
            Layer(:LID; material=:copper, thickness=1.25, on=:CCD_0, interfaces=[film]),
            Layer(:BASE; material=:silicon, thickness=2, below=:IOD),
            Layer(:NO; material=:silicon, thickness=0.5, on=:LID);
            materials=(
                :silicon => silicon(),
                :copper => copper(),
                :paste => paste(),
                :ambient => Material(; conductivity=25, density=Inf, specific_heat=Inf),
            ),
        )
        description = ChipDescription(ChipTree(ChipVocabulary()), stack)
        @test parse_config(emit_config(description)) == description
    end

    @testset "the writer refuses a stack that does not validate" begin
        stack = stack_of(Layer(:LID; material=:copper, thickness=1.0, on=:GHOST))
        description = ChipDescription(ChipTree(ChipVocabulary()), stack)
        @test_throws ArgumentError emit_config(description)
    end

    @testset "load_config reads the stack from a file" begin
        mktempdir() do dir
            path = joinpath(dir, "chip.yaml")
            write(path, shuffled_stack)
            @test load_config(path) == parse_config(shuffled_stack)
            @test elevation(load_config(path).stack, :SUBSTRATE) ≈ -1
        end
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Stack:
    ChipStack, Interface, Layer, Material, contacts, elevation, validate_stack
using Test

"""Return an empty stack holding the materials these tests name."""
function _materials()
    stack = ChipStack()
    stack.materials[:si] = Material(; conductivity=150, density=2330, specific_heat=700)
    stack.materials[:cu] = Material(; conductivity=400, density=8960, specific_heat=385)
    stack.materials[:paste] = Material(; conductivity=5, density=2600, specific_heat=800)
    return stack
end

# Two dies side by side as datums, a lid on the first spanning both, and a heatsink on the lid.
#
#   HEATSINK  on LID       6.0 thick, bottom at 1.7
#   LID       on CCD_0     1.0 thick, bottom at 0.7
#   CCD_0     datum        0.7 thick, bottom at 0
#   IOD       datum        0.7 thick, bottom at 0
"""
    _package(; lid=Interface[], iod=Interface[]) -> ChipStack

Return the worked example, with `lid` and `iod` as the interfaces of those two layers.
"""
function _package(; lid=Interface[], iod=Interface[])
    stack = _materials()
    push!(stack, Layer(:CCD_0; material=:si, thickness=0.7, datum=true))
    push!(stack, Layer(:IOD; material=:si, thickness=0.7, datum=true, interfaces=iod))
    push!(stack, Layer(:LID; material=:cu, thickness=1.0, on=:CCD_0, interfaces=lid))
    push!(stack, Layer(:HEATSINK; material=:cu, thickness=6.0, on=:LID))
    return stack
end

"""Return an interface of paste on `face`, for the layers in `with`."""
_paste(face, with=Symbol[]) = Interface(face; material=:paste, thickness=0.1, with=with)

@testset "chip stack" begin
    @testset "a stack holds materials and layers by name" begin
        stack = _package()
        @test sort!(collect(keys(stack.layers))) == [:CCD_0, :HEATSINK, :IOD, :LID]
        @test stack.layers[:LID].material === :cu
        @test push!(_materials(), Layer(:D; material=:si, thickness=1, datum=true)) isa
            ChipStack
    end

    @testset "elevation follows the supports, and a datum is at zero" begin
        stack = _package()
        @test elevation(stack, :CCD_0) == 0
        @test elevation(stack, :IOD) == 0
        @test elevation(stack, :LID) ≈ 0.7
        @test elevation(stack, :HEATSINK) ≈ 1.7
    end

    @testset "a layer hung below another sits under it, at a negative elevation" begin
        stack = _package()
        push!(stack, Layer(:SUBSTRATE; material=:si, thickness=1.0, below=:CCD_0))
        push!(stack, Layer(:BOARD; material=:si, thickness=1.6, below=:SUBSTRATE))
        @test elevation(stack, :SUBSTRATE) ≈ -1.0
        @test elevation(stack, :BOARD) ≈ -2.6
    end

    @testset "an unknown layer has no elevation" begin
        @test_throws "no layer `NOPE`" elevation(_package(), :NOPE)
    end

    @testset "push! refuses a name already held" begin
        stack = _package()
        @test_throws "already has a layer `LID`" push!(
            stack, Layer(:LID; material=:cu, thickness=1, datum=true)
        )
    end

    @testset "push! takes a layer before the layer it rests on" begin
        lid = Layer(:LID; material=:cu, thickness=1, on=:DIE)
        die = Layer(:DIE; material=:si, thickness=0.7, datum=true)
        stack = push!(_materials(), lid, die)
        @test elevation(stack, :LID) == 0.7
        @test validate_stack(stack) === stack
        @test stack == push!(_materials(), die, lid)
    end

    @testset "a cycle of supports overflowed the call stack in elevation" begin
        stack = push!(
            _materials(),
            Layer(:A; material=:cu, thickness=1, on=:B),
            Layer(:B; material=:cu, thickness=1, on=:A),
        )
        @test_throws "layers rest on each other in a cycle: `A` → `B` → `A`" elevation(
            stack, :A
        )
        @test_throws "in a cycle" validate_stack(stack)
    end

    @testset "a support the stack does not hold is refused where it is needed" begin
        stack = push!(_materials(), Layer(:LID; material=:cu, thickness=1, on=:DIE))
        @test_throws "layer `LID` rests on `DIE`, which the stack does not hold" elevation(
            stack, :LID
        )
        @test_throws "rests on `DIE`, which the stack does not hold" validate_stack(stack)
    end

    @testset "push! refuses a material the stack does not hold" begin
        stack = _materials()
        @test_throws "the material `gold`" push!(
            stack, Layer(:DIE; material=:gold, thickness=1, datum=true)
        )
        tin = Interface(:top; material=:tin, thickness=0.1)
        @test_throws "the material `tin`" push!(
            stack, Layer(:DIE; material=:si, thickness=1, datum=true, interfaces=[tin])
        )
    end

    @testset "equal stacks are equal and hash alike" begin
        @test _package() == _package()
        @test hash(_package()) == hash(_package())
        @test _package() != _package(; lid=[_paste(:bottom)])
    end
end

@testset "contacts" begin
    @testset "every two layers whose faces meet, found from their elevations" begin
        # The lid rests on CCD_0 only, but its bottom meets IOD's top too.
        found = [(contact.lower, contact.upper) for contact in contacts(_package())]
        @test found == [(:CCD_0, :LID), (:IOD, :LID), (:LID, :HEATSINK)]
    end

    @testset "each contact carries the interface covering it, from either face" begin
        paste = _paste(:bottom, [:IOD])
        found = contacts(_package(; lid=[paste]))
        @test [contact.interface for contact in found] == [nothing, paste, nothing]
        top = _paste(:top)
        @test contacts(_package(; iod=[top]))[2].interface === top
    end

    @testset "a whole-face interface covers every contact of its face" begin
        paste = _paste(:bottom)
        found = contacts(_package(; lid=[paste]))
        @test [contact.interface for contact in found] == [paste, paste, nothing]
    end

    @testset "a stack with one layer has no contacts" begin
        stack = push!(_materials(), Layer(:D; material=:si, thickness=1, datum=true))
        @test isempty(contacts(stack))
    end
end

@testset "validating a stack" begin
    @testset "a stack built with push! is valid" begin
        stack = _package(; lid=[_paste(:bottom)])
        @test validate_stack(stack) === stack
        @test validate_stack(ChipStack()) isa ChipStack
    end

    @testset "a whole-face interface covers every layer its face meets" begin
        # The lid's bottom, at 0.7, meets both dies' tops, so one interface covers both.
        @test validate_stack(_package(; lid=[_paste(:bottom)])) isa ChipStack
    end

    @testset "an interface may be written on either face of a contact" begin
        @test validate_stack(_package(; iod=[_paste(:top)])) isa ChipStack
        @test validate_stack(_package(; iod=[_paste(:top, [:LID])])) isa ChipStack
    end

    @testset "a face that meets no layer cannot carry an interface" begin
        stack = _package()
        cap = Layer(
            :CAP; material=:cu, thickness=1, on=:HEATSINK, interfaces=[_paste(:top)]
        )
        push!(stack, cap)
        @test_throws "the top face of layer `CAP` carries an interface, and meets no layer" validate_stack(
            stack
        )
    end

    @testset "`with` must name a layer the face meets" begin
        @test_throws "names `HEATSINK`, which does not meet that face" validate_stack(
            _package(; lid=[_paste(:bottom, [:HEATSINK])])
        )
        @test_throws "names `NOPE`, which is not in the stack" validate_stack(
            _package(; lid=[_paste(:bottom, [:NOPE])])
        )
    end

    @testset "a contact covered from both of its faces is refused" begin
        @test_throws "the contact between `IOD` and `LID` is covered by an interface on layer `IOD` and another on layer `LID`" validate_stack(
            _package(; lid=[_paste(:bottom)], iod=[_paste(:top)])
        )
        # Split between the faces, each contact covered once, both are accepted.
        split = _package(; lid=[_paste(:bottom, [:CCD_0])], iod=[_paste(:top, [:LID])])
        @test validate_stack(split) === split
    end

    @testset "faces meet within the rounding of summed thicknesses" begin
        stack = _materials()
        push!(stack, Layer(:A; material=:si, thickness=0.1, datum=true))
        push!(stack, Layer(:B; material=:si, thickness=0.2, on=:A))
        push!(stack, Layer(:C; material=:si, thickness=0.3, datum=true))
        # B's top is 0.1 + 0.2, which is not exactly 0.3 in floating point.
        @test elevation(stack, :B) + 0.2 != 0.3
        push!(
            stack,
            Layer(:D; material=:si, thickness=1, on=:C, interfaces=[_paste(:bottom, [:B])]),
        )
        @test validate_stack(stack) === stack
    end

    @testset "what only a direct write to the layers can leave is caught" begin
        stack = _package()
        stack.layers[:ALIAS] = stack.layers[:LID]
        @test_throws "under the name `ALIAS`" validate_stack(stack)

        stack = _package()
        delete!(stack.materials, :cu)
        @test_throws "the material `cu`" validate_stack(stack)
    end
end

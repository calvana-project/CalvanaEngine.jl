# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    NamePattern, PathPattern, Selection, SelectionUnion, matches, descendants
using Test

function _sample_tree()
    vocabulary = ChipVocabulary()
    declare!(vocabulary, Class, :core)
    declare!(vocabulary, Class, :cache)
    declare!(vocabulary, Class, :phy)
    tree = ChipTree(vocabulary)
    socket = add_node!(tree, "", :SOCKET_1, :socket)
    compute = add_node!(tree, socket, :COMPUTE, :chiplet)
    west = add_node!(tree, compute, :West_Compute, :component)
    add_node!(tree, west, :TOP_ROW, :block; attributes=Dict(:class => Class(:core)))
    add_node!(tree, west, :BOT_ROW, :block; attributes=Dict(:class => Class(:core)))
    add_node!(tree, west, :L2, :block; attributes=Dict(:class => Class(:cache)))
    io = add_node!(tree, socket, :IO, :chiplet)
    add_node!(tree, io, :PHY_WEST, :block; attributes=Dict(:class => Class(:phy)))
    return tree
end

@testset "path patterns" begin
    @testset "literal" begin
        @test matches(PathPattern("A/B"), [:A, :B])
        @test !matches(PathPattern("A/B"), [:A])
        @test !matches(PathPattern("A/B"), [:A, :B, :C])
    end

    @testset "* matches exactly one segment" begin
        @test matches(PathPattern("A/*"), [:A, :B])
        @test !matches(PathPattern("A/*"), [:A])
        @test !matches(PathPattern("A/*"), [:A, :B, :C])
    end

    @testset "** matches zero or more segments" begin
        @test matches(PathPattern("A/**"), [:A])
        @test matches(PathPattern("A/**"), [:A, :B])
        @test matches(PathPattern("A/**"), [:A, :B, :C])
        @test !matches(PathPattern("A/**"), [:B])
        @test matches(PathPattern("**/C"), [:A, :B, :C])
        @test matches(PathPattern("**"), [:A, :B, :C])
    end

    @testset "a glob inside a segment" begin
        @test matches(PathPattern("A/CORE_*"), [:A, :CORE_0])
        # `*` inside a name may match nothing, as in a shell. A bare `*` segment cannot,
        # because a node name is never empty.
        @test matches(PathPattern("A/CORE_*"), [:A, :CORE_])
        @test !matches(PathPattern("A/CORE_*"), [:A, :L2])
        @test matches(PathPattern("A/*_ROW"), [:A, :TOP_ROW])
        @test !matches(PathPattern("A/CORE_*"), [:A, :CORE_0, :SUB])
    end

    @testset "? matches exactly one character" begin
        @test matches(PathPattern("A/PHY_?"), [:A, :PHY_1])
        @test !matches(PathPattern("A/PHY_?"), [:A, :PHY_12])
        @test !matches(PathPattern("A/PHY_?"), [:A, :PHY_])
    end

    @testset "character classes" begin
        @test matches(PathPattern("A/L[123]"), [:A, :L2])
        @test !matches(PathPattern("A/L[123]"), [:A, :L4])
        @test matches(PathPattern("A/CORE_[0-9]"), [:A, :CORE_7])
        @test !matches(PathPattern("A/CORE_[0-9]"), [:A, :CORE_X])
        # A glob negates with `!`; the regex spelling `^` is accepted too.
        @test !matches(PathPattern("A/CORE_[!0-9]"), [:A, :CORE_7])
        @test matches(PathPattern("A/CORE_[!0-9]"), [:A, :CORE_X])
        @test matches(PathPattern("A/CORE_[^0-9]"), [:A, :CORE_X])
    end

    @testset "a literal segment is matched literally, metacharacters and all" begin
        # A regex metacharacter with no glob meaning must not leak through: `.` is a
        # character in a name, not "any character".
        @test matches(PathPattern("A/B.C"), [:A, Symbol("B.C")])
        @test !matches(PathPattern("A/B.C"), [:A, :BxC])
        @test !matches(PathPattern("A/B+C"), [:A, :BC])
    end

    @testset "an unclosed character class is an error naming the pattern" begin
        # Before name globs existed this parsed as a node literally called `CORE_[0-9`,
        # so the author got "matched no nodes" and read it as a path typo.
        @test_throws "unclosed `[`" PathPattern("A/CORE_[0-9")
        @test_throws "in pattern `A/CORE_[0-9`" PathPattern("A/CORE_[0-9")
    end

    @testset "a leading slash makes no difference" begin
        @test PathPattern("/COMPUTE/**") == PathPattern("COMPUTE/**")
    end

    @testset "round-trips through its string form" begin
        for text in ("A/B", "A/*", "A/**", "**/C", "A/CORE_*", "A/L[0-9]", "A/PHY_?")
            @test string(PathPattern(text)) == text
        end
    end

    @testset "rejects an empty segment" begin
        @test_throws "empty segment at position 2" PathPattern("A//B")
    end
end

@testset "selection" begin
    tree = _sample_tree()

    @testset "glob" begin
        @test _names(select(tree, "SOCKET_1/COMPUTE/West_Compute/*")) ==
            ["TOP_ROW", "BOT_ROW", "L2"]
        @test _names(select(tree, "SOCKET_1/*")) == ["COMPUTE", "IO"]
        # `**` matches zero segments, so the anchor node itself is included.
        @test _names(select(tree, "SOCKET_1/**"))[1] == "SOCKET_1"
        @test length(select(tree, "SOCKET_1/**")) == 8
    end

    @testset "a name glob selects real nodes" begin
        @test _names(select(tree, "SOCKET_1/COMPUTE/West_Compute/*_ROW")) ==
            ["TOP_ROW", "BOT_ROW"]
        @test _names(select(tree, "SOCKET_1/**/PHY_*")) == ["PHY_WEST"]
        @test _names(select(tree, "SOCKET_1/*/West_Compute")) == ["West_Compute"]
    end

    @testset "kind predicate" begin
        @test _names(select(tree, Selection("SOCKET_1/**"; kind=:block))) ==
            ["TOP_ROW", "BOT_ROW", "L2", "PHY_WEST"]
        @test _names(select(tree, Selection("SOCKET_1/**"; kind=:chiplet))) ==
            ["COMPUTE", "IO"]
    end

    @testset "attribute predicate" begin
        selection = Selection("SOCKET_1/**"; attributes=Dict(:class => Class(:core)))
        @test _names(select(tree, selection)) == ["TOP_ROW", "BOT_ROW"]
    end

    @testset "predicates are ANDed" begin
        # blocks under COMPUTE/** where class == core
        selection = Selection(
            "SOCKET_1/COMPUTE/**"; kind=:block, attributes=Dict(:class => Class(:core))
        )
        @test _names(select(tree, selection)) == ["TOP_ROW", "BOT_ROW"]
    end

    @testset "attribute predicates see inherited values" begin
        inherited = ChipVocabulary()
        declare!(inherited, Class, :core)
        other = ChipTree(inherited)
        socket = add_node!(other, "", :S, :socket; attributes=Dict(:class => Class(:core)))
        add_node!(other, socket, :B, :block)
        selection = Selection("S/**"; kind=:block, attributes=Dict(:class => Class(:core)))
        @test _names(select(other, selection)) == ["B"]
    end

    @testset "union" begin
        cores = Selection(
            "SOCKET_1/COMPUTE/**"; kind=:block, attributes=Dict(:class => Class(:core))
        )
        phy = Selection("SOCKET_1/IO/PHY_WEST")
        @test _names(select(tree, cores | phy)) == ["TOP_ROW", "BOT_ROW", "PHY_WEST"]
        # Results stay in tree pre-order regardless of the order of the parts.
        @test _names(select(tree, phy | cores)) == ["TOP_ROW", "BOT_ROW", "PHY_WEST"]
    end

    @testset "union flattens rather than nesting" begin
        a = Selection("SOCKET_1/COMPUTE")
        b = Selection("SOCKET_1/IO")
        c = Selection("SOCKET_1")
        combined = a | b | c
        @test combined isa SelectionUnion
        @test length(combined.parts) == 3
    end

    @testset "a node matched twice appears once" begin
        a = Selection("SOCKET_1/**"; kind=:block)
        b = Selection("SOCKET_1/COMPUTE/West_Compute/TOP_ROW")
        @test _names(select(tree, a | b)) == ["TOP_ROW", "BOT_ROW", "L2", "PHY_WEST"]
    end

    @testset "zero matches is an error by default" begin
        @test_throws ArgumentError select(tree, "SOCKET_1/NOPE/**")
        @test_throws "matched no nodes" select(tree, "SOCKET_1/NOPE/**")
        # The message must show the selection that failed, predicates included.
        @test_throws "SOCKET_1/** where kind == block and class == :missing" select(
            tree,
            Selection(
                "SOCKET_1/**"; kind=:block, attributes=Dict(:class => Class(:missing))
            ),
        )
        @test_throws "pass `allow_empty=true`" select(tree, "SOCKET_1/NOPE/**")
    end

    @testset "allow_empty is the explicit escape hatch" begin
        @test select(tree, "SOCKET_1/NOPE/**"; allow_empty=true) == []
    end
end

using CalvanaEngine.Tree:
    AbstractSelection, DomainDefinition, HasAttribute, HasKind, NodeKind, SelectionUnion

# Tests below are named for the defect they pin, so a failure reads as "that bug is
# back" rather than "some behaviour changed".

@testset "a selection was shown as the types it is held in, not as it is written" begin
    single = Selection(
        "A/**"; kind=:block, attributes=Dict(:power_model => :cmos, :class => :core)
    )
    @test repr(single) ==
        "Selection(\"A/**\"; kind=:block, attributes=Dict(:class => :core, :power_model => :cmos))"
    joined = Selection("A/**") | Selection("B/*"; kind=:block)
    @test repr(joined) == "Selection(\"A/**\") | Selection(\"B/*\"; kind=:block)"
    # What is shown builds the same selection again.
    @test eval(Meta.parse(repr(single))) == single
    @test eval(Meta.parse(repr(joined))) == joined
end

@testset "predicates compared by identity: `HasKind`/`HasAttribute` had no `==`" begin
    @test HasKind(NodeKind(:block)) == HasKind(NodeKind(:block))
    @test HasAttribute(:power_model, [1, 2]) == HasAttribute(:power_model, [1, 2])
    @test length(Set([HasKind(NodeKind(:block)), HasKind(NodeKind(:block))])) == 1
end

@testset "equal selections collapsed in a Set: `==` was defined without `hash`" begin
    selection = Selection("A/**")
    @test length(Set([selection, Selection("A/**")])) == 1
    union_a = SelectionUnion(AbstractSelection[selection])
    union_b = SelectionUnion(AbstractSelection[Selection("A/**")])
    @test length(Set([union_a, union_b])) == 1
    @test length(
        Set([
            DomainDefinition(selection, false), DomainDefinition(Selection("A/**"), false)
        ]),
    ) == 1
end

@testset "the empty pattern was accepted and could only ever select nothing" begin
    exception = try
        Selection("")
        nothing
    catch caught
        caught
    end
    @test exception isa ArgumentError
    @test occursin("**", sprint(showerror, exception))
end

@testset "a malformed character class escaped the pattern's error wrapping" begin
    # An unclosed `[` was already an `ArgumentError`; every other bad class reached PCRE and
    # surfaced as an `ErrorException` naming neither the glob nor the pattern.
    @test_throws ArgumentError NamePattern("CORE_[9-0]")
    @test_throws "`CORE_[9-0]` is not a usable glob" NamePattern("CORE_[9-0]")
    @test_throws ArgumentError PathPattern("S0/CORE_[9-0]")
    @test_throws "in pattern `S0/CORE_[9-0]`" PathPattern("S0/CORE_[9-0]")
    @test_throws ArgumentError NamePattern("CORE_[0-9")
end

@testset "a plain name under `attributes=` matched nothing, where the document converts it" begin
    vocabulary = ChipVocabulary()
    declare!(vocabulary, PowerModelType, :cmos)
    tree = ChipTree(vocabulary)
    socket = add_node!(tree, "", :S0, :socket)
    add_node!(
        tree, socket, :B0, :block; attributes=Dict(:power_model => PowerModelType(:cmos))
    )

    typed = Selection("**"; attributes=Dict(:power_model => PowerModelType(:cmos)))
    @test Selection("**"; attributes=Dict(:power_model => :cmos)) == typed
    @test Selection("**"; attributes=Dict("power_model" => "cmos")) == typed
    @test _names(select(tree, Selection("**"; attributes=Dict(:power_model => :cmos)))) ==
        ["B0"]

    # Any other value names the key and the type it takes, rather than matching nothing.
    @test_throws "attribute `power_model` takes a `PowerModelType` or a name" Selection(
        "**"; attributes=Dict(:power_model => 3)
    )
    @test_throws "attribute `power_model` takes a `PowerModelType`" Selection(
        "**"; attributes=Dict(:power_model => Class(:core))
    )
    @test_throws "got `:core` of type `Class`" Selection(
        "**"; attributes=Dict(:power_model => Class(:core))
    )
    @test_throws "in a selection: unknown attribute `colour`" Selection(
        "**"; attributes=Dict(:colour => :red)
    )
end

@testset "a selection reads back as the keyword form that built it" begin
    parts = CalvanaEngine.Tree.parts
    a = Selection("/A/**"; kind=:block, attributes=Dict(:class => :core))
    b = Selection("B/*")
    @test parts(a) == [(;
        pattern="A/**", kind=:block, attributes=Dict{Symbol,Any}(:class => Class(:core))
    )]
    @test parts(b) == [(; pattern="B/*", kind=nothing, attributes=Dict{Symbol,Any}())]

    union = a | b
    rebuilt = reduce(
        |,
        (Selection(p.pattern; kind=p.kind, attributes=p.attributes) for p in parts(union)),
    )
    @test rebuilt == union

    # Two kinds cannot be written in the keyword form, so there is nothing to hand back.
    two_kinds = Selection(
        PathPattern("**"),
        CalvanaEngine.Tree.AbstractPredicate[HasKind(NodeKind(:a)), HasKind(NodeKind(:b))],
    )
    @test_throws "has no keyword form" parts(two_kinds)
end

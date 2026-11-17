# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using CalvanaEngine.Tree:
    activities, activity_members, define_activity!, set_attribute!, validate_tree
using CalvanaEngine.Vocabulary: ActivityList, ActivityName
using Test

"""A cluster running COMPUTE, with three cores, and every name these tests use declared."""
function _activity_tree(; strict=true)
    vocabulary = ChipVocabulary(; strict)
    strict && foreach(n -> declare!(vocabulary, ActivityName, n), (:COMPUTE, :IO, :MEMORY))
    tree = ChipTree(vocabulary)
    cluster = add_node!(tree, "", :CLUSTER, :cluster)
    set_attribute!(tree, cluster, :activity, ActivityList([:COMPUTE]))
    for core in (:CORE_0, :CORE_1, :CORE_2)
        add_node!(tree, cluster, core, :block)
    end
    return tree
end

_names(found) = [activity.name for activity in found]

@testset "the Activities a Node runs" begin
    @testset "a list is inherited, replaced, or added to" begin
        tree = _activity_tree()
        set_attribute!(tree, "/CLUSTER/CORE_1", :activity, ActivityList([:IO]))
        set_attribute!(tree, "/CLUSTER/CORE_2", :activity, ActivityList([:IO]; add=true))
        @test _names(activities(tree, "/CLUSTER/CORE_0")) == [:COMPUTE]
        @test _names(activities(tree, "/CLUSTER/CORE_1")) == [:IO]
        @test _names(activities(tree, "/CLUSTER/CORE_2")) == [:COMPUTE, :IO]
    end

    @testset "a list adding to nothing inherited is the list alone" begin
        tree = _activity_tree()
        root_child = add_node!(tree, "", :LONE, :block)
        set_attribute!(tree, root_child, :activity, ActivityList([:IO]; add=true))
        @test _names(activities(tree, root_child)) == [:IO]
    end

    @testset "membership only adds, and a Node two sources name runs it once" begin
        tree = _activity_tree()
        define_activity!(tree, :MEMORY, "CLUSTER/CORE_0")
        define_activity!(tree, :COMPUTE, "CLUSTER/*")
        @test _names(activities(tree, "/CLUSTER/CORE_0")) == [:COMPUTE, :MEMORY]
        @test _names(activity_members(tree, :MEMORY)) == [:CORE_0]
        set_attribute!(tree, "/CLUSTER/CORE_1", :activity, ActivityList([:IO]))
        # The attribute replaced COMPUTE on CORE_1; membership gives it back, as it only
        # adds.
        @test _names(activities(tree, "/CLUSTER/CORE_1")) == [:COMPUTE, :IO]
    end

    @testset "a name repeated in one list is kept once, with a warning naming it" begin
        repeated = r"names `:IO` more than once; it is kept once"
        list = @test_logs (:warn, repeated) ActivityList([:IO, :COMPUTE, :IO])
        @test _names(list.names) == [:COMPUTE, :IO]
        @test list == ActivityList([:COMPUTE, :IO])
        @test hash(list) == hash(ActivityList([:COMPUTE, :IO]))
        @test list != ActivityList([:COMPUTE, :IO]; add=true)
    end

    @testset "a condition on activity means contains, and reads the attribute only" begin
        tree = _activity_tree()
        set_attribute!(tree, "/CLUSTER/CORE_1", :activity, ActivityList([:IO]; add=true))
        define_activity!(tree, :IO, "CLUSTER/CORE_2")
        found = select(tree, Selection("**"; attributes=Dict(:activity => :IO)))
        @test _names(found) == [:CORE_1]    # CORE_2 runs IO by membership, not by attribute
        computing = Selection("CLUSTER/*"; attributes=Dict(:activity => :COMPUTE))
        @test length(select(tree, computing)) == 3
    end

    @testset "names are resolved against the vocabulary" begin
        tree = _activity_tree()
        @test_throws "undeclared ActivityName `:SIMD`" set_attribute!(
            tree, "/CLUSTER/CORE_0", :activity, ActivityList([:SIMD])
        )
        @test_throws "undeclared ActivityName `:SIMD`" define_activity!(tree, :SIMD, "**")
    end

    @testset "a rule selecting nothing is refused by validate_tree, unless allowed" begin
        tree = _activity_tree()
        define_activity!(tree, :IO, "CLUSTER/NOWHERE")
        @test_throws "pass `allow_empty=true` to `define_activity!`" validate_tree(tree)
        define_activity!(tree, :IO, "CLUSTER/NOWHERE"; allow_empty=true)
        @test validate_tree(tree) === tree
    end
end

@testset "Activities in a chip document" begin
    document = """
        vocabulary: {activities: [COMPUTE, IO, MEMORY]}
        activities:
          MEMORY: [{path: "/CLUSTER/CORE_0"}]
        tree:
          - cluster: CLUSTER
            activity: [COMPUTE]
            contains:
              - {block: CORE_0}
              - {block: CORE_1, activity: IO}
              - {block: CORE_2, activity: {add: [IO]}}
        """
    description = parse_config(document)
    tree = description.tree

    @testset "read: a bare name, a list, add, and membership" begin
        @test _names(activities(tree, "/CLUSTER/CORE_0")) == [:COMPUTE, :MEMORY]
        @test _names(activities(tree, "/CLUSTER/CORE_1")) == [:IO]
        @test _names(activities(tree, "/CLUSTER/CORE_2")) == [:COMPUTE, :IO]
    end

    @testset "written back as written, and read again equal" begin
        written = emit_config(description)
        @test occursin("activity: {add: [IO]}", written)
        @test occursin("activity: [IO]", written)
        @test parse_config(written) == description
    end

    @testset "a repeated name warns at the Node that wrote it" begin
        repeated = replace(document, "{add: [IO]}" => "{add: [IO, IO]}")
        warning = r"at `/CLUSTER/CORE_2`.*names `:IO` more than once"
        @test_logs (:warn, warning) parse_config(repeated)
    end

    @testset "a mapping other than add is refused" begin
        @test_throws "unknown key" parse_config(
            replace(document, "{add: [IO]}" => "{remove: [IO]}")
        )
    end
end

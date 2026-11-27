# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test

"""Return `root` and every module defined inside it, however deeply, each once."""
function _package_modules(root::Module)
    found = Module[root]
    for name in names(root; all=true)
        isdefined(root, name) || continue
        value = getfield(root, name)
        # A module's own name, and an alias such as `CalvanaEngine.Tree`, are bindings to a
        # module defined elsewhere; only a module whose parent is `root` is new here.
        (value isa Module && value !== root && parentmodule(value) === root) || continue
        append!(found, _package_modules(value))
    end
    return found
end

@testset "public names" begin
    @testset "the top module exports only the chip document's and the run's entry names" begin
        # Exporting is a promise kept across releases, so a new export is a decision and
        # changing this list is where it is taken.
        exported = sort!([
            name for name in names(CalvanaEngine) if
            name !== :CalvanaEngine && Base.isexported(CalvanaEngine, name)
        ])
        @test exported == [
            :ChipDescription,
            :ChipTree,
            :align_power_models,
            :build_power,
            :build_run,
            :build_thermal,
            :build_workload,
            :compile_chip,
            :load_config,
            :load_floorplan,
            :load_power_models,
            :load_run,
            :load_scenario,
            :load_setup,
            :power_model_library,
            :resolve_workload_streams,
            :simulate!,
        ]
    end

    @testset "a public name means one thing across the package" begin
        # Two modules publishing one name for two different objects would leave a caller
        # importing both unable to use either unqualified, and the top module able to
        # re-publish only one.
        owners = Dict{Symbol,Vector{Tuple{Module,Any}}}()
        for mod in _package_modules(CalvanaEngine), name in names(mod)
            isdefined(mod, name) || continue
            push!(get!(owners, name, Tuple{Module,Any}[]), (mod, getfield(mod, name)))
        end
        shared = [
            name for (name, held) in owners if
            !all(value === last(first(held)) for (_, value) in held)
        ]
        @test isempty(shared)
    end
end

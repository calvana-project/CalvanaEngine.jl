# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using CalvanaEngine
using Test
using Aqua
using JET

@testset "CalvanaEngine.jl" begin
    @testset "Code quality (Aqua.jl)" begin
        Aqua.test_all(CalvanaEngine)
    end
    @testset "Code linting (JET.jl)" begin
        JET.test_package(CalvanaEngine; target_defined_modules = true)
    end
    # Write your tests here.
end

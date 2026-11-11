# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using JET

@testset "Code linting (JET.jl)" begin
    # Two passes, each blind to what the other sees. The first reports problems raised in
    # the package's own lines, such as a call with no matching method; the second, an
    # undefined name or a misspelt field, which fails inside Base and the first filters
    # out. Unfiltered, JET also analyses every method at its declared argument types and
    # reports errors deep inside Base on paths no value can take, which change with each
    # new dependency and Julia release.
    JET.test_package(CalvanaEngine; target_modules=(CalvanaEngine,))
    JET.test_package(CalvanaEngine; mode=:typo)
end

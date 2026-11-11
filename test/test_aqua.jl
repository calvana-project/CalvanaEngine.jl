# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

using Aqua

@testset "Code quality (Aqua.jl)" begin
    Aqua.test_all(CalvanaEngine)
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Run the doctests alone, without building the documentation:
#
#     julia --project=docs docs/doctests.jl

include(joinpath(@__DIR__, "doctest_setup.jl"))

doctest(CalvanaEngine)

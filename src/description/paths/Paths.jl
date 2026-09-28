# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Paths

[`NodePath`](@ref), the address of a node in a logical tree, written as its names from the root
down.

A path is syntax: nothing here holds a tree or resolves a path against one. The tree resolves
paths, and a floorplan carries them to say which node each of its sites describes.
"""
module Paths

include("node_path.jl")

public NodePath

end # module Paths

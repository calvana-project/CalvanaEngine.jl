# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Paths

[`NodePath`](@ref), the address of a *Node* in a logical tree, written as its names from the
*Root* down.

A *Path* is syntax: nothing here holds a tree or resolves a *Path* against one. The tree
resolves *Paths*, and a *Floorplan* carries them to say which *Node* each of its *Sites*
describes.
"""
module Paths

include("node_path.jl")

public NodePath

end # module Paths

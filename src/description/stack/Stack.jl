# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Stack

The vertical structure of a chip: the materials it is built from, and its layers, each one
material at one thickness, resting on another.

A [`ChipStack`](@ref) holds the materials by name and the [`Layer`](@ref)s by name. A layer's
elevation is not written: it follows from what the layer rests on, up to a datum at elevation
`0`. What a layer covers in the plane, and what sits on it, is the floorplan's layer of the
same name.

| File | Holds |
|---|---|
| `layer.jl` | [`Material`](@ref), [`Interface`](@ref) and [`Layer`](@ref), each checking its own values |
| `chip_stack.jl` | [`ChipStack`](@ref), `push!`, [`elevation`](@ref) and [`validate_stack`](@ref) |

This package fixes no unit for a thickness or a material's properties.

Nothing here is exported: qualify a name as `CalvanaEngine.Stack.Layer`, or import it by name.
"""
module Stack

include("layer.jl")
include("chip_stack.jl")

# --- types ------------------------------------------------------------------------------
public ChipStack, Interface, Layer, Material, validate_stack

# --- reading a stack --------------------------------------------------------------------
public elevation

end # module Stack

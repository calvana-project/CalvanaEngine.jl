# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Stack

The vertical structure of a chip: the *Materials* it is built from, and its *Layers*, each
one *Material* at one thickness, resting on another.

A [`ChipStack`](@ref) holds the *Materials* by name and the [`Layer`](@ref)s by name. A
*Layer*'s *Elevation* is not written: it follows from what the *Layer* rests on, up to a
*Datum* at *Elevation* `0`. What a *Layer* covers in the plane, and what sits on it, is the
*Floorplan*'s *Layer* of the same name.

| File | Holds |
|---|---|
| `layer.jl` | [`Material`](@ref), [`Interface`](@ref) and [`Layer`](@ref), each checking its own values |
| `chip_stack.jl` | [`ChipStack`](@ref), `push!`, [`elevation`](@ref), [`contacts`](@ref) and [`validate_stack`](@ref) |

This package fixes no unit for a thickness or a *Material*'s properties.

Nothing here is exported: qualify a name as `CalvanaEngine.Stack.Layer`, or import it by
name.
"""
module Stack

include("layer.jl")
include("chip_stack.jl")

# --- types ------------------------------------------------------------------------------
public ChipStack, Interface, Layer, Material, validate_stack

# --- reading a stack --------------------------------------------------------------------
public elevation, contacts

end # module Stack

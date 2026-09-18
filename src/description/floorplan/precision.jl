# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The floorplan's precision is set here, in one line, and nowhere else.
#
# It is deliberately not the precision the engine computes with. A floorplan is written by an
# architect and read once; a simulation runs on it millions of times. The two have different
# reasons to pick a width, and tying them together would mean a decision made for the solver
# silently reopening a decision made for the document.
#
# Any concrete subtype of `Real` works, floating point or fixed point. An integer type does not
# -- not because it would fail to compile, but because it would offer exact arithmetic that the
# rest of this module immediately gives away again: coordinates here are measurements compared
# against a tolerance, and exact coordinates were considered for that job and set aside.
#
# Changing this line changes what a tolerance means. Defaults expressed as a fraction of a
# floorplan's size have to be written against `eps` of this type rather than as a literal, or
# they mean something different at every width.
"""
    Coordinate

The number type every floorplan coordinate, distance and area is held in.

This is the description tier's precision and is **not** the precision the engine computes with;
the two are free to differ and are set in different places.

!!! note "Changing this is a rebuild, not a runtime switch"
    It is a constant, so a floorplan cannot be held at two precisions at once. If that is ever
    wanted, [`AbstractRect`](@ref) and [`AbstractFootprint`](@ref) are the supertypes a second
    implementation joins at, and no existing signature has to change.
"""
const Coordinate = Float64

# Adding zero is what turns -0.0 into 0.0. Reflecting a coordinate of zero produces the
# negative one, and although it compares equal to the positive one it is not `isequal` to it --
# so a set of coordinates would keep both, and the column between them is a rectangle of no
# width that nothing downstream expects to exist. Adding the zero of `Coordinate` rather than a
# literal keeps a fixed-point coordinate in its own type. Every type here that stores a
# coordinate puts it through this first, so the rule lives in one place.
"""
    _canonical(value::Real) -> Coordinate

Return `value` at the module's precision, with a negative zero replaced by a positive one.
"""
_canonical(value::Real) = value + zero(Coordinate)

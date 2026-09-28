# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A later rework could hold materials and thicknesses apart from the graph of vertical supports.
"""
    ChipStack()

A chip's stack: the materials it is built from, and its layers, each by name.

- **Materials** are written into `stack.materials` directly: a material names nothing else,
  so there is nothing to check as one is added.
- **Layers** are added with `push!`, which checks each against the stack so far.
  [`validate_stack`](@ref) then checks what needs every layer in view.

# Examples
```jldoctest
julia> stack = ChipStack();

julia> stack.materials[:silicon] = Material(; conductivity=150, density=2330, specific_heat=700);

julia> push!(stack, Layer(:DIE; material=:silicon, thickness=0.7, datum=true));

julia> push!(stack, Layer(:CAP; material=:silicon, thickness=0.2, on=:DIE));

julia> elevation(stack, :CAP)
0.7
```
"""
struct ChipStack
    "The materials the layers and their interfaces name, by name."
    materials::Dict{Symbol,Material}
    "The layers, by name."
    layers::Dict{Symbol,Layer}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function ChipStack(materials::Dict{Symbol,Material}, layers::Dict{Symbol,Layer})
        return new(materials, layers)
    end
end

ChipStack() = ChipStack(Dict{Symbol,Material}(), Dict{Symbol,Layer}())

function Base.:(==)(a::ChipStack, b::ChipStack)
    return a.materials == b.materials && a.layers == b.layers
end

function Base.hash(stack::ChipStack, h::UInt)
    h = hash(:ChipStack, h)
    h = hash(stack.materials, h)
    return hash(stack.layers, h)
end

"""
    push!(stack::ChipStack, layer::Layer) -> ChipStack

Add `layer` to `stack`, and return `stack`.

A layer is added after the layer it rests on, so a stack is built from its datums outwards,
as a tree is built from its root down. The interfaces are checked by
[`validate_stack`](@ref), since a face may meet a layer added later.

Throws `ArgumentError` for a name the stack already holds, a support it does not hold, and a
material, of the layer or of one of its interfaces, that it does not hold.
"""
function Base.push!(stack::ChipStack, layer::Layer)
    haskey(stack.layers, layer.name) &&
        throw(ArgumentError("the stack already has a layer `$(layer.name)`"))
    support = _support(layer)
    (support === nothing || haskey(stack.layers, support)) || throw(
        ArgumentError(
            "layer `$(layer.name)` rests on `$(support)`, which the stack does not hold; " *
            "add a layer after the layer it rests on",
        ),
    )
    _check_materials(stack, layer)
    stack.layers[layer.name] = layer
    return stack
end

"""
    elevation(stack::ChipStack, name::Symbol) -> Float64

Return the elevation of the bottom face of the layer called `name`: `0` for a datum, and
otherwise found from what the layer rests on and the thicknesses along the way.

Its top face is at `elevation(stack, name) + stack.layers[name].thickness`. A layer hung
`below` another may be at a negative elevation.

Throws `ArgumentError` for a name the stack does not hold.

# Examples
```jldoctest
julia> stack = ChipStack();

julia> stack.materials[:silicon] = Material(; conductivity=150, density=2330, specific_heat=700);

julia> push!(stack, Layer(:DIE; material=:silicon, thickness=0.7, datum=true));

julia> push!(stack, Layer(:BASE; material=:silicon, thickness=1.5, below=:DIE));

julia> elevation(stack, :BASE)
-1.5
```
"""
function elevation(stack::ChipStack, name::Symbol)
    layer = get(stack.layers, name, nothing)
    layer === nothing && throw(ArgumentError("the stack has no layer `$(name)`"))
    on = layer.on
    on === nothing || return elevation(stack, on) + stack.layers[on].thickness
    below = layer.below
    below === nothing || return elevation(stack, below) - layer.thickness
    return 0.0
end

# The checks `push!` cannot make, because they need every layer in view, and a first pass
# over the supports, which `push!` guarantees but a direct write to `stack.layers` does not:
# `elevation` would recurse for ever on a cycle.
"""
    validate_stack(stack::ChipStack) -> ChipStack

Check that every layer of `stack` can be placed and that every interface covers a contact,
and return `stack`.

Two faces meet when they are at one elevation. The stack does not know where its layers lie
in the plane, so two faces meeting here need not touch in the floorplan: where a face meets
several layers, `with` names the ones an interface is for. Layers are checked in the order of
their names, so the same stack always fails on the same problem.
[`parse_config`](@ref CalvanaEngine.Description.Format.parse_config) runs it on every document
it reads, and [`emit_config`](@ref CalvanaEngine.Description.Format.emit_config) before it
writes.

# Errors

Throws `ArgumentError`, naming the layer:

- for a layer held under another name, a support the stack does not hold, or layers resting
  on each other in a cycle, which only a direct write to `stack.layers` can leave;
- for a material, of a layer or of an interface, that the stack does not hold;
- for an interface on a face that meets no layer, or naming in `with` a layer its face does
  not meet;
- for a contact covered by two interfaces, one on each of its faces.

# Examples
```jldoctest
julia> stack = ChipStack();

julia> stack.materials[:silicon] = Material(; conductivity=150, density=2330, specific_heat=700);

julia> stack.materials[:paste] = Material(; conductivity=5, density=2600, specific_heat=800);

julia> push!(stack, Layer(:DIE; material=:silicon, thickness=0.7, datum=true));

julia> paste = Interface(:top; material=:paste, thickness=0.1);

julia> push!(stack, Layer(:LID; material=:silicon, thickness=1.0, datum=true, interfaces=[paste]));

julia> validate_stack(stack)
ERROR: ArgumentError: the top face of layer `LID` carries an interface, and meets no layer
[...]
```
"""
function validate_stack(stack::ChipStack)
    names = sort!(collect(keys(stack.layers)))
    for name in names
        layer = stack.layers[name]
        layer.name === name || throw(
            ArgumentError("the stack holds layer `$(layer.name)` under the name `$(name)`"),
        )
        _check_support_chain(stack, layer)
        _check_materials(stack, layer)
    end
    bottoms = Dict(name => elevation(stack, name) for name in names)
    height = sum(stack.layers[name].thickness for name in names; init=0.0)
    covered = Dict{Tuple{Symbol,Symbol},Symbol}()
    for name in names, interface in stack.layers[name].interfaces
        _cover!(covered, stack, bottoms, height, name, interface)
    end
    return stack
end

"""
    _support(layer::Layer) -> Union{Nothing,Symbol}

Return the name of the layer `layer` rests on or against, or `nothing` for a datum.
"""
_support(layer::Layer) = layer.on === nothing ? layer.below : layer.on

"""
    _check_materials(stack::ChipStack, layer::Layer)

Validate that `stack` holds the material of `layer` and of each of its interfaces.
"""
function _check_materials(stack::ChipStack, layer::Layer)
    for material in
        (layer.material, (interface.material for interface in layer.interfaces)...)
        haskey(stack.materials, material) && continue
        held = sort!(collect(keys(stack.materials)))
        throw(
            ArgumentError(
                "layer `$(layer.name)` names the material `$(material)`, which the stack " *
                "does not hold; its materials are " *
                (isempty(held) ? "none" : join(("`$(name)`" for name in held), ", ")),
            ),
        )
    end
    return nothing
end

"""
    _check_support_chain(stack::ChipStack, layer::Layer)

Validate that the layers `layer` rests on, followed down to a datum, are all in `stack` and
never return to one already passed.
"""
function _check_support_chain(stack::ChipStack, layer::Layer)
    chain = Symbol[layer.name]
    support = _support(layer)
    while support !== nothing
        if support in chain
            cycle = chain[something(findfirst(==(support), chain)):end]
            throw(
                ArgumentError(
                    "layers rest on each other in a cycle: " *
                    join(("`$(name)`" for name in cycle), " → ") *
                    " → `$(support)`",
                ),
            )
        end
        next = get(stack.layers, support, nothing)
        next === nothing && throw(
            ArgumentError(
                "layer `$(last(chain))` rests on `$(support)`, which the stack does not hold",
            ),
        )
        push!(chain, support)
        support = _support(next)
    end
    return nothing
end

# Elevations are sums of thicknesses, so two faces meant to meet can differ in the last bits.
# The allowance scales with the stack's height, which bounds every elevation's magnitude.
"""
    _meets(a::Float64, b::Float64, height::Float64) -> Bool

Return whether the elevations `a` and `b` are one, in a stack `height` tall.
"""
_meets(a::Float64, b::Float64, height::Float64) = abs(a - b) <= sqrt(eps(Float64)) * height

"""
    _cover!(covered, stack::ChipStack, bottoms, height, name::Symbol, interface::Interface)

Validate that `interface`, on layer `name`, covers at least one contact and only contacts its
face makes, and record each contact it covers in `covered`, keyed by the lower layer and then
the upper one, with the layer carrying it.

`bottoms` holds each layer's elevation, and `height` is the stack's.
"""
function _cover!(
    covered::Dict{Tuple{Symbol,Symbol},Symbol},
    stack::ChipStack,
    bottoms::Dict{Symbol,Float64},
    height::Float64,
    name::Symbol,
    interface::Interface,
)
    top(other) = bottoms[other] + stack.layers[other].thickness
    below = interface.face === :bottom
    level = below ? bottoms[name] : top(name)
    across = [
        other for other in sort!(collect(keys(bottoms))) if
        other !== name && _meets(below ? top(other) : bottoms[other], level, height)
    ]
    face = "the $(interface.face) face of layer `$(name)`"
    isempty(across) &&
        throw(ArgumentError("$(face) carries an interface, and meets no layer"))
    for other in interface.with
        other in across && continue
        reason =
            haskey(stack.layers, other) ? "does not meet that face" : "is not in the stack"
        throw(ArgumentError("the interface on $(face) names `$(other)`, which $(reason)"))
    end
    for other in (isempty(interface.with) ? across : interface.with)
        contact = below ? (other, name) : (name, other)
        carrier = get(covered, contact, nothing)
        carrier === nothing || throw(
            ArgumentError(
                "the contact between `$(contact[1])` and `$(contact[2])` is covered by " *
                "an interface on layer `$(carrier)` and another on layer `$(name)`; keep " *
                "one, or name the layers each is for with `with`",
            ),
        )
        covered[contact] = name
    end
    return nothing
end

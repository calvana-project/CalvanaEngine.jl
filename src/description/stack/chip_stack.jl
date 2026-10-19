# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A later rework could hold materials and thicknesses apart from the vertical support graph.
"""
    ChipStack()

A chip's *Stack*: the *Materials* it is built from, and its *Layers*, each by name.

- **Materials** are written into `stack.materials` directly: a *Material* names nothing
  else, so there is nothing to check as one is added.
- **Layers** are added with `push!`, in any order: a *Layer* may name a support added after
  it. [`validate_stack`](@ref) then checks what needs every *Layer* in view.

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
    "The *Materials* the *Layers* and their *Interfaces* name, by name."
    materials::Dict{Symbol,Material}
    "The *Layers*, by name."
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

*Layers* may be added in any order, so `push!(stack, lid, die)` holds a lid resting `on` the
die as well as `push!(stack, die, lid)` does. What the *Layer* rests on and its *Interfaces*
are checked by [`validate_stack`](@ref), since both may name a *Layer* added later.

Throws `ArgumentError` for a name the *Stack* already holds, and for a *Material*, of the
*Layer* or of one of its *Interfaces*, that it does not hold.
"""
function Base.push!(stack::ChipStack, layer::Layer)
    haskey(stack.layers, layer.name) &&
        throw(ArgumentError("the stack already has a layer `$(layer.name)`"))
    _check_materials(stack, layer)
    stack.layers[layer.name] = layer
    return stack
end

# A walk rather than a recursion, so that a cycle, which layers added in any order can form,
# is an error naming it and not a stack overflow.
"""
    elevation(stack::ChipStack, name::Symbol) -> Float64

Return the *Elevation* of the bottom face of the *Layer* called `name`: `0` for a *Datum*,
and otherwise found from what the *Layer* rests on and the thicknesses along the way.

Its top face is at `elevation(stack, name) + stack.layers[name].thickness`. A *Layer* hung
`below` another may be at a negative *Elevation*.

Throws `ArgumentError` for a name the *Stack* does not hold, and, naming the *Layers*, for a
support along the way that the *Stack* does not hold and for *Layers* resting on each other
in a cycle.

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
    chain = Symbol[name]
    z = 0.0
    while (support = _support(layer)) !== nothing
        if support in chain
            cycle = chain[something(findfirst(==(support), chain)):end]
            throw(
                ArgumentError(
                    "layers rest on each other in a cycle: " *
                    join(("`$(held)`" for held in cycle), " → ") *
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
        z += layer.on === nothing ? -layer.thickness : next.thickness
        push!(chain, support)
        layer = next
    end
    return z
end

"""
    contacts(stack::ChipStack)
        -> Vector{@NamedTuple{lower::Symbol, upper::Symbol, interface::Union{Nothing,Interface}}}

Return every *Contact* of `stack`: each two *Layers* where the top of `lower` meets the
bottom of `upper`, with the [`Interface`](@ref) that covers the *Contact*, or `nothing`.
Sorted by `lower`, then by `upper`.

Two faces meet when their *Elevations* are one, allowing for the rounding of the
thicknesses summed to reach them. Where the *Layers* lie in the plane is the *Floorplan*'s,
so two *Layers* in *Contact* here need not touch there.

For a *Stack* that [`validate_stack`](@ref) accepts. Throws what [`elevation`](@ref) throws.

# Examples
```jldoctest
julia> stack = ChipStack();

julia> stack.materials[:silicon] = Material(; conductivity=150, density=2330, specific_heat=700);

julia> stack.materials[:paste] = Material(; conductivity=5, density=2600, specific_heat=800);

julia> push!(stack, Layer(:DIE; material=:silicon, thickness=0.7, datum=true));

julia> paste = Interface(:bottom; material=:paste, thickness=0.1);

julia> push!(stack, Layer(:SINK; material=:silicon, thickness=5, on=:DIE, interfaces=[paste]));

julia> only(contacts(stack)).upper, only(contacts(stack)).interface === paste
(:SINK, true)
```
"""
function contacts(stack::ChipStack)
    names = sort!(collect(keys(stack.layers)))
    bottoms = Dict(name => elevation(stack, name) for name in names)
    height = sum(stack.layers[name].thickness for name in names; init=0.0)
    found = @NamedTuple{lower::Symbol, upper::Symbol, interface::Union{Nothing,Interface}}[]
    for lower in names, upper in _across(stack, bottoms, height, lower, :top)
        push!(found, (; lower, upper, interface=_covering(stack, lower, upper)))
    end
    return found
end

"""
    _covering(stack::ChipStack, lower::Symbol, upper::Symbol) -> Union{Nothing,Interface}

Return the *Interface* on the top face of `lower` or the bottom face of `upper` that covers
their *Contact*, or `nothing` where none does.
"""
function _covering(stack::ChipStack, lower::Symbol, upper::Symbol)
    for (name, face, other) in ((lower, :top, upper), (upper, :bottom, lower))
        for interface in stack.layers[name].interfaces
            interface.face === face || continue
            (isempty(interface.with) || other in interface.with) && return interface
        end
    end
    return nothing
end

"""
    _across(stack::ChipStack, bottoms, height, name::Symbol, face::Symbol) -> Vector{Symbol}

Return, sorted, the *Layers* whose opposite face meets the `face` (`:top` or `:bottom`) of
*Layer* `name`. `bottoms` holds each *Layer*'s *Elevation*, and `height` is the *Stack*'s.
"""
function _across(
    stack::ChipStack,
    bottoms::Dict{Symbol,Float64},
    height::Float64,
    name::Symbol,
    face::Symbol,
)
    top(other) = bottoms[other] + stack.layers[other].thickness
    below = face === :bottom
    level = below ? bottoms[name] : top(name)
    return [
        other for other in sort!(collect(keys(bottoms))) if
        other !== name && _meets(below ? top(other) : bottoms[other], level, height)
    ]
end

# The checks `push!` cannot make, because they need every layer in view. The supports are
# checked by computing every elevation, which walks each one's chain down to its datum.
"""
    validate_stack(stack::ChipStack) -> ChipStack

Check that every *Layer* of `stack` can be placed and that every *Interface* covers a
*Contact*, and return `stack`.

Two faces meet when they are at one *Elevation*. The *Stack* does not know where its
*Layers* lie in the plane, so two faces meeting here need not touch in the *Floorplan*:
where a face meets several *Layers*, `with` names the ones an *Interface* is for. *Layers*
are checked in the order of their names, so the same *Stack* always fails on the same
problem. [`parse_config`](@ref CalvanaEngine.Description.Format.parse_config) runs it on
every document it reads, and
[`emit_config`](@ref CalvanaEngine.Description.Format.emit_config) before it writes.

# Errors

Throws `ArgumentError`, naming the *Layer*:

- for a *Layer* held under another name, which only a direct write to `stack.layers` can
  leave;
- for a *Material*, of a *Layer* or of an *Interface*, that the *Stack* does not hold;
- for a support the *Stack* does not hold, or *Layers* resting on each other in a cycle;
- for an *Interface* on a face that meets no *Layer*, or naming in `with` a *Layer* its face
  does not meet;
- for a *Contact* covered by two *Interfaces*, one on each of its faces.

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

Return the name of the *Layer* `layer` rests on or against, or `nothing` for a *Datum*.
"""
_support(layer::Layer) = layer.on === nothing ? layer.below : layer.on

"""
    _check_materials(stack::ChipStack, layer::Layer)

Validate that `stack` holds the *Material* of `layer` and of each of its *Interfaces*.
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

# Elevations are sums of thicknesses, so two faces meant to meet can differ in the last bits.
# The allowance scales with the stack's height, which bounds every elevation's magnitude.
"""
    _meets(a::Float64, b::Float64, height::Float64) -> Bool

Return whether the *Elevations* `a` and `b` are one, in a *Stack* `height` tall.
"""
_meets(a::Float64, b::Float64, height::Float64) = abs(a - b) <= sqrt(eps(Float64)) * height

"""
    _cover!(covered, stack::ChipStack, bottoms, height, name::Symbol, interface::Interface)

Validate that `interface`, on *Layer* `name`, covers at least one *Contact* and only
*Contacts* its face makes, and record each *Contact* it covers in `covered`, keyed by the
lower *Layer* and then the upper one, with the *Layer* carrying it.

`bottoms` holds each *Layer*'s *Elevation*, and `height` is the *Stack*'s.
"""
function _cover!(
    covered::Dict{Tuple{Symbol,Symbol},Symbol},
    stack::ChipStack,
    bottoms::Dict{Symbol,Float64},
    height::Float64,
    name::Symbol,
    interface::Interface,
)
    below = interface.face === :bottom
    across = _across(stack, bottoms, height, name, interface.face)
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

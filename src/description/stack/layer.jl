# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Material(; conductivity, density, specific_heat)

The thermal properties of one *Material* of a chip's *Stack*.

- **`conductivity`** says how readily heat flows through the *Material*.
- **`density`** and **`specific_heat`**: their product is the heat the *Material* stores per
  unit of volume for each degree it warms.

Each is a positive number in SI: W/(m·K), kg/m³ and J/(kg·K). `density` and `specific_heat` may
be `Inf`: such a *Material* stores any heat without warming, which is how an ambient that
takes the heat away is written.

Throws `ArgumentError` for a value that is zero, negative or `NaN`, and for an infinite
`conductivity`.

# Examples
```jldoctest
julia> copper = Material(; conductivity=400, density=8960, specific_heat=385);

julia> copper.conductivity
400.0

julia> Material(; conductivity=25, density=Inf, specific_heat=Inf).specific_heat
Inf
```
"""
struct Material
    "How readily heat flows through the *Material*."
    conductivity::Float64
    "The *Material*'s mass per unit of volume; `Inf` for an ambient."
    density::Float64
    "The heat that warms a unit of the *Material*'s mass by one degree; `Inf` for an ambient."
    specific_heat::Float64

    # Validates: the arguments are the fields, so a check in an outer constructor would leave
    # the generated one as a way around it.
    function Material(conductivity::Real, density::Real, specific_heat::Real)
        _check_positive("a material's `conductivity`", conductivity)
        _check_positive("a material's `density`", density; finite=false)
        _check_positive("a material's `specific_heat`", specific_heat; finite=false)
        return new(conductivity, density, specific_heat)
    end
end

function Material(; conductivity::Real, density::Real, specific_heat::Real)
    return Material(conductivity, density, specific_heat)
end

"""
    Interface(face::Symbol; material::Symbol, thickness::Real, with=Symbol[])

A thin film on one face of a [`Layer`](@ref), such as a thermal paste or a bond line, added
to the *Contacts* that face makes.

- **`face`** is `:top` or `:bottom`.
- **`material`** names a [`Material`](@ref) of the *Stack*, and **`thickness`** is the
  film's. The film adds the resistance and the heat capacity of that much *Material* to each
  *Contact* it covers. It has no height of its own: no *Layer*'s *Elevation* changes for it.
- **`with`** names the *Layers* on the other side of the face whose *Contacts* it covers.
  Left empty, it covers every *Contact* of the face.

`with` is held sorted, so its order carries nothing.

Throws `ArgumentError` for a face other than `:top` or `:bottom`, a thickness that is not
positive and finite, and a *Layer* named twice in `with`. Whether the *Stack* holds
`material` and the *Layers* of `with` is checked by [`validate_stack`](@ref).

# Examples
```jldoctest
julia> paste = Interface(:bottom; material=:tim_paste, thickness=0.1, with=[:IOD, :CCD_0]);

julia> paste.with
2-element Vector{Symbol}:
 :CCD_0
 :IOD
```
"""
struct Interface
    "The face of its *Layer* the film is on: `:top` or `:bottom`."
    face::Symbol
    "The name of the film's *Material*."
    material::Symbol
    "The film's thickness."
    thickness::Float64
    "The *Layers* across the face whose *Contacts* the film covers, sorted; empty for every one."
    with::Vector{Symbol}

    # Validates and canonicalises: the arguments are the fields, and `with` is sorted, so two
    # interfaces naming the same layers are equal.
    function Interface(
        face::Symbol, material::Symbol, thickness::Real, with::Vector{Symbol}
    )
        face in (:top, :bottom) || throw(
            ArgumentError("an interface's face is `:top` or `:bottom`, not `:$(face)`")
        )
        _check_positive("an interface's `thickness`", thickness)
        names = sort(with)
        for index in 2:length(names)
            names[index] === names[index - 1] && throw(
                ArgumentError(
                    "an interface names the layer `$(names[index])` twice in `with`"
                ),
            )
        end
        return new(face, material, thickness, names)
    end
end

function Interface(
    face::Symbol; material::Symbol, thickness::Real, with::AbstractVector{Symbol}=Symbol[]
)
    return Interface(face, material, thickness, Symbol[name for name in with])
end

function Base.:(==)(a::Interface, b::Interface)
    return a.face === b.face &&
           a.material === b.material &&
           a.thickness == b.thickness &&
           a.with == b.with
end

function Base.hash(interface::Interface, h::UInt)
    h = hash(:Interface, h)
    h = hash(interface.face, h)
    h = hash(interface.material, h)
    h = hash(interface.thickness, h)
    return hash(interface.with, h)
end

"""
    Layer(name::Symbol; material::Symbol, thickness::Real, datum=false, on=nothing,
          below=nothing, interfaces=Interface[])

One *Layer* of a chip's *Stack*: a slab of one *Material*, `thickness` thick, whose
*Elevation* follows from what it rests on.

Exactly one of three says where it sits:

- **`datum=true`**: its bottom is at *Elevation* `0`. A *Stack* may have several *Datums*.
- **`on`**: its bottom rests on the top of the *Layer* named `on`.
- **`below`**: its top rests against the bottom of the *Layer* named `below`.

**`material`** names a [`Material`](@ref) of the *Stack*. **`interfaces`** are the films on
its faces, at most one covering each *Contact*; see [`Interface`](@ref). They are held
sorted by face and then by the *Layers* they name, so their order carries nothing.

What the *Layer* covers in the plane is the *Floorplan*'s *Layer* of the same name.

# Errors

Throws `ArgumentError` for:

- a thickness that is not positive and finite;
- none, or more than one, of `datum`, `on` and `below`, or a *Layer* resting on itself;
- two *Interfaces* covering one *Contact*: two on one face where either covers the whole
  face, or one *Layer* named by two on one face.

Whether the *Stack* holds the *Material* is checked when the *Layer* is added with `push!`,
and whether it holds the support by [`validate_stack`](@ref).

# Examples
```jldoctest
julia> lid = Layer(:LID; material=:copper, thickness=1.0, on=:CCD_0);

julia> lid.on, lid.below
(:CCD_0, nothing)

julia> Layer(:LID; material=:copper, thickness=1.0)
ERROR: ArgumentError: layer `LID` states none of `datum`, `on` and `below`; a layer is a datum, or rests on another layer
[...]
```
"""
struct Layer
    "The *Layer*'s name, which its *Layer* in the *Floorplan* shares."
    name::Symbol
    "The name of the *Layer*'s *Material*."
    material::Symbol
    "The *Layer*'s thickness."
    thickness::Float64
    "The *Layer* whose top this *Layer*'s bottom rests on, or `nothing`."
    on::Union{Nothing,Symbol}
    "The *Layer* whose bottom this *Layer*'s top rests against, or `nothing`."
    below::Union{Nothing,Symbol}
    "The films on the *Layer*'s faces, sorted by face and then by the *Layers* they name."
    interfaces::Vector{Interface}

    # Validates and canonicalises. A layer with neither `on` nor `below` is a datum; saying so
    # is the keyword constructor's job, since being a datum is not a field.
    function Layer(
        name::Symbol,
        material::Symbol,
        thickness::Real,
        on::Union{Nothing,Symbol},
        below::Union{Nothing,Symbol},
        interfaces::Vector{Interface},
    )
        _check_positive("the `thickness` of layer `$(name)`", thickness)
        (on === nothing || below === nothing) || throw(
            ArgumentError(
                "layer `$(name)` rests both `on` `$(on)` and `below` `$(below)`; a layer " *
                "rests on one other layer",
            ),
        )
        name in (on, below) && throw(ArgumentError("layer `$(name)` rests on itself"))
        sorted = sort(interfaces; by=interface -> (interface.face, interface.with))
        _check_faces(name, sorted)
        return new(name, material, thickness, on, below, sorted)
    end
end

function Layer(
    name::Symbol;
    material::Symbol,
    thickness::Real,
    datum::Bool=false,
    on::Union{Nothing,Symbol}=nothing,
    below::Union{Nothing,Symbol}=nothing,
    interfaces::AbstractVector{Interface}=Interface[],
)
    stated = count((datum, on !== nothing, below !== nothing))
    stated == 1 || throw(
        ArgumentError(
            "layer `$(name)` states $(stated == 0 ? "none" : "more than one") of " *
            "`datum`, `on` and `below`; a layer is a datum, or rests on another layer",
        ),
    )
    return Layer(
        name,
        material,
        thickness,
        on,
        below,
        Interface[interface for interface in interfaces],
    )
end

function Base.:(==)(a::Layer, b::Layer)
    return a.name === b.name &&
           a.material === b.material &&
           a.thickness == b.thickness &&
           a.on === b.on &&
           a.below === b.below &&
           a.interfaces == b.interfaces
end

function Base.hash(layer::Layer, h::UInt)
    h = hash(:Layer, h)
    h = hash(layer.name, h)
    h = hash(layer.material, h)
    h = hash(layer.thickness, h)
    h = hash(layer.on, h)
    h = hash(layer.below, h)
    return hash(layer.interfaces, h)
end

"""
    _check_faces(name::Symbol, interfaces::Vector{Interface})

Validate that no two of the *Interfaces* of *Layer* `name` cover one *Contact* from the same
face: where a face carries several, none covers the whole face and no *Layer* is named
twice.
"""
function _check_faces(name::Symbol, interfaces::Vector{Interface})
    for face in (:bottom, :top)
        on_face = [interface for interface in interfaces if interface.face === face]
        length(on_face) > 1 || continue
        any(interface -> isempty(interface.with), on_face) && throw(
            ArgumentError(
                "the $(face) face of layer `$(name)` carries $(length(on_face)) " *
                "interfaces, and one covers the whole face; name the layers each is for " *
                "with `with`",
            ),
        )
        named = Symbol[]
        for interface in on_face, other in interface.with
            other in named && throw(
                ArgumentError(
                    "the $(face) face of layer `$(name)` carries two interfaces for " *
                    "layer `$(other)`",
                ),
            )
            push!(named, other)
        end
    end
    return nothing
end

"""
    _check_positive(what::AbstractString, value::Real; finite=true)

Validate that `value` is positive, and finite unless `finite` is `false`, naming `what` in
the `ArgumentError` thrown otherwise.
"""
function _check_positive(what::AbstractString, value::Real; finite::Bool=true)
    value > 0 && (!finite || isfinite(value)) && return nothing
    bound = finite ? "positive and finite" : "positive"
    return throw(ArgumentError("$(what) must be $(bound), not $(value)"))
end

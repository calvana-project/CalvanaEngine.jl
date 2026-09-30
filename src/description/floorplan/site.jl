# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Mutable because that is the shape the logical tree already has for the same job: a node is
# edited in place. Immutability belongs to geometry, where equality means the region; an
# authored site is the thing an edit rewrites, so it mirrors the tree rather than the region.
"""
    Site(; path=nothing, name=nothing, origin=Point(0, 0), orientation=R0, footprint=nothing,
         extent=nothing, subdivision=nothing, vertical_coupling=nothing, from=nothing)

One entry of a *Floorplan*: what it says about one *Node* of the logical tree, or a *Frame*
that positions what it holds.

- **`path`** names the *Node*. A relative *Path* is read from the *Node* named by the
  nearest *Site* above that has a *Path*, or from the root where none has, so a *Site* with
  *Path* `CORE_0` names a different core under each parent. A *Site* with no *Path* is
  *Unbound*: it names no *Node*, and the *Paths* of the *Sites* it holds are read through
  it, from the *Site* above.
- **`origin`** and **`orientation`** place the *Site*'s *Frame* in its parent's: a point `p`
  of the *Site* is `origin + transform(p, orientation)` in the parent. Every *Region* of the
  *Site* and every *Site* it holds is read in that *Frame*, so one *Region* value is
  different silicon under a different parent.
- **`footprint`** is the *Region* the *Node* occupies. Only a *Leaf*'s *Site* carries one.
- **`extent`** is the *Region* the *Site* claims, as declared: a *Region*, or `:boundingbox`
  for the box around what the *Site* holds. [`extent`](@ref) returns the *Extent*, declared
  or computed.
- **`name`** makes the *Site* a *Template*, which other *Sites* place with `from`.
- **`from`** makes the *Site* a *Placement* of that *Template*: its *Footprint*, *Extent*
  and the *Sites* it holds are the *Template*'s, read in this *Site*'s *Frame*.
- **`subdivision`**, a [`Subdivision`](@ref), cuts the *Footprint* into *Tiles*; where it
  is `nothing` the *Footprint* is not cut. On a *Layer*'s root, it cuts the *Layer*'s
  *Outline* instead (see [`ChipFloorplan`](@ref)).
  **`vertical_coupling`** multiplies vertical conduction through the *Site*, `1` where not
  given.

A rectangle is accepted wherever a *Region* is, and every *Region* is held as an `AARegion`.
A *Site* may hold and state nothing while it is built; `push!` adds the *Sites* it holds.

Each keyword is also a field of the same name, read as `site.origin`, and `site.contains`
holds the *Sites* it holds, in the order they were added. `push!`, [`translate!`](@ref),
[`orient!`](@ref), [`transform!`](@ref), [`scale!`](@ref) and [`bind!`](@ref) change them.

# Errors

Throws `ArgumentError` for:

- the empty *Path*, since leaving `path` out is how a *Site* names no *Node*;
- an `extent` that is a `Symbol` other than `:boundingbox`;
- a `footprint`, `extent`, `subdivision` or `vertical_coupling` beside `from`, since a
  *Placement* takes all four from its *Template*;
- a negative `vertical_coupling`.

Note that a *Site* is mutable and is never copied when it is added: `push!` inserts the
*Site* itself, so an edit to it after adding it is an edit to the *Floorplan*.

# Examples
```jldoctest
julia> core = Site(; name=:core, footprint=AARect(0, 0, 3, 5));

julia> placed = Site(; from=core, path="CORE_1", origin=(4, 0), orientation=R90);

julia> footprint(placed)
AARegion(AARect(0.0, 0.0, 3.0, 5.0))

julia> haspath(core), haspath(placed)
(false, true)
```

See also [`ChipFloorplan`](@ref), [`bind!`](@ref) and [`extent`](@ref).
"""
mutable struct Site
    "The *Path* naming this *Site*'s *Node*, or `nothing` for a *Site* that names none."
    path::Union{Nothing,NodePath}
    "The *Template* name this *Site* is placed by, or `nothing` for a *Site* that is no *Template*."
    name::Union{Nothing,Symbol}
    "The point of the parent's *Frame* where this *Site*'s *Frame* has its origin."
    origin::Point
    "This *Site*'s *Frame* *Orientation*, against its parent's."
    orientation::Orientation
    "The declared *Extent*: a *Region* in this *Site*'s *Frame*, `:boundingbox`, or `nothing`."
    extent::Union{Nothing,AARegion,Symbol}
    "The *Region* this *Site*'s *Node* occupies, in this *Site*'s *Frame*, or `nothing`."
    footprint::Union{Nothing,AARegion}
    "The *Sites* this one holds, in the order they were added."
    const contains::Vector{Site}
    "The *Subdivision* splitting the *Footprint*, or a *Layer*'s *Outline*, into *Tiles*, or `nothing`."
    subdivision::Union{Nothing,Subdivision}
    "The multiplier on vertical conduction through this *Site*."
    vertical_coupling::Coordinate
    "The *Template* this *Site* is a *Placement* of, or `nothing` where it carries its own geometry."
    from::Union{Nothing,Site}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function Site(
        path::Union{Nothing,NodePath},
        name::Union{Nothing,Symbol},
        origin::Point,
        orientation::Orientation,
        extent::Union{Nothing,AARegion,Symbol},
        footprint::Union{Nothing,AARegion},
        contains::Vector{Site},
        subdivision::Union{Nothing,Subdivision},
        vertical_coupling::Coordinate,
        from::Union{Nothing,Site},
    )
        return new(
            path,
            name,
            origin,
            orientation,
            extent,
            footprint,
            contains,
            subdivision,
            vertical_coupling,
            from,
        )
    end
end

function Site(;
    path::Union{Nothing,NodePath,AbstractString,Symbol}=nothing,
    name::Union{Nothing,Symbol,AbstractString}=nothing,
    origin::Union{Point,Tuple{Real,Real}}=Point(0, 0),
    orientation::Orientation=R0,
    footprint=nothing,
    extent=nothing,
    subdivision::Union{Nothing,Subdivision}=nothing,
    vertical_coupling::Union{Nothing,Real}=nothing,
    from::Union{Nothing,Site}=nothing,
)
    if from !== nothing
        stated = [
            field for (field, value) in (
                :footprint => footprint,
                :extent => extent,
                :subdivision => subdivision,
                :vertical_coupling => vertical_coupling,
            ) if value !== nothing
        ]
        isempty(stated) || throw(
            ArgumentError(
                "a placement takes its geometry from its template, so it cannot also carry " *
                join(("`$(field)`" for field in stated), ", "),
            ),
        )
    end
    coupling = vertical_coupling === nothing ? 1 : vertical_coupling
    coupling < 0 && throw(
        ArgumentError(
            "`vertical_coupling` multiplies a conductance, so it cannot be negative; " *
            "got $(coupling)",
        ),
    )
    return Site(
        _site_path(path),
        name === nothing ? nothing : Symbol(name),
        convert(Point, origin),
        orientation,
        _site_extent(extent),
        _site_region(footprint, "footprint"),
        Site[],
        subdivision,
        Coordinate(coupling),
        from,
    )
end

"""
    _site_path(path) -> Union{Nothing,NodePath}

Return `path` as a [`NodePath`](@ref), passing `nothing` through unchanged.

Throws `ArgumentError` for the empty *Path*, which names no *Node*: a *Site* that names none
has no *Path* at all.
"""
_site_path(::Nothing) = nothing
_site_path(path::AbstractString) = _site_path(NodePath(path))
_site_path(path::Symbol) = _site_path(NodePath(String(path)))
function _site_path(path::NodePath)
    (path.absolute || !isempty(path)) || throw(
        ArgumentError(
            "the empty path names no node; leave the path out, or give `nothing`, for a " *
            "site that names none",
        ),
    )
    return path
end

"""
    _site_region(region, field::AbstractString) -> Union{Nothing,AARegion}

Return `region`, a rectangle or a *Region*, as an `AARegion`, passing `nothing` through.

`field` names the keyword in the error, so a value the *Site* cannot hold is reported
against the keyword the caller wrote.
"""
_site_region(::Nothing, ::AbstractString) = nothing
_site_region(region::Union{AARect,AARegion}, ::AbstractString) = AARegion(region)
function _site_region(region, field::AbstractString)
    return throw(
        ArgumentError("`$(field)` takes a rectangle or a region, got $(typeof(region))")
    )
end

"""
    _site_extent(extent) -> Union{Nothing,AARegion,Symbol}

Return a declared *Extent* as a [`Site`](@ref) holds it: a *Region*, `:boundingbox`, or
`nothing`.

Throws `ArgumentError` for any other `Symbol`.
"""
function _site_extent(extent::Symbol)
    extent === :boundingbox || throw(
        ArgumentError(
            "`extent` takes a region or `:boundingbox`, the one word it knows; got " *
            ":$(extent)",
        ),
    )
    return extent
end
_site_extent(extent) = _site_region(extent, "extent")

"""
    template(site::Site) -> Union{Nothing,Site}

Return the *Template* `site` is a *Placement* of, or `nothing` if `site` carries its own
geometry.

The result may itself be a *Placement* of another *Template*; [`geometry`](@ref) follows the
chain to the *Site* that holds the geometry.
"""
template(site::Site) = site.from

"""
    geometry(site::Site) -> Site

Return the *Site* that holds the geometry `site` shows.

That is `site` itself when it carries its own geometry. For a *Placement* it is the
*Template* at the end of its chain of references, whose *Footprint*, *Extent* and held
*Sites* are drawn in `site`'s *Frame*, not in the *Template*'s.
"""
function geometry(site::Site)
    source = site.from
    return source === nothing ? site : geometry(source)
end

"""
    footprint(site::Site) -> Union{Nothing,AARegion}

Return the *Region* `site`'s *Node* occupies, in `site`'s own *Frame*, following a
*Template* reference, or `nothing` where it has none.
"""
footprint(site::Site) = geometry(site).footprint

"""
    _declared_extent(site::Site) -> Union{Nothing,AARegion,Symbol}

Return the *Extent* `site` declares, following a *Template* reference: a *Region*,
`:boundingbox`, or `nothing`.

Unlike [`extent`](@ref), this does not change as *Sites* are added below `site`.
"""
_declared_extent(site::Site) = geometry(site).extent

"""
    extent(site::Site) -> AARegion

Return the *Region* `site` claims, in its own *Frame*.

- **Declared as a region**, it is that *Region*, whatever the *Site* holds.
- **Declared as `:boundingbox`**, it is the *Bounding box* of what the *Site* holds.
- **Not declared**, it is what the *Site* holds and nothing around it: the empty *Region*
  for a *Site* that holds nothing.

What a *Site* holds is its own *Footprint* and the *Extent* of each *Site* it contains,
carried into its *Frame* by that *Site*'s origin and *Orientation*. A *Placement* holds what
its *Template* holds. The result is computed on each call, so it follows every edit made
below `site`.

# Examples
```jldoctest
julia> group = Site(; origin=(10, 0));

julia> push!(group, Site(; path="CORE_0", footprint=AARect(0, 0, 3, 5)));

julia> push!(group, Site(; path="CORE_1", footprint=AARect(0, 0, 3, 5), origin=(4, 0)));

julia> extent(group)
AARegion(AARect(0.0, 0.0, 3.0, 5.0), AARect(4.0, 0.0, 7.0, 5.0))
```
"""
function extent(site::Site)
    declared = _declared_extent(site)
    declared isa AARegion && return declared
    held = _contents(geometry(site))
    (declared === :boundingbox && !isempty(held)) || return held
    return AARegion(boundingbox(held))
end

"""
    _contents(site::Site) -> AARegion

Return the union of `site`'s own *Footprint* and the *Extents* of the *Sites* it holds, in
`site`'s *Frame*, without following a *Template* reference.
"""
function _contents(site::Site)
    own = site.footprint
    held = own === nothing ? AARegion() : own
    for child in site.contains
        held = held ∪ _to_parent(extent(child), child)
    end
    return held
end

"""
    _to_parent(region, site::Site)

Return `region`, written in `site`'s *Frame*, as it is in the *Frame* of `site`'s parent:
turned by `site`'s *Orientation* about `site`'s own origin, then moved to that origin.
"""
function _to_parent(region, site::Site)
    return translate(transform(region, site.orientation), site.origin)
end

"""
    haspath(site::Site) -> Bool

Return whether `site` names a *Node*, through a *Path* given by `Site(; path)` or
[`bind!`](@ref).

A relative *Path* names a *Node* only through the *Sites* above it, so `true` does not say
which *Node*. A *Site* without a *Path* is *Unbound*: it positions what it holds and names
nothing.
"""
haspath(site::Site) = site.path !== nothing

"""
    _describe(site::Site) -> String

Return a short name for `site`, for an error message that has to say which one.
"""
function _describe(site::Site)
    named = site.name
    named === nothing || return "template `$(named)`"
    bound = site.path
    bound === nothing || return "the site at `$(string(bound))`"
    return "an unbound site"
end

function Base.show(io::IO, site::Site)
    print(io, "Site(")
    bound = site.path
    bound === nothing || print(io, "path=", repr(string(bound)), ", ")
    named = site.name
    named === nothing || print(io, "name=", repr(named), ", ")
    print(io, "origin=", site.origin)
    site.orientation === R0 || print(io, ", orientation=", Symbol(site.orientation))
    source = site.from
    source === nothing || print(io, ", from=", _describe(source))
    isempty(site.contains) || print(io, ", ", length(site.contains), " contained")
    return print(io, ")")
end

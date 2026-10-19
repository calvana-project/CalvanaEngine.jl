# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    FlatSite(path, footprint, claim, declared_extent, subdivision)

One *Site* that names a *Node*, as it lands in the global *Frame*: what a
[`FlatFloorplan`](@ref) holds for each such *Site*.

Every *Region* is in the global *Frame*, carried there through the *Site*'s own origin and
*Orientation* and those of every *Site* above it. A *Placement* shows its *Template*'s
*Footprint*, *Extent* and *Subdivision*.

- **`path`** is the absolute *Path* of the *Node* the *Site* names.
- **`footprint`** is the *Region* the *Node* occupies, or `nothing` where the *Site* states
  none.
- **`claim`** is the *Node*'s *Claim*: the *Site*'s *Extent*, declared or computed.
- **`declared_extent`** is the *Extent* the *Site* declares as a *Region*, or `nothing`
  where it declares none or declares `:boundingbox`.
- **`subdivision`** is the [`Subdivision`](@ref) the *Site* states to cut its *Footprint*,
  or `nothing` where it states none. A *Subdivision* is not inherited: one written on a
  *Site* above does not reach this one.

Each is a field of the same name. Two `FlatSite`s are equal when all their fields are.
"""
struct FlatSite
    "The absolute *Path* of the *Node* the *Site* names."
    path::NodePath
    "The *Region* the *Node* occupies, in the global *Frame*, or `nothing` where none is."
    footprint::Union{Nothing,AARegion}
    "The *Node*'s *Claim*: the *Site*'s *Extent*, in the global *Frame*."
    claim::AARegion
    "The *Extent* the *Site* declares as a *Region*, in the global *Frame*, or `nothing`."
    declared_extent::Union{Nothing,AARegion}
    "The *Subdivision* the *Site* states to cut its *Footprint*, or `nothing`."
    subdivision::Union{Nothing,Subdivision}
end

function Base.:(==)(a::FlatSite, b::FlatSite)
    return a.path == b.path &&
           a.footprint == b.footprint &&
           a.claim == b.claim &&
           a.declared_extent == b.declared_extent &&
           a.subdivision == b.subdivision
end

function Base.hash(site::FlatSite, h::UInt)
    h = hash(:FlatSite, h)
    h = hash(site.path, h)
    h = hash(site.footprint, h)
    h = hash(site.claim, h)
    h = hash(site.declared_extent, h)
    return hash(site.subdivision, h)
end

"""
    _FlatRemainder

One *Remainder* as a [`FlatFloorplan`](@ref) holds it: its `region`, in the global *Frame*,
its *Site*'s own `subdivision`, and the `path` of the *Node* its *Site* names, `nothing`
where it names none.
"""
const _FlatRemainder = @NamedTuple{
    region::AARegion, subdivision::Union{Nothing,Subdivision}, path::Union{Nothing,NodePath}
}

"""
    FlatFloorplan(floorplan::ChipFloorplan)

Return `floorplan` as it lands in the global *Frame*: for each *Layer*, its *Outline*, the
*Remainder* of its root and of each *Site* without a *Footprint*, its vertical coupling, and
a [`FlatSite`](@ref) for each *Site* that names a *Node*.

Everything is read once, when it is built: an edit made to `floorplan` afterwards does not
reach it. Runs [`validate_floorplan`](@ref) first.

- **`outlines`** holds each *Layer*'s *Outline*, the *Extent* of its root, by the *Layer*'s
  name.
- **`remainders`** holds, for each *Layer*, the *Remainder* of its root and of every *Site*
  on it without a *Footprint*, named or not, in the order of `sites`, the root first. Each
  is a `NamedTuple`: `region`, the *Remainder*; `subdivision`, its *Site*'s own, or
  `nothing`; and `path`, the absolute *Path* of the *Node* its *Site* names, or `nothing`
  for an *Unbound* *Site* or the root. A *Remainder* is the *Site*'s *Extent* less the *Extents* of the *Sites* it holds,
  and may be empty.
- **`sites`** holds each *Layer*'s `FlatSite`s: depth first, each *Site* before the *Sites*
  it holds, in the order they were added, with a *Template*'s *Sites* at each *Placement*.
  A *Template* placed twice gives two `FlatSite`s for each *Site* in it, one under each
  *Placement*'s *Path*. *Sites* that name no *Node* have none.
- **`vertical_coupling`** holds each *Layer*'s *Regions* with their multipliers on vertical
  conduction, as [`ChipFloorplan`](@ref) does, for the *Layers* that write one.
- **`adjacency_distance`** and **`tolerance`** are `floorplan`'s.

Each is a field of the same name. Whether the *Paths* name *Nodes* of a tree, and whether a
*Node* with a *Footprint* is a *Leaf*, is not checked here.

# Errors

Throws `ArgumentError` for anything `validate_floorplan` refuses.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> die = floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 20, 10));

julia> ccd = Site(; path="/S0/CCD_1", origin=(12, 1), orientation=R180);

julia> push!(ccd, Site(; path="CORE_0", origin=(-6, -8), footprint=AARect(0, 0, 3, 5)));

julia> push!(die, ccd);

julia> flat = FlatFloorplan(floorplan);

julia> [site.path for site in flat.sites[:DIE]]
2-element Vector{NodePath}:
 NodePath("/S0/CCD_1")
 NodePath("/S0/CCD_1/CORE_0")

julia> flat.sites[:DIE][2].footprint
AARegion(AARect(15.0, 4.0, 18.0, 9.0))

julia> flat.outlines[:DIE]
AARegion(AARect(0.0, 0.0, 20.0, 10.0))
```
"""
struct FlatFloorplan
    "Each *Layer*'s *Outline*, by the *Layer*'s name."
    outlines::Dict{Symbol,AARegion}
    "Each *Layer*'s *Remainders*, each with its *Subdivision*, by the *Layer*'s name."
    remainders::Dict{Symbol,Vector{_FlatRemainder}}
    "Each *Layer*'s *Sites* that name a *Node*, by the *Layer*'s name."
    sites::Dict{Symbol,Vector{FlatSite}}
    "Each *Layer*'s *Regions* with their multiplier on vertical conduction, by the *Layer*'s name."
    vertical_coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}}
    "The largest distance at which two *Footprints* count as adjacent; `Inf` for no cap."
    adjacency_distance::Coordinate
    "The *Tolerance* the *Floorplan* declares, or `nothing` where it declares none."
    tolerance::Union{Nothing,Coordinate}

    # Narrows the arguments to the field types. Without it Julia also defines a form that
    # converts every argument, and JET analyses that form with arguments of any type.
    function FlatFloorplan(
        outlines::Dict{Symbol,AARegion},
        remainders::Dict{Symbol,Vector{_FlatRemainder}},
        sites::Dict{Symbol,Vector{FlatSite}},
        vertical_coupling::Dict{Symbol,Vector{Pair{AARegion,Coordinate}}},
        adjacency_distance::Coordinate,
        tolerance::Union{Nothing,Coordinate},
    )
        return new(
            outlines, remainders, sites, vertical_coupling, adjacency_distance, tolerance
        )
    end
end

function FlatFloorplan(floorplan::ChipFloorplan)
    validate_floorplan(floorplan)
    outlines = Dict{Symbol,AARegion}()
    remainders = Dict{Symbol,Vector{_FlatRemainder}}()
    sites = Dict{Symbol,Vector{FlatSite}}()
    for (layer, root) in floorplan.layers
        outlines[layer] = extent(root)
        left = remainders[layer] = _FlatRemainder[]
        sites[layer] = _flatten!(
            FlatSite[], left, root, NodePath(Symbol[], true), Point(0, 0), R0
        )
    end
    # A copy of each Layer's vector, so that an edit to the floorplan does not reach it.
    coupling = Dict{Symbol,Vector{Pair{AARegion,Coordinate}}}(
        layer => copy(regions) for (layer, regions) in floorplan.vertical_coupling
    )
    return FlatFloorplan(
        outlines,
        remainders,
        sites,
        coupling,
        floorplan.adjacency_distance,
        floorplan.tolerance,
    )
end

function Base.:(==)(a::FlatFloorplan, b::FlatFloorplan)
    return a.outlines == b.outlines &&
           a.remainders == b.remainders &&
           a.sites == b.sites &&
           a.vertical_coupling == b.vertical_coupling &&
           a.adjacency_distance == b.adjacency_distance &&
           a.tolerance == b.tolerance
end

function Base.hash(floorplan::FlatFloorplan, h::UInt)
    h = hash(:FlatFloorplan, h)
    h = hash(floorplan.outlines, h)
    h = hash(floorplan.remainders, h)
    h = hash(floorplan.sites, h)
    h = hash(floorplan.vertical_coupling, h)
    h = hash(floorplan.adjacency_distance, h)
    return hash(floorplan.tolerance, h)
end

# The default is relative, as `isapprox` is with no keywords, but scaled by the floorplan's
# size once rather than by each value compared: a purely relative test fails at zero, where a
# floorplan drawn from the origin has many edges. An absolute literal such as `1e-9` would be
# a different length in every unit, and in nanometres finer than the spacing of `Float64`
# across a 20 mm die, so every comparison would be exact.
"""
    tolerance(floorplan::FlatFloorplan) -> Coordinate

Return the *Tolerance* comparisons on `floorplan` use: two *Coordinates* no further apart
are the same, and a gap or an overlap no wider is none.

It is the *Tolerance* the *Floorplan* declares where it declares one. Otherwise it is
`sqrt(eps(Coordinate))`, about `1.5e-8`, times the longest side of the box around every
*Outline*, *Claim* and *Footprint* in `floorplan`, on every *Layer*; `0` where there are
none. So it scales with the drawing, whatever unit the *Floorplan* is written in.

# Examples
```jldoctest
julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains: [{path: /CORE, footprint: [1, 1, 5, 7]}]
       \"\"\");

julia> tolerance(FlatFloorplan(floorplan)) == sqrt(eps(Float64)) * 20
true

julia> declared = parse_floorplan(\"\"\"
       vocabulary:
         tolerance: 1.0e-6
       floorplan:
         - {layer: DIE, extent: [0, 0, 20, 10]}
       \"\"\");

julia> tolerance(FlatFloorplan(declared))
1.0e-6
```
"""
function tolerance(floorplan::FlatFloorplan)
    floorplan.tolerance === nothing || return floorplan.tolerance
    regions = AARegion[]
    append!(regions, values(floorplan.outlines))
    for sites in values(floorplan.sites), site in sites
        push!(regions, site.claim)
        site.footprint === nothing || push!(regions, site.footprint)
    end
    filter!(!isempty, regions)
    isempty(regions) && return zero(Coordinate)
    box = boundingbox(AARegion(AARect[boundingbox(region) for region in regions]))
    return sqrt(eps(Coordinate)) * max(width(box), height(box))
end

"""
    claims(floorplan::ChipFloorplan, layer::Symbol) -> Dict{NodePath,AARegion}

Return the *Claim* of each *Node* a *Site* names on `layer`, by the *Node*'s absolute
*Path*: the *Site*'s *Extent*, carried into the global *Frame* through its own origin and
*Orientation* and those of every *Site* above it.

A *Template* placed twice names two *Nodes*, one under each *Placement*, and each has its
own *Claim*. The *Paths* are read from the floorplan alone: whether the tree holds each
*Node*, and whether it is a *Leaf*, is not checked here. [`FlatFloorplan`](@ref) gives the
same *Claims*, with each *Site*'s *Footprint* and the rest beside them.

Runs [`validate_floorplan`](@ref) first.

# Errors

Throws `ArgumentError` if `layer` is not a *Layer* of `floorplan`, naming those that are,
and for anything `validate_floorplan` refuses.

# Examples
```jldoctest
julia> floorplan = ChipFloorplan();

julia> die = floorplan.layers[:DIE] = Site(; extent=AARect(0, 0, 20, 10));

julia> ccd = Site(; path="/S0/CCD_1", origin=(12, 1), orientation=R180);

julia> push!(ccd, Site(; path="CORE_0", origin=(-6, -8), footprint=AARect(0, 0, 3, 5)));

julia> push!(die, ccd);

julia> claims(floorplan, :DIE)[NodePath("/S0/CCD_1/CORE_0")]
AARegion(AARect(15.0, 4.0, 18.0, 9.0))
```
"""
function claims(floorplan::ChipFloorplan, layer::Symbol)
    validate_floorplan(floorplan)
    haskey(floorplan.layers, layer) || throw(
        ArgumentError(
            "the floorplan has no layer `$(layer)`; its layers are " * join(
                ("`$(name)`" for name in sort!(collect(keys(floorplan.layers)))), ", "
            ),
        ),
    )
    found = Dict{NodePath,AARegion}()
    for site in _flat_sites(floorplan.layers[layer])
        found[site.path] = site.claim
    end
    return found
end

"""
    _flat_sites(root::Site) -> Vector{FlatSite}

Return a [`FlatSite`](@ref) for each *Site* at or below `root` that names a *Node*, in the
order [`FlatFloorplan`](@ref) documents, where `root` is a *Layer*'s root, whose *Frame* is
the global one.

Checks nothing: the caller runs [`validate_floorplan`](@ref) first.
"""
function _flat_sites(root::Site)
    return _flatten!(FlatSite[], nothing, root, NodePath(Symbol[], true), Point(0, 0), R0)
end

# The one place a Site's frame is composed down to the global one. `origin` and
# `orientation` are the frame of `site` itself, already carried to global; a child's frame
# is its own origin turned into this one, then its orientation composed after this one's.
"""
    _flatten!(found, remainders, site::Site, base::NodePath, origin::Point,
              orientation::Orientation)

Push onto `found` a [`FlatSite`](@ref) for `site`, if it names a *Node*, and onto
`remainders` its *Remainder* with its *Subdivision*, if it has no *Footprint*; then do the
same for each *Site* below it, and return `found`. `remainders` may be `nothing`, to skip
them. `base` is as for [`_named`](@ref), and `origin` and `orientation` carry `site`'s
*Frame* into the global one.
"""
function _flatten!(
    found::Vector{FlatSite},
    remainders::Union{Nothing,Vector{_FlatRemainder}},
    site::Site,
    base::NodePath,
    origin::Point,
    orientation::Orientation,
)
    here = _named(site, base)
    source = geometry(site)
    to_global(region) = translate(transform(region, orientation), origin)
    if remainders !== nothing && source.footprint === nothing
        region = to_global(_remainder(site))
        push!(
            remainders,
            (;
                region,
                subdivision=source.subdivision,
                path=site.path === nothing ? nothing : here,
            ),
        )
    end
    if site.path !== nothing
        occupied = source.footprint
        declared = source.extent
        push!(
            found,
            FlatSite(
                here,
                occupied === nothing ? nothing : to_global(occupied),
                to_global(extent(site)),
                declared isa AARegion ? to_global(declared) : nothing,
                source.subdivision,
            ),
        )
    end
    for child in source.contains
        _flatten!(
            found,
            remainders,
            child,
            here,
            origin + transform(child.origin, orientation),
            orientation * child.orientation,
        )
    end
    return found
end

"""
    _remainder(site::Site) -> AARegion

Return `site`'s *Remainder*, in its own *Frame*: its *Extent* less the *Extents* of the
*Sites* it holds. Empty where those cover it, as they always do where the *Extent* is
computed from them.
"""
function _remainder(site::Site)
    source = geometry(site)
    held = AARegion()
    for child in source.contains
        held = held ∪ translate(transform(extent(child), child.orientation), child.origin)
    end
    return setdiff(extent(site), held)
end

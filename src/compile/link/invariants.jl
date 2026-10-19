# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The rules of a Floorplan that need every Site of a Layer in view at once, so that neither
# reading a Site nor building one can check them. They need the Floorplan alone; compile runs
# them because a Floorplan built in Julia reaches it without being read.
#
# One mistake can break two rules: a footprint drawn across a declared extent breaks the rule
# on footprints and the rule on claims, since a leaf's claim is its footprint. Each pair of
# Nodes is reported once, by the first rule it breaks, in the order of the three functions.

"""
    _check_invariants!(problems, flat::FlatFloorplan)

Record in `problems`, for each *Layer* of `flat`, every two *Footprints* that overlap, every
*Footprint* reaching outside an *Extent* declared at or above its *Site*, every *Claim*
reaching outside the *Claim* of a *Node* above it, every two *Claims* that overlap where
neither *Node* holds the other, every *Site* drawn past the *Layer*'s *Outline*, and, on a
*Layer* without *Footprints*, every two *Remainders* that overlap. Coordinates are compared within `flat`'s
[`tolerance`](@ref CalvanaEngine.Description.Floorplan.tolerance).
"""
function _check_invariants!(problems::Vector{_Problem}, flat::FlatFloorplan)
    tol = tolerance(flat)
    for layer in sort!(collect(keys(flat.sites)))
        sites = flat.sites[layer]
        reported = Set{Tuple{NodePath,NodePath}}()
        _check_footprints_apart!(problems, reported, layer, sites, tol)
        _check_contained!(problems, reported, layer, sites, tol)
        _check_claims_apart!(problems, reported, layer, sites, tol)
        _check_inside_outline!(problems, reported, layer, flat, tol)
        all(site -> site.footprint === nothing, sites) &&
            _check_remainders_apart!(problems, layer, flat.remainders[layer], tol)
    end
    return problems
end

"""
    _check_footprints_apart!(problems, reported, layer::Symbol, sites, tolerance::Real)

Record in `problems` every two of `sites`, on `layer`, whose *Footprints* overlap, and each
pair's *Paths* in `reported`, both ways round.
"""
function _check_footprints_apart!(
    problems::Vector{_Problem},
    reported::Set{Tuple{NodePath,NodePath}},
    layer::Symbol,
    sites::Vector{FlatSite},
    tolerance::Real,
)
    placed = filter(site -> site.footprint !== nothing, sites)
    footprints = AARegion[something(site.footprint) for site in placed]
    for row in find_overlap(footprints; tolerance)
        a, b = placed[row.a].path, placed[row.b].path
        push!(reported, (a, b), (b, a))
        message =
            "on layer `$(layer)`, the footprints of `$(string(a))` and `$(string(b))` " *
            "overlap over an area of $(row.shared); two footprints on one layer may not " *
            "overlap"
        push!(problems, (String(layer), string(a), message))
    end
    return problems
end

"""
    _check_contained!(problems, reported, layer::Symbol, sites, tolerance::Real)

Record in `problems` every *Footprint* among `sites`, on `layer`, that reaches outside the
*Extent* its own *Site* declares, or one that a *Site* naming a *Node* above it declares;
and every *Claim* that reaches outside the *Claim* of a *Node* above it, unless `reported`
already holds the pair.
"""
function _check_contained!(
    problems::Vector{_Problem},
    reported::Set{Tuple{NodePath,NodePath}},
    layer::Symbol,
    sites::Vector{FlatSite},
    tolerance::Real,
)
    by_path = Dict(site.path => site for site in sites)
    for site in sites
        path = string(site.path)
        if _sticks_out(site.footprint, site.declared_extent, tolerance)
            message =
                "on layer `$(layer)`, the footprint of `$(path)` reaches outside the " *
                "extent it declares"
            push!(problems, (String(layer), path, message))
        end
        for ancestor in _ancestors(site.path)
            above = get(by_path, ancestor, nothing)
            above === nothing && continue
            (site.path, ancestor) in reported && continue
            outer = string(ancestor)
            if _sticks_out(site.footprint, above.declared_extent, tolerance)
                message =
                    "on layer `$(layer)`, the footprint of `$(path)` reaches outside the " *
                    "extent `$(outer)` declares"
            elseif !issubset(site.claim, above.claim; tolerance)
                message =
                    "on layer `$(layer)`, the claim of `$(path)` reaches outside that of " *
                    "`$(outer)`, which holds it"
            else
                continue
            end
            push!(reported, (site.path, ancestor), (ancestor, site.path))
            push!(problems, (String(layer), path, message))
        end
    end
    return problems
end

"""
    _sticks_out(inner, outer, tolerance::Real) -> Bool

Return whether `inner` reaches outside `outer`, where both are *Regions*; `false` where either
is `nothing`.
"""
_sticks_out(::Nothing, outer, tolerance::Real) = false
_sticks_out(inner::AARegion, ::Nothing, tolerance::Real) = false
function _sticks_out(inner::AARegion, outer::AARegion, tolerance::Real)
    return !issubset(inner, outer; tolerance)
end

"""
    _check_claims_apart!(problems, reported, layer::Symbol, sites, tolerance::Real)

Record in `problems` every two of `sites`, on `layer`, whose *Claims* overlap though neither
*Node* holds the other, unless `reported` already holds the pair.
"""
function _check_claims_apart!(
    problems::Vector{_Problem},
    reported::Set{Tuple{NodePath,NodePath}},
    layer::Symbol,
    sites::Vector{FlatSite},
    tolerance::Real,
)
    claims = AARegion[site.claim for site in sites]
    for row in find_overlap(claims; tolerance)
        a, b = sites[row.a].path, sites[row.b].path
        (a, b) in reported && continue
        (a in _ancestors(b) || b in _ancestors(a)) && continue
        message =
            "on layer `$(layer)`, the claims of `$(string(a))` and `$(string(b))` overlap " *
            "over an area of $(row.shared), though neither node holds the other; a " *
            "node's claim may overlap only those of the nodes above and below it"
        push!(problems, (String(layer), string(a), message))
    end
    return problems
end

# A Site is reported by what it draws itself: its Footprint, or the Extent it declares. An
# Extent computed from its contents reaches outside only where something it holds does, and
# that is reported instead, so one mistake gives one message. An Unbound Site has no FlatSite,
# and is found by its Remainder, which lies outside wherever its declared Extent does and
# nothing it holds covers that part.
"""
    _check_inside_outline!(problems, reported, layer::Symbol, flat::FlatFloorplan,
                           tolerance::Real)

Record in `problems` every *Footprint*, every declared *Extent* and every *Remainder* of an
*Unbound* *Site* on `layer` that reaches outside the *Layer*'s *Outline*, unless `reported`
holds the *Site*'s *Path* already.
"""
function _check_inside_outline!(
    problems::Vector{_Problem},
    reported::Set{Tuple{NodePath,NodePath}},
    layer::Symbol,
    flat::FlatFloorplan,
    tolerance::Real,
)
    outline = flat.outlines[layer]
    seen = Set{NodePath}(first(pair) for pair in reported)
    function report(what::AbstractString, region::AARegion, path::AbstractString)
        outside = setdiff(region, outline)
        box = boundingbox(outside)
        message =
            "on layer `$(layer)`, $(what) reaches outside the layer's outline over an area " *
            "of $(area(outside)), within [$(box.west), $(box.south), $(box.east), " *
            "$(box.north)]"
        push!(problems, (String(layer), path, message))
        return nothing
    end
    for site in flat.sites[layer]
        site.path in seen && continue
        path = string(site.path)
        if _sticks_out(site.footprint, outline, tolerance)
            report("the footprint of `$(path)`", something(site.footprint), path)
        elseif _sticks_out(site.declared_extent, outline, tolerance)
            report("the extent `$(path)` declares", something(site.declared_extent), path)
        end
    end
    for left in flat.remainders[layer]
        left.path === nothing || continue
        _sticks_out(left.region, outline, tolerance) &&
            report("an unbound site", left.region, "")
    end
    return problems
end

# On a Layer without Footprints every Remainder makes Tiles, so two that overlap would put
# the overlap in the model twice: twice its capacity, and twice the conduction into the Layers
# in Contact. On a Layer with Footprints the Remainders are filler, with no state, and are not
# checked.
"""
    _check_remainders_apart!(problems, layer::Symbol, remainders, tolerance::Real)

Record in `problems` every two of `remainders`, on `layer`, that overlap, unless both
*Sites* name a *Node*: their *Claims* overlap too, which [`_check_claims_apart!`](@ref)
reports.
"""
function _check_remainders_apart!(
    problems::Vector{_Problem}, layer::Symbol, remainders::AbstractVector, tolerance::Real
)
    regions = AARegion[left.region for left in remainders]
    # The root's Remainder comes first, and its Site names nothing.
    name(index) =
        if index == 1
            "the layer's own area"
        else
            path = remainders[index].path
            path === nothing ? "an unbound site" : "`$(string(path))`"
        end
    for row in find_overlap(regions; tolerance)
        a, b = remainders[row.a].path, remainders[row.b].path
        (a === nothing || b === nothing) || continue
        box = boundingbox(regions[row.a] ∩ regions[row.b])
        message =
            "on layer `$(layer)`, $(name(row.a)) and $(name(row.b)) overlap over an area " *
            "of $(row.shared), within [$(box.west), $(box.south), $(box.east), " *
            "$(box.north)]; on a layer without footprints every site's area makes tiles, " *
            "so sites may not overlap"
        push!(problems, (String(layer), string(something(a, b, "")), message))
    end
    return problems
end

"""
    _check_couplings!(problems, flat::FlatFloorplan)

Record in `problems`, for each *Layer* of `flat` with a vertical coupling, every two of its
*Regions* that overlap, and every one that reaches outside the *Layer*'s *Outline*.
Coordinates are compared within `flat`'s
[`tolerance`](@ref CalvanaEngine.Description.Floorplan.tolerance).
"""
function _check_couplings!(problems::Vector{_Problem}, flat::FlatFloorplan)
    tol = tolerance(flat)
    for layer in sort!(collect(keys(flat.vertical_coupling)))
        regions = AARegion[first(entry) for entry in flat.vertical_coupling[layer]]
        here = "the vertical coupling of layer `$(layer)`"
        for row in find_overlap(regions; tolerance=tol)
            message =
                "regions $(row.a) and $(row.b) of $(here) overlap over an area of " *
                "$(row.shared); a point has one multiplier, so the regions may not overlap"
            push!(problems, (String(layer), "", message))
        end
        for (index, region) in enumerate(regions)
            issubset(region, flat.outlines[layer]; tolerance=tol) && continue
            message = "region $(index) of $(here) reaches outside the layer's outline"
            push!(problems, (String(layer), "", message))
        end
    end
    return problems
end

"""
    _ancestors(path::NodePath) -> Vector{NodePath}

Return the *Paths* of the *Nodes* above the one `path` names, the *Root* excluded, nearest
the *Root* first.
"""
function _ancestors(path::NodePath)
    return [NodePath(path.segments[1:k], path.absolute) for k in 1:(length(path) - 1)]
end

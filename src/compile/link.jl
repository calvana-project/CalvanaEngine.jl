# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# The subdivisions the engine knows how to cut. A name must also be declared in the chip
# document's vocabulary; a declared name missing here is refused, since nothing would say
# what it cuts into.
"""
    _KNOWN_SUBDIVISIONS

The names of the *Subdivisions* the engine can cut a *Footprint* or an *Outline* by.
"""
const _KNOWN_SUBDIVISIONS = (:grid_2x2,)

"""
    validate_chip(description::ChipDescription, floorplan::ChipFloorplan) -> Nothing

Check the *Chip document* and the *Floorplan* against each other, and return `nothing`.

Each document's own checks run first: `validate_tree`, `validate_stack` and
`validate_floorplan`, which throw at their first problem, and `validate_tree`'s warnings.
Then come the checks neither document can make alone, in which every name the *Floorplan*
uses is looked up in `description`:

- every *Layer* of the *Floorplan* is a *Layer* of the *Stack*, and every *Layer* of the
  *Stack* has an entry in the *Floorplan*;
- every *Path* names a *Node* of the tree, and a *Site* with a *Footprint* names a *Leaf*;
- every *Subdivision*, on a *Site*, on a *Layer* or given by the tree to a *Leaf*, is
  declared and is one the engine can cut: `grid_2x2`, 2 × 2 equal cells;
- every *Leaf* has a *Footprint* on some *Layer*.

# Errors

Throws one `ArgumentError` listing every problem these checks find, sorted by *Layer* and
then by *Path*, so the same documents always give the same list. Where a *Path* names no
*Node*, a *Leaf* it was probably meant for is reported as placed by no *Site*, and that
entry names the *Path*.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary:
         subdivisions: [grid_2x2, quarters]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
       stack:
         - layer: DIE
           material: silicon
           thickness: 0.7
           datum: true
       tree:
         - socket: S0
           contains:
             - block: CORE_0
             - block: CORE_1
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - layer: DIE
           extent: [0, 0, 20, 10]
           contains:
             - path: /S0/CORE_0
               footprint: [1, 1, 5, 7]
               subdivision: quarters
             - path: /S0/CORE_9
               footprint: [6, 1, 10, 7]
       \"\"\");

julia> validate_chip(description, floorplan)
ERROR: ArgumentError: the chip document and the floorplan disagree in 3 places:
  - `/S0/CORE_1` is a leaf no site places; give it a footprint on some layer. On layer `DIE`, `/S0/CORE_9` names no node beside it
  - on layer `DIE`, `/S0/CORE_0` names the subdivision `quarters`, which the engine cannot cut; it can cut `grid_2x2`
  - on layer `DIE`, `/S0/CORE_9` names no node of the tree; `/S0` holds `CORE_0`, `CORE_1`
[...]
```
"""
function validate_chip(description::ChipDescription, floorplan::ChipFloorplan)
    validate_tree(description.tree)
    validate_stack(description.stack)
    _link(description, FlatFloorplan(floorplan))
    return nothing
end

"""
    _Problem

One problem [`_link`](@ref) found: the *Layer* and the *Path* it is sorted by, either empty
where it has none, and its message.
"""
const _Problem = Tuple{String,String,String}

"""
    _link(description::ChipDescription, flat::FlatFloorplan)
        -> Dict{Symbol,Vector{Pair{FlatSite,Node}}}

Look up in `description` every name `flat` uses, and return, for each *Layer*, each
[`FlatSite`](@ref CalvanaEngine.Description.Floorplan.FlatSite) paired with the *Node* it
names, in `flat`'s order.

Throws the one `ArgumentError` [`validate_chip`](@ref) documents, listing every problem
found. Checks neither document alone: the caller runs `validate_tree` and `validate_stack`,
and building `flat` ran `validate_floorplan`.
"""
function _link(description::ChipDescription, flat::FlatFloorplan)
    problems = _Problem[]
    _check_layers!(problems, description, flat)
    tree = description.tree
    linked = Dict{Symbol,Vector{Pair{FlatSite,Node}}}()
    unnamed = Tuple{Symbol,NodePath}[]
    for layer in sort!(collect(keys(flat.sites)))
        pairs = linked[layer] = Pair{FlatSite,Node}[]
        _check_subdivision!(problems, description, layer, "", flat.subdivisions[layer])
        for site in flat.sites[layer]
            node = tryresolve_node(tree, site.path)
            if node === nothing
                push!(unnamed, (layer, site.path))
                push!(problems, _unnamed_problem(tree, layer, site.path))
                continue
            end
            _check_leaf!(problems, layer, site, node)
            _check_subdivision!(
                problems, description, layer, string(site.path), site.subdivision
            )
            push!(pairs, site => node)
        end
    end
    _check_tree_subdivisions!(problems, tree)
    _check_placed!(problems, tree, flat, unnamed)
    isempty(problems) || _throw_problems(problems)
    return linked
end

"""
    _check_layers!(problems, description::ChipDescription, flat::FlatFloorplan)

Record in `problems` every *Layer* the *Floorplan* has and the *Stack* does not, and every
*Layer* the *Stack* has and the *Floorplan* does not.
"""
function _check_layers!(
    problems::Vector{_Problem}, description::ChipDescription, flat::FlatFloorplan
)
    stacked = keys(description.stack.layers)
    drawn = keys(flat.outlines)
    for layer in sort!(collect(drawn))
        layer in stacked && continue
        message =
            "the floorplan has layer `$(layer)`, which the stack does not; the stack has " *
            _listing(stacked)
        push!(problems, (String(layer), "", message))
    end
    for layer in sort!(collect(stacked))
        layer in drawn && continue
        message =
            "the stack has layer `$(layer)`, which the floorplan does not draw; " *
            "give it an entry with its extent"
        push!(problems, (String(layer), "", message))
    end
    return problems
end

"""
    _check_leaf!(problems, layer::Symbol, site::FlatSite, node::Node)

Record in `problems` a *Site* on `layer` that has a *Footprint* and names `node`, a *Node*
that is not a *Leaf*.
"""
function _check_leaf!(problems::Vector{_Problem}, layer::Symbol, site::FlatSite, node::Node)
    (site.footprint === nothing || isleaf(node)) && return problems
    held = _listing(child.name for child in node.children)
    message =
        "on layer `$(layer)`, `$(string(site.path))` has a footprint but is not a " *
        "leaf; a footprint is what a leaf occupies, and `$(string(site.path))` holds " *
        "$(held)"
    push!(problems, (String(layer), string(site.path), message))
    return problems
end

"""
    _check_subdivision!(problems, description, layer::Symbol, path::String, subdivision)

Record in `problems` a *Subdivision* written in the *Floorplan*, on the *Site* at `path`
or, with `path` empty, on `layer` itself, that the *Chip document* does not declare or the
engine cannot cut. `subdivision` is `nothing` where none is written.
"""
function _check_subdivision!(
    problems::Vector{_Problem},
    description::ChipDescription,
    layer::Symbol,
    path::String,
    subdivision::Union{Nothing,Subdivision},
)
    subdivision === nothing && return problems
    place = isempty(path) ? "layer `$(layer)`" : "on layer `$(layer)`, `$(path)`"
    name = subdivision.name
    if !isdeclared(description.vocabulary, Subdivision, name)
        message =
            "$(place) names the subdivision `$(name)`, which the chip document does not " *
            "declare; declare it under `vocabulary: subdivisions:`"
        push!(problems, (String(layer), path, message))
    elseif !(name in _KNOWN_SUBDIVISIONS)
        message = "$(place) names the subdivision `$(name)`, " * _cannot_cut()
        push!(problems, (String(layer), path, message))
    end
    return problems
end

"""
    _check_tree_subdivisions!(problems, tree::ChipTree)

Record in `problems`, once for each name, a *Subdivision* the tree gives to a *Leaf* that
the engine cannot cut, naming every *Leaf* it reaches.

The tree declares its names as it is built, so only whether the engine can cut them is
checked here.
"""
function _check_tree_subdivisions!(problems::Vector{_Problem}, tree::ChipTree)
    reached = Dict{Symbol,Vector{String}}()
    for node in descendants(tree)
        isleaf(node) || continue
        subdivision = resolved_attribute(node, :subdivision, nothing)
        subdivision === nothing && continue
        name = subdivision.name
        name in _KNOWN_SUBDIVISIONS && continue
        push!(get!(reached, name, String[]), string(NodePath(node)))
    end
    for name in sort!(collect(keys(reached)))
        leaves = reached[name]
        message =
            "the tree gives $(_listing(leaves)) the subdivision `$(name)`, " * _cannot_cut()
        push!(problems, ("", first(leaves), message))
    end
    return problems
end

"""
    _cannot_cut() -> String

Return the end of a message about a *Subdivision* the engine cannot cut, naming those it
can.
"""
_cannot_cut() = "which the engine cannot cut; it can cut " * _listing(_KNOWN_SUBDIVISIONS)

# I3's one exception, kept as a condition of its own so that it can be widened in one place:
# a leaf whose power is spread over an area, with no footprint of its own, is not a
# forgotten one. Nothing marks such a leaf yet, so no leaf is exempt.
"""
    _area_only(node::Node) -> Bool

Return whether `node` is a *Leaf* that needs no *Footprint*, because it has area and no
*Tile*. No *Leaf* is, so this returns `false`.
"""
_area_only(::Node) = false

"""
    _check_placed!(problems, tree::ChipTree, flat::FlatFloorplan, unnamed)

Record in `problems` every *Leaf* of `tree` that no *Site* of `flat` gives a *Footprint*,
unless it is [`_area_only`](@ref). `unnamed` holds each *Layer* and *Path* that named no
*Node*: one beside the *Leaf*, under the same parent, is named in its message, since it was
probably meant for it.
"""
function _check_placed!(
    problems::Vector{_Problem},
    tree::ChipTree,
    flat::FlatFloorplan,
    unnamed::Vector{Tuple{Symbol,NodePath}},
)
    placed = Set{NodePath}()
    for sites in values(flat.sites), site in sites
        site.footprint === nothing || push!(placed, site.path)
    end
    for node in descendants(tree)
        isleaf(node) || continue
        path = NodePath(node)
        (path in placed || _area_only(node)) && continue
        message =
            "`$(string(path))` is a leaf no site places; give it a footprint on some " *
            "layer"
        for (layer, missed) in unnamed
            _parent(missed) == _parent(path) || continue
            message *= ". On layer `$(layer)`, `$(string(missed))` names no node beside it"
        end
        push!(problems, ("", string(path), message))
    end
    return problems
end

"""
    _parent(path::NodePath) -> Vector{Symbol}

Return the segments of the *Node* above the one `path` names.
"""
_parent(path::NodePath) = path.segments[1:(end - 1)]

"""
    _unnamed_problem(tree::ChipTree, layer::Symbol, path::NodePath) -> _Problem

Return the problem of a *Site* on `layer` whose `path` names no *Node* of `tree`, naming the
deepest *Node* the *Path* does reach and the *Nodes* that one holds.
"""
function _unnamed_problem(tree::ChipTree, layer::Symbol, path::NodePath)
    reached = tree.root
    for segment in path.segments
        next = findfirst(child -> child.name === segment, reached.children)
        next === nothing && break
        reached = reached.children[next]
    end
    held = _listing(child.name for child in reached.children)
    message =
        "on layer `$(layer)`, `$(string(path))` names no node of the tree; " *
        "`$(string(NodePath(reached)))` holds $(held)"
    return (String(layer), string(path), message)
end

"""
    _listing(names) -> String

Return `names`, sorted, each in backticks and separated by commas, or `nothing` for none.
"""
function _listing(names)
    sorted = sort!([string(name) for name in names])
    return isempty(sorted) ? "nothing" : join(("`$(name)`" for name in sorted), ", ")
end

"""
    _throw_problems(problems::Vector{_Problem})

Throw one `ArgumentError` listing `problems`, sorted by *Layer* and then by *Path*.
"""
function _throw_problems(problems::Vector{_Problem})
    sorted = sort(problems)
    lines = join(("  - " * message for (_, _, message) in sorted), "\n")
    return throw(
        ArgumentError(
            "the chip document and the floorplan disagree in $(length(sorted)) " *
            "place$(length(sorted) == 1 ? "" : "s"):\n" *
            lines,
        ),
    )
end

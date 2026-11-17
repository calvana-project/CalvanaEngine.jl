# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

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
- every *Leaf* has a *Footprint* on some *Layer*;
- every *Leaf* has a value of every *Domain* type, a voltage domain, a clock domain and a
  power model, by *Attribute* or by membership: a *Leaf* is a heat source, and a part that
  dissipates nothing belongs to the *Floorplan* alone. A *Leaf* with no clock, such as an
  analog block, is put in a clock domain of its own, given a frequency like any other.

Once all of these pass, the rules of the *Floorplan* that need every *Site* of a *Layer* in
view, with coordinates compared within its
[`tolerance`](@ref CalvanaEngine.Description.Floorplan.tolerance):

- no two *Footprints* on one *Layer* overlap;
- a *Footprint* lies inside the *Extent* its *Site* declares, and inside every *Extent* that
  a *Site* naming a *Node* above it declares on the same *Layer*;
- a *Node*'s *Claim* lies inside the *Claim* of each *Node* above it on the same *Layer*,
  and overlaps no other *Node*'s;
- everything drawn on a *Layer* lies inside its *Outline*: every *Footprint*, every *Extent* a
  *Site* declares, and every *Unbound* *Site*'s area;
- on a *Layer* without *Footprints*, where every *Site*'s *Remainder* makes *Tiles*, no two
  *Remainders* overlap, so no two *Sites* drawn side by side overlap;
- the *Regions* of a *Layer*'s vertical coupling overlap no other, and lie inside the
  *Layer*'s *Outline*.

And, against the *Stack*:

- every *Layer* shares some area in the plane with the *Layer* it rests on;
- every *Interface* covers some area in the plane: each *Layer* its `with` names shares area
  with the *Interface*'s own *Layer*, and one naming none covers at least one *Contact* whose
  two *Layers* share area.

A mistake that breaks two of these, such as a *Footprint* drawn across a declared *Extent*,
is reported once.

# Errors

Throws one `ArgumentError` listing every problem, in an order that depends only on the
documents: first those that belong to no *Layer*, by *Path*; then the rest, by *Layer* and
then by *Path*. A *Path* that names no *Node* is also named in the entry of the *Leaf* it
was probably meant for.

# Examples
```jldoctest
julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
       stack:
         - layer: DIE
           material: silicon
           thickness: 0.7
           datum: true
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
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
             - path: /S0/CORE_9
               footprint: [6, 1, 10, 7]
       \"\"\");

julia> validate_chip(description, floorplan)
ERROR: ArgumentError: the chip document and the floorplan have 2 problems:
  - `/S0/CORE_1` is a leaf no site places; give it a footprint on some layer. On layer `DIE`, `/S0/CORE_9` names no node beside it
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
found. Runs none of the checks each document makes of itself: the caller runs
`validate_tree` and `validate_stack`, and building `flat` ran `validate_floorplan`.
"""
function _link(description::ChipDescription, flat::FlatFloorplan)
    problems = _Problem[]
    _check_layers!(problems, description, flat)
    tree = description.tree
    linked = Dict{Symbol,Vector{Pair{FlatSite,Node}}}()
    unnamed = Tuple{Symbol,NodePath}[]
    for layer in sort!(collect(keys(flat.sites)))
        pairs = linked[layer] = Pair{FlatSite,Node}[]
        for site in flat.sites[layer]
            node = tryresolve_node(tree, site.path)
            if node === nothing
                push!(unnamed, (layer, site.path))
                push!(problems, _unnamed_problem(tree, layer, site.path))
                continue
            end
            _check_leaf!(problems, layer, site, node)
            push!(pairs, site => node)
        end
    end
    _check_placed!(problems, tree, flat, unnamed)
    _check_domains!(problems, tree)
    # The rules below read ancestry from the Paths, so a wrong name would make them report
    # problems that follow from it rather than from the geometry.
    if isempty(problems)
        _check_invariants!(problems, flat)
        _check_couplings!(problems, flat)
        _check_contacts!(problems, description.stack, flat)
    end
    isempty(problems) || _throw_problems(problems)
    return linked
end

"""
    _check_domains!(problems, tree::ChipTree)

Record in `problems` every *Leaf* of `tree` with no value of some *Domain* type.
"""
function _check_domains!(problems::Vector{_Problem}, tree::ChipTree)
    # Each kind in words, from its attribute key: `voltage_domain` reads "voltage domain".
    word(T) = replace(String(DOMAIN_ATTRIBUTES[T]), "_" => " ")
    kinds = join(word.(DOMAIN_TYPES), ", ")
    for node in descendants(tree)
        isleaf(node) || continue
        lacking = [word(T) for T in DOMAIN_TYPES if domain_of(tree, T, node) === nothing]
        isempty(lacking) && continue
        path = string(NodePath(node))
        message =
            "`$(path)` has no $(join(lacking, " and no ")); every leaf is a heat source " *
            "and carries one of each kind of domain ($(kinds)), by attribute or by " *
            "membership. A part that dissipates nothing belongs to the floorplan alone"
        push!(problems, ("", path, message))
    end
    return problems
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
    _check_contacts!(problems, stack::ChipStack, flat::FlatFloorplan)

Record in `problems` every *Layer* of `stack` that shares no area in the plane with the
*Layer* it rests on, and every *Interface* that covers no area in the plane, unless the
*Layers* it would join are reported already.
"""
function _check_contacts!(problems::Vector{_Problem}, stack::ChipStack, flat::FlatFloorplan)
    tol = tolerance(flat)
    function touch(a::Symbol, b::Symbol)
        return !isempty(find_overlap([flat.outlines[a]], [flat.outlines[b]]; tolerance=tol))
    end
    apart = Set{Tuple{Symbol,Symbol}}()
    for name in sort!(collect(keys(stack.layers)))
        layer = stack.layers[name]
        support = something(layer.on, layer.below, Some(nothing))
        (support === nothing || touch(name, support)) && continue
        push!(apart, (name, support), (support, name))
        relation = layer.on === nothing ? "below" : "on"
        message =
            "layer `$(name)` rests $(relation) `$(support)`, but the floorplan draws them " *
            "apart: they share no area in the plane"
        push!(problems, (String(name), "", message))
    end
    # Each Interface with the Layers across its face that it covers, and whether each shares
    # area with the Layer carrying it.
    covered = Dict{Tuple{Symbol,Interface},Vector{Tuple{Symbol,Bool}}}()
    for (; lower, upper, interface) in contacts(stack)
        interface === nothing && continue
        carrier, other = interface.face === :top ? (lower, upper) : (upper, lower)
        push!(
            get!(Vector{Tuple{Symbol,Bool}}, covered, (carrier, interface)),
            (other, touch(lower, upper)),
        )
    end
    for (carrier, interface) in
        sort!(collect(keys(covered)); by=key -> (key[1], key[2].face))
        across = covered[(carrier, interface)]
        face = "the $(interface.face) face of layer `$(carrier)`"
        if isempty(interface.with)
            any(last, across) && continue
            all(((other, _),) -> (carrier, other) in apart, across) && continue
            message =
                "the interface on $(face) covers no area: the floorplan draws `$(carrier)` " *
                "apart from every layer that face meets"
            push!(problems, (String(carrier), "", message))
        else
            for (other, touches) in across
                (touches || (carrier, other) in apart) && continue
                message =
                    "the interface on $(face) names `$(other)`, but the floorplan draws " *
                    "`$(carrier)` and `$(other)` apart: they share no area in the plane"
                push!(problems, (String(carrier), "", message))
            end
        end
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
            "the chip document and the floorplan have $(length(sorted)) " *
            "problem$(length(sorted) == 1 ? "" : "s"):\n" *
            lines,
        ),
    )
end

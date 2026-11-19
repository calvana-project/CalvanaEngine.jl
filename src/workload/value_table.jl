# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A workload's labels are given their values by a table the caller passes as a plain
# `AbstractDict{Symbol}`, as the power models are given by name. A trace keeps its labels
# and codes them once, when it is built, so that a Quantum's value is one load from a table
# of each label's value; a library or a set of kernels looks each label up when it is built.

"""
    ValueTable{S}

The labels a trace's *Quanta* carry, each coded by its position, `1`, `2`, …, in the order
the trace first gives it, and each one's value, of the *Activity* type `S`. A
[`TraceData`](@ref) built from labels holds one as its mapping, and reads a *Quantum*'s value
from it by the label's code. Only the labels the trace gives are held.
"""
struct ValueTable{S<:AbstractActivity}
    "Each label, by code."
    names::Vector{Symbol}
    "Each label's value, by code."
    values::Vector{S}
end

"""
    _value(mapping, key) -> value

Return the value of a *Quantum* whose key is `key` under a trace's `mapping`: the key itself
in a trace of values, whose mapping is `identity`; the value of the label coded `key` in a
trace of labels, whose mapping is a [`ValueTable`](@ref).
"""
_value(::typeof(identity), key) = key
_value(table::ValueTable, code::Int32) = table.values[code]

"""
    _coded(table::AbstractDict{Symbol}, labels, carriers::String)
        -> @NamedTuple{table::ValueTable, codes::Dict{Symbol,Int32}}

Return the [`ValueTable`](@ref) of the `labels` a workload gives, in the order they first
appear, their values taken from `table`, and each label's code. `carriers` names what carries
the labels in an error, such as "the trace's Quanta".

Throws `ArgumentError` naming every label `table` has no value for, sorted, and the labels it
has.
"""
function _coded(table::AbstractDict{Symbol}, labels, carriers::String)
    names = unique(labels)
    _check_valued(table, names, carriers)
    S = valtype(table)
    values = S[table[name] for name in names]
    codes = Dict(name => Int32(code) for (code, name) in enumerate(names))
    return (table=ValueTable{S}(names, values), codes=codes)
end

"""
    _check_valued(table::AbstractDict{Symbol}, labels, carriers::String) -> Nothing

Throw `ArgumentError` where `table` has no value for some of `labels`, naming every one,
sorted, the labels `table` has, and `carriers`, what carries the labels.
"""
function _check_valued(table::AbstractDict{Symbol}, labels, carriers::String)
    absent = sort!([label for label in unique(labels) if !haskey(table, label)])
    isempty(absent) && return nothing
    given = isempty(table) ? "it is empty" : "it values " * _label_list(keys(table))
    return throw(
        ArgumentError(
            "the table has no value for the label$(length(absent) == 1 ? "" : "s") " *
            "$(_label_list(absent)), which $(carriers) carry; $(given)",
        ),
    )
end

"""
    _label_list(labels) -> String

Return `labels`, sorted, as a caller writes them, each between backticks and separated by
commas: `` `:busy`, `:quiet` ``.
"""
_label_list(labels) = join(("`:$(label)`" for label in sort!(collect(labels))), ", ")

"""
    _valued(items::AbstractVector{<:NamedTuple}, fields::Tuple, table::AbstractDict{Symbol},
            item::String, plain::String) -> Vector

Return `items`, a library's samples or a roofline's kernels, with the label in each of their
`fields` replaced by its value in `table`. A field an item lacks is left for the workload's
own checks. `item` names one item in an error, such as "sample", and `plain` the call that
builds the workload from values instead.

Throws `ArgumentError`:

- where a field holds a value rather than a label, naming the item, the field and the
  value's type: a workload given a table holds labels only;
- where `table` has no value for some label, naming every one, as [`ValueTable`](@ref)'s
  coding does.
"""
function _valued(
    items::AbstractVector{<:NamedTuple},
    fields::Tuple,
    table::AbstractDict{Symbol},
    item::String,
    plain::String,
)
    labels = Symbol[]
    for (i, x) in enumerate(items), field in fields
        haskey(x, field) || continue
        label = x[field]
        label isa Symbol || throw(
            ArgumentError(
                "$(item) $(i)'s `$(field)` is a $(_as_written(typeof(label))), and a " *
                "workload given a table holds labels only; write its label, or build it " *
                "from values with `$(plain)`",
            ),
        )
        push!(labels, label)
    end
    _check_valued(table, labels, "the $(item)s")
    return [
        merge(
            x, NamedTuple(field => table[x[field]] for field in fields if haskey(x, field))
        ) for x in items
    ]
end

"""
    _check_unlabelled(items::AbstractVector{<:NamedTuple}, fields::Tuple, item::String,
                      whole::String, labelled::String) -> Nothing

Throw `ArgumentError` where one of `fields` of one of `items` holds a label, a `Symbol`,
though the workload is given no table: naming the item, the field and the label, and saying
to build it with `labelled`, the call that takes the table. `whole` names the workload.
"""
function _check_unlabelled(
    items::AbstractVector{<:NamedTuple},
    fields::Tuple,
    item::String,
    whole::String,
    labelled::String,
)
    for (i, x) in enumerate(items), field in fields
        haskey(x, field) &&
            x[field] isa Symbol &&
            throw(
                ArgumentError(
                    "$(item) $(i)'s `$(field)` is the label `:$(x[field])`, and $(whole) is " *
                    "given no table; give the table that values its labels, `$(labelled)`",
                ),
            )
    end
    return nothing
end

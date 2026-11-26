# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A scenario, its workload files, value tables and data files are read into plain values:
# names as `Symbol`s, numbers as written, paths resolved against the file that writes them.
# Which kinds, parameters, columns and types are right is for `Workload`, which builds the
# workloads for a chip and knows its types.

"""
    load_scenario_document(path::AbstractString) -> NamedTuple

Read the *Scenario* in the file at `path` into its plain form:

    (settings = (until = :last, seed = 1, …),
     values = "/…/workloads/values/cmos_7nm.yaml",
     workloads = [(workload = "/…/workloads/gemm.yaml", values = nothing, seed = nothing,
                   activities = [(name = :SM, sequence = :compute,
                                  settings = (at_end = :idle, idle = :SM_IDLE)), …]), …],
     simulation = (dt = 0.0001, duration = 0.12, initial_temperature = 318.15,
                   F = (CLK_CORE = 1.5e9,), V = nothing,
                   discretization = (type = :zero_order_hold, parameters = (mask = true,)),
                   coupling = nothing))

- **`settings`** holds the run's settings the scenario writes, and only those: `until` a word
  or a whole number, `record` a boolean, `seed` a whole number, `at_end` and `multiclock`
  words. A key written with no value counts as not written.
- **Every path is resolved against the scenario's folder**, and names a file that exists;
  `values` is `nothing` where the scenario, or the item, writes none.
- **`simulation`** holds the run's own settings, from its `simulation:` block, or is `nothing`
  where the scenario writes none: `dt`, `duration` and `initial_temperature` as `Float64`s,
  `duration` `nothing` where not written; `F` and `V` each a `NamedTuple` of `Float64`s by
  domain name, sorted, or `nothing`; `discretization` and `coupling` each its type as a
  `Symbol` with its parameters as written, a word read as a type with none, or `nothing`.
- **`workloads:` is a list of items**, a lone item read as a list of one. An item's *Activities*
  are sorted by name; each holds the *Sequence* its *Stream* reads, or `nothing`, and its
  *Stream*'s other settings as written, the idle value as its *Label*, or, where the scenario
  writes it as a mapping, as its fields, a `NamedTuple` of `Float64`s sorted by name.

# Errors

Throws `ArgumentError`, naming the scenario:

- for a key the scenario, an item or the `simulation:` block does not take, or a setting an
  *Activity* under `activities:` does not take, listing those it takes; for a scenario with no
  `workloads:` or an item with no `workload:`; and for a `simulation:` block with no `dt:` or
  no `initial_temperature:`;
- for a path naming no file, giving the path as written and the path looked for;
- for a value of the wrong kind, naming its key.

Throws `SystemError` if `path` cannot be opened.
"""
function load_scenario_document(path::AbstractString)
    what = "the scenario `$(path)`"
    words = Grammar.SCENARIO
    document = _as_document(_load_yaml(path), "a scenario")
    _check_keys(document, words, what, "key")
    folder = dirname(abspath(path))
    run = (:until, :record, :seed, :at_end, :multiclock)
    workloads = get(document, String(words.workloads), nothing)
    workloads === nothing && throw(ArgumentError("$(what) has no `$(words.workloads):`"))
    list = _as_list(workloads, "the `$(words.workloads):` of $(what)")
    return (
        settings=_settings_given(document, words, run, what),
        values=_path_field(document, words.values, folder, what),
        workloads=[
            _read_item(x, folder, "item $(i) of the `$(words.workloads):` of $(what)") for
            (i, x) in enumerate(list)
        ],
        simulation=_read_simulation(document, what),
    )
end

"""
    _read_simulation(document::AbstractDict, what::AbstractString) -> NamedTuple, or nothing

Return the plain form of the `simulation:` block of `document`, the scenario `what` names, as
[`load_scenario_document`](@ref) describes it, or `nothing` where it writes none.
"""
function _read_simulation(document::AbstractDict, what::AbstractString)
    words = Grammar.SIMULATION
    block = get(document, String(Grammar.SCENARIO.simulation), nothing)
    block === nothing && return nothing
    context = "the `$(Grammar.SCENARIO.simulation):` of $(what)"
    entry = _as_mapping(block, context)
    _check_keys(entry, words, context, "key")
    for role in (:dt, :initial_temperature)
        get(entry, String(words[role]), nothing) === nothing && throw(
            ArgumentError(
                "$(context) has no `$(words[role]):`; a run cannot start without one"
            ),
        )
    end
    number(role) = _number_field(entry, words[role], context)
    by_name(role) = _numbers_by_name(entry, words[role], context)
    kind(role) = _type_field(entry, words[role], context)
    return (
        dt=number(:dt),
        duration=number(:duration),
        initial_temperature=number(:initial_temperature),
        F=by_name(:F),
        V=by_name(:V),
        discretization=kind(:discretization),
        coupling=kind(:coupling),
    )
end

"""
    _number_field(entry::AbstractDict, key, context::AbstractString) -> Float64, or nothing

Return the number `entry` writes under `key` as a `Float64`, or `nothing` where it writes none.
"""
function _number_field(entry::AbstractDict, key, context::AbstractString)
    value = get(entry, String(key), nothing)
    value === nothing && return nothing
    return Float64(_read(Real, value, "the `$(key):` of $(context)"))
end

"""
    _numbers_by_name(entry::AbstractDict, key, context::AbstractString) -> NamedTuple, or nothing

Return the mapping `entry` writes under `key`, a number by name, as a `NamedTuple` of
`Float64`s sorted by name, or `nothing` where it writes none. The names are read as written;
whether the chip declares them is checked where the run is built.
"""
function _numbers_by_name(entry::AbstractDict, key, context::AbstractString)
    value = get(entry, String(key), nothing)
    value === nothing && return nothing
    where_ = "the `$(key):` of $(context)"
    mapping = _as_mapping(value, where_)
    names = sort!(collect(keys(mapping)))
    numbers = Tuple(
        Float64(_read(Real, mapping[n], "the `$(n):` of $(where_)")) for n in names
    )
    return NamedTuple{Tuple(Symbol.(names))}(numbers)
end

"""
    _type_field(entry::AbstractDict, key, context::AbstractString) -> NamedTuple, or nothing

Return what `entry` writes under `key` as `(type, parameters)`: a word as the type, with no
parameters; a mapping as the type its [`Grammar.MODEL`](@ref CalvanaEngine.Description.Grammar.MODEL)`.type`
key names, and its other keys as the parameters, plain and sorted by name. `nothing` where it
writes none. Which types and parameters exist is checked where the run is built.
"""
function _type_field(entry::AbstractDict, key, context::AbstractString)
    value = get(entry, String(key), nothing)
    value === nothing && return nothing
    where_ = "the `$(key):` of $(context)"
    value isa AbstractString && return (type=Symbol(value), parameters=(;))
    mapping = _as_mapping(value, where_)
    word = String(Grammar.MODEL.type)
    type = _required(Symbol, mapping, word, where_)
    parameters = Dict(k => v for (k, v) in mapping if k != word)
    return (type=type, parameters=_plain_named(parameters, where_))
end

"""
    _read_item(entry, folder::AbstractString, context::AbstractString) -> NamedTuple

Return one item of a scenario's `workloads:` in its plain form, its paths resolved against
`folder`, `context` naming it in every error.
"""
function _read_item(entry, folder::AbstractString, context::AbstractString)
    words = Grammar.SCENARIO_ITEM
    item = _as_mapping(entry, context)
    _check_keys(item, words, context, "key")
    workload = _path_field(item, words.workload, folder, context)
    workload === nothing && throw(ArgumentError("$(context) has no `$(words.workload):`"))
    given = get(item, String(words.activities), nothing)
    activities = if given === nothing
        Dict{String,Any}()
    else
        _as_mapping(given, "the `$(words.activities):` of $(context)")
    end
    return (
        workload=workload,
        values=_path_field(item, words.values, folder, context),
        seed=_setting(item, words, :seed, context),
        activities=[
            _read_activity(name, activities[name], "the Activity `$(name)` of $(context)")
            for name in sort!(collect(keys(activities)))
        ],
    )
end

"""
    _read_activity(name::AbstractString, entry, context::AbstractString) -> NamedTuple

Return an *Activity*'s entry in a scenario item, `name: {settings}`, as its name, the
*Sequence* its *Stream* reads or `nothing`, and its *Stream*'s other settings; `context` names
it in every error.
"""
function _read_activity(name::AbstractString, entry, context::AbstractString)
    words = Grammar.STREAM
    given = entry === nothing ? Dict{String,Any}() : _as_mapping(entry, context)
    _check_keys(given, words, context, "setting")
    return (
        name=Symbol(name),
        sequence=_field(Symbol, given, words.sequence, context),
        settings=_settings_given(given, words, (:at_end, :multiclock, :idle), context),
    )
end

"""
    _settings_given(entry::AbstractDict, words::NamedTuple, roles::Tuple,
                    context::AbstractString) -> NamedTuple

Return the settings of `roles` that `entry` writes with a value, spelled as `words` gives
them, each read as its kind, in the order of `roles`; `context` names `entry` in every error.
"""
function _settings_given(
    entry::AbstractDict, words::NamedTuple, roles::Tuple, context::AbstractString
)
    given = [role for role in roles if get(entry, String(words[role]), nothing) !== nothing]
    read = Tuple(_setting(entry, words, role, context) for role in given)
    return NamedTuple{Tuple(given)}(read)
end

"""
    _setting(entry::AbstractDict, words::NamedTuple, role::Symbol, context::AbstractString)

Return the setting of `role` that `entry` writes, spelled as `words` gives it, read as its
kind, or `nothing` where it writes none: `until` a word or a whole number, `record` a
boolean, `seed` a whole number, `idle` a word or a mapping of numbers, any other a word.
"""
function _setting(
    entry::AbstractDict, words::NamedTuple, role::Symbol, context::AbstractString
)
    value = get(entry, String(words[role]), nothing)
    value === nothing && return nothing
    where_ = "the `$(words[role]):` of $(context)"
    role === :record && return _read(Bool, value, where_)
    role === :seed && return _whole(value, where_)
    # An idle value is a *Label*, or written out as the fields of the value, as a table writes one.
    role === :idle && value isa AbstractDict && return _label_fields(value, where_)
    if role === :until
        value isa AbstractString && return _read(Symbol, value, where_)
        value isa Integer && !(value isa Bool) && return Int(value)
        throw(
            ArgumentError(
                "$(where_) must be a word or a whole number, got $(_describe_value(value))"
            ),
        )
    end
    return _read(Symbol, value, where_)
end

"""
    _whole(value, context::AbstractString) -> Int

Return `value` as an `Int`, where it is a whole number; throw `ArgumentError` naming
`context` otherwise.
"""
function _whole(value, context::AbstractString)
    value isa Integer && !(value isa Bool) && return Int(value)
    return throw(
        ArgumentError("$(context) must be a whole number, got $(_describe_value(value))")
    )
end

"""
    _path_field(entry::AbstractDict, key, folder::AbstractString, context::AbstractString)
        -> String, or nothing

Return the path `entry` writes under `key`, resolved against `folder` as
[`_resolve`](@ref) does, or `nothing` where it writes none.
"""
function _path_field(
    entry::AbstractDict, key, folder::AbstractString, context::AbstractString
)
    written = _field(String, entry, key, context)
    written === nothing && return nothing
    return _resolve(written, key, folder, context)
end

"""
    _resolve(written::AbstractString, key, folder::AbstractString, context::AbstractString)
        -> String

Return the path `written` under `key`, resolved against `folder` where it is relative.
Throws `ArgumentError` where it names no file, giving it as written and the path looked for.
"""
function _resolve(
    written::AbstractString, key, folder::AbstractString, context::AbstractString
)
    path = normpath(isabspath(written) ? written : joinpath(folder, written))
    isfile(path) || throw(
        ArgumentError(
            "the `$(key): $(written)` of $(context) names no file; looked for `$(path)`"
        ),
    )
    return path
end

"""
    load_workload_document(path::AbstractString) -> NamedTuple

Read the *Workload file* at `path`, and the data files it names, into its plain form:

    (type = :trace, parameters = (…),
     data = [(sequence = :compute, file = "/…/data/compute.csv", content = …), …])

- **`type`** is the kind's key as written, and **`parameters`** the kind's parameters, names
  as `Symbol`s and numbers as written, sorted by name; which keys and kinds are right is
  `Workload`'s.
- **`data`** holds one entry per file: `data: file` gives one, its `sequence` `nothing`;
  `data: {name: file, …}` one per *Sequence* named, sorted by name. Each file is resolved
  against the workload file's folder and read by its extension. A `.csv` file's `content`
  is `(header, rows)`: the columns by name, and each row's cells, a `Symbol` in a column of
  *Labels*, a `Float64` in any other, `nothing` where empty (see [`_read_csv`](@ref)). A
  `.yaml` file's is the samples, each a `NamedTuple` of the keys it writes, an amount or a
  weight a number or a distribution `(type, parameters)` (see [`_read_samples`](@ref)).

# Errors

Throws `ArgumentError`, naming the file: for a key the workload file does not take, `type:`
or `data:` left out, `parameters:` that is not a mapping, or `data:` naming no file; for a
data file that does not exist or is of neither extension; and for what the data file's
reader refuses. Throws `SystemError` if `path` cannot be opened.
"""
function load_workload_document(path::AbstractString)
    what = "the workload file `$(path)`"
    words = Grammar.WORKLOAD_DOCUMENT
    document = _as_document(_load_yaml(path), "a workload file")
    _check_keys(document, words, what, "key")
    type = _required(Symbol, document, words.type, what)
    given = get(document, String(words.parameters), nothing)
    parameters = if given === nothing
        (;)
    else
        _plain_named(given, "the `$(words.parameters):` of $(what)")
    end
    data = get(document, String(words.data), nothing)
    (data === nothing || (data isa AbstractDict && isempty(data))) &&
        throw(ArgumentError("$(what) has no `$(words.data):` naming a file"))
    folder = dirname(abspath(path))
    files = if data isa AbstractDict
        [String(name) => data[name] for name in sort!(collect(keys(data)))]
    else
        [nothing => data]
    end
    entries = map(files) do (name, value)
        place = name === nothing ? what : "the sequence `$(name)` of $(what)"
        value === nothing && throw(ArgumentError("$(place) names no file"))
        written = _read(String, value, "the `$(words.data):` of $(place)")
        file = _resolve(written, words.data, folder, place)
        sequence = name === nothing ? nothing : Symbol(name)
        return (sequence=sequence, file=file, content=_read_data(file))
    end
    return (type=type, parameters=parameters, data=entries)
end

"""
    _plain_named(value, context::AbstractString) -> NamedTuple

Return `value`, a mapping read from YAML, as a `NamedTuple` sorted by key, every value plain
as [`_plain_value`](@ref) makes it. `context` names it in an error for a value that is not a
mapping.
"""
function _plain_named(value, context::AbstractString)
    mapping = _as_mapping(value, context)
    names = sort!(collect(keys(mapping)))
    return NamedTuple{Tuple(Symbol.(names))}(Tuple(_plain_value(mapping[n]) for n in names))
end

"""
    _plain_value(value)

Return `value`, read from YAML, as a plain value: a string as a `Symbol`, a list element by
element, a mapping as a `NamedTuple` sorted by key, anything else as it is.
"""
_plain_value(value::AbstractString) = Symbol(value)
_plain_value(value::AbstractVector) = [_plain_value(x) for x in value]
_plain_value(value::AbstractDict) = _plain_named(value, "a mapping")
_plain_value(value) = value

"""
    _read_data(file::AbstractString)

Return the content of a data file, read by its extension: a `.csv` file by
[`_read_csv`](@ref), a `.yaml` or `.yml` file by [`_read_samples`](@ref). Throws
`ArgumentError` for another extension.
"""
function _read_data(file::AbstractString)
    extension = lowercase(splitext(file)[2])
    extension == ".csv" && return _read_csv(file)
    extension in (".yaml", ".yml") && return _read_samples(file)
    return throw(
        ArgumentError(
            "the data file `$(file)` is neither `.csv` nor `.yaml`; a trace and kernels are " *
            "written as CSV, a library's samples as YAML",
        ),
    )
end

"""
    _read_csv(file::AbstractString)
        -> @NamedTuple{header::Vector{Symbol}, rows::Vector{Vector{Any}}}

Return a CSV data file as its header, the columns by name, and its rows, each cell a
`Symbol` in a column of *Labels* ([`Grammar.LABEL_COLUMNS`](@ref)), a `Float64` in any
other, or `nothing` where empty.

- **A line whose first character, past spaces, is `#`** is a comment, and a blank line is
  skipped; a `#` within a line is part of its cell.
- **Every cell is read as its text**, so a *Label* such as `010` stays `:010`; a number is
  read from its text, `Inf` included.
- A row shorter than the header has its last cells empty. A line ending `\\r\\n` is read as
  one ending `\\n`, and a byte-order mark before the header is dropped.

Throws `ArgumentError`, naming the file: for a file with no header, a header naming a column
twice or leaving one unnamed; for a row with more cells than the header names; and for a
cell of a column of numbers that is not one, naming its row, from 1 after the header, and
its column.
"""
function _read_csv(file::AbstractString)
    kept = [
        rstrip(line, '\r') for
        line in eachline(file) if !isempty(strip(line)) && !startswith(lstrip(line), "#")
    ]
    isempty(kept) &&
        throw(ArgumentError("the data file `$(file)` has no header naming its columns"))
    header = Symbol[Symbol(strip(n)) for n in split(chopprefix(kept[1], "﻿"), ',')]
    unnamed = findfirst(==(Symbol("")), header)
    unnamed === nothing || throw(
        ArgumentError(
            "column $(unnamed) of the header of the data file `$(file)` has no name"
        ),
    )
    twice = unique(filter(n -> count(==(n), header) > 1, header))
    isempty(twice) || throw(
        ArgumentError(
            "the data file `$(file)` names a column twice: " *
            join(("`$(n)`" for n in twice), ", "),
        ),
    )
    # Every cell is read as text, so that a label is never first read as a number, and with
    # no comments, the lines kept above being already the ones that count.
    cells = if length(kept) == 1
        Matrix{String}(undef, 0, length(header))
    else
        # Without `header`, `readdlm` returns the matrix alone, which inference cannot see.
        readdlm(IOBuffer(join(kept[2:end], '\n')), ',', String)::AbstractMatrix
    end
    for r in axes(cells, 1), c in (length(header) + 1):size(cells, 2)
        isempty(strip(cells[r, c])) || throw(
            ArgumentError(
                "row $(r) of the data file `$(file)` has more cells than its header names",
            ),
        )
    end
    labels = Grammar.LABEL_COLUMNS
    rows = map(axes(cells, 1)) do r
        return Any[
            _cell(
                c <= size(cells, 2) ? cells[r, c] : "",
                header[c] in labels,
                file,
                r,
                header[c],
            ) for c in eachindex(header)
        ]
    end
    return (header=header, rows=rows)
end

"""
    _cell(text::AbstractString, label::Bool, file, row::Int, column::Symbol)

Return one CSV cell: `nothing` where empty; a `Symbol` where `label`; a `Float64` read from
its text otherwise, throwing `ArgumentError` naming `file`, `row` and `column` where it is
not a number.
"""
function _cell(text::AbstractString, label::Bool, file, row::Int, column::Symbol)
    cell = strip(text)
    isempty(cell) && return nothing
    label && return Symbol(cell)
    number = tryparse(Float64, cell)
    number === nothing || return number
    return throw(
        ArgumentError(
            "row $(row) of the data file `$(file)` has `$(cell)` in the column `$(column)`, " *
            "which holds numbers",
        ),
    )
end

"""
    _read_samples(file::AbstractString) -> Vector{NamedTuple}

Return a library's samples file as its samples, each a `NamedTuple` of the keys it writes:
its `label` as a `Symbol`; its `cycles` or `seconds`, and its `weight`, each a number as
written, or a distribution, `(type = :shaped_gaussian, parameters = (…))`. The file is a
list of samples, a lone sample read as a list of one.

Throws `ArgumentError`, naming the file and the sample: for a sample that is not a mapping,
or a key it does not take; and for a value that is neither a number nor a mapping naming
its `type:`.
"""
function _read_samples(file::AbstractString)
    what = "the samples file `$(file)`"
    words = Grammar.SAMPLE
    list = _as_list(something(_load_yaml(file), Any[]), what)
    return map(enumerate(list)) do (i, entry)
        context = "sample $(i) of $(what)"
        sample = _as_mapping(entry, context)
        _check_keys(sample, words, context, "key")
        given = [role for role in keys(words) if haskey(sample, String(words[role]))]
        read = map(given) do role
            value = sample[String(words[role])]
            where_ = "the `$(words[role]):` of $(context)"
            role === :label && return role => _read(Symbol, value, where_)
            return role => _draw(value, where_)
        end
        return (; read...)
    end
end

"""
    _draw(value, context::AbstractString)

Return a sample's amount or weight as written: a number, or a distribution as its `type:`
and its parameters, `(type = :shaped_gaussian, parameters = (…))`, the parameters numbers
sorted by name. Throws `ArgumentError` naming `context` for anything else.
"""
function _draw(value, context::AbstractString)
    value isa Real && !(value isa Bool) && return value
    value isa AbstractDict || throw(
        ArgumentError(
            "$(context) must be a number or a distribution, `{type: …, …}`, got " *
            _describe_value(value),
        ),
    )
    return _read_model(value, context)
end

"""
    load_value_table_document(path::AbstractString) -> Dict{Symbol,NamedTuple}

Read the *Value table* in the file at `path` into each *Label*'s value as its fields, a
`NamedTuple` of numbers held as `Float64`s, sorted by name. Which fields a value takes is
for the type the chip gives it.

# Errors

Throws `ArgumentError`, naming the file: for a key other than `values:`, or `values:` left
out; for a *Label*'s value that is not a mapping, or a field that is not a number. Throws
`SystemError` if `path` cannot be opened.
"""
function load_value_table_document(path::AbstractString)
    what = "the value table `$(path)`"
    words = Grammar.VALUE_TABLE
    document = _as_document(_load_yaml(path), "a value table")
    _check_keys(document, words, what, "key")
    given = get(document, String(words.values), nothing)
    given === nothing && throw(ArgumentError("$(what) has no `$(words.values):`"))
    values = _as_mapping(given, "the `$(words.values):` of $(what)")
    return Dict{Symbol,NamedTuple}(
        Symbol(label) => _label_fields(values[label], "the label `$(label)` of $(what)") for
        label in keys(values)
    )
end

"""
    _label_fields(value, context::AbstractString) -> NamedTuple

Return a *Label*'s value as written, its fields as `Float64`s sorted by name; `context` names
it in every error.
"""
function _label_fields(value, context::AbstractString)
    mapping = _as_mapping(value, context)
    return _numbers(mapping, sort!(collect(keys(mapping))), context)
end

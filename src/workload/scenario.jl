# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# `Format` reads a scenario and its files into plain values, knowing no workload type; this
# file builds the workloads from them, for one chip. A workload's values take the type of the
# Activities it feeds, which the chip's power models say, so no file names a type. Names stay
# names: `align` turns them into codes, as for every input of the stages.

# TODO: let a workload kind or a distribution of a user's own, and future ones, be named from
# a file; until then a key names one of these tables' shipped types only.
"""
    WORKLOAD_KINDS

The workload kinds a *Workload file* can name, by the key written after `type:`.

```julia
(trace = TraceData, roofline_kernels = RooflineKernels, sample_library = SampleLibrary)
```
"""
const WORKLOAD_KINDS = (
    trace=TraceData, roofline_kernels=RooflineKernels, sample_library=SampleLibrary
)

"""
    DISTRIBUTIONS

The distributions a library's samples file can name, by the key written after `type:`, each
built with its parameters as keywords.

```julia
(shaped_gaussian = ShapedGaussian,)
```
"""
const DISTRIBUTIONS = (shaped_gaussian=ShapedGaussian,)

"""
    load_scenario(path::AbstractString, catalog::CompiledCatalog, models::AbstractVector)
        -> @NamedTuple{workloads::Vector{Pair}, settings::NamedTuple, simulation}

Read the *Scenario* in the file at `path`, and the files it names, and return its workloads
built for the chip of `catalog`, each paired with its *Streams* by *Activity* name, and the
run's settings it gives. `models` is the power models by code, as
[`align_power_models`](@ref CalvanaEngine.Compile.Catalog.align_power_models)`(catalog, library)`
returns them. The result goes to [`build_workload`](@ref) through `align`, as any workloads named
by hand do, and a workload built in code may be added to its list first.

- **Each workload's values are of the type its *Activities*' dynamic models read**, from
  `models`: no file names a type. Its *Labels*, and its *Streams*' idle *Labels*, are
  valued by the item's value table, or else the scenario's.
- **Each *Stream*'s settings** are as the scenario writes them under its *Activity*, the
  idle value valued (a *Label* by the table, or the fields a mapping writes, as the type's
  keywords, with no table needed), and `sequence`, the number of the *Sequence* it reads: a workload of
  several *Sequences* names them, and each *Activity* names the one its *Stream* reads; every
  *Activity* fed by a workload of one *Sequence*, unnamed, reads that one; a library draws
  one of its own for each.
- **A row of a trace asking for both `seconds` and `cycles`** asks for whichever is the
  longer at its *Entry*'s frequency, a [`Roofline`](@ref) of the row's cycles, one a cycle,
  under a ceiling of cycles over seconds; a [`RooflineActivity`](@ref
  CalvanaEngine.Power.RooflineActivity) value takes the row's knee, its label's or its
  fields' alike, as a roofline's kernels set theirs.
- **`settings`** holds the run's settings the scenario gives, to splat into `build_workload`.
- **`simulation`** holds the scenario's `simulation:` block as its reader returns it, plain and
  unchecked, or `nothing`: the settings of the simulation itself, which a run is built from
  (see [`load_run`](@ref CalvanaEngine.load_run)).

Warns, and goes on without it, of an item naming no *Activity*; of an *Activity* the chip
does not declare; of an item whose *Activities* drive no dynamic power, whose type
nothing gives; and of a `seed:` on a workload that draws nothing.

# Errors

Throws `ArgumentError`, naming the file and the item, for what the files' readers refuse
([`load_scenario_document`](@ref CalvanaEngine.Description.Format.load_scenario_document),
[`load_workload_document`](@ref CalvanaEngine.Description.Format.load_workload_document),
[`load_value_table_document`](@ref CalvanaEngine.Description.Format.load_value_table_document)),
and where:

- a workload kind or a distribution is not in [`WORKLOAD_KINDS`](@ref) or
  [`DISTRIBUTIONS`](@ref), or is given a parameter it does not take, or one of the wrong
  kind;
- one item feeds *Activities* whose models read two types;
- a value table gives a field the type lacks, or leaves out one it needs;
- a data file has a column its kind does not take, or lacks one it needs, holds no row
  where one is needed, or mixes *Labels* and values across a trace's files; or a row of a
  trace asks for neither `seconds` nor `cycles`, or for a negative or `NaN` amount;
- a *Label* has no value, or *Labels* are written and no value table is named; or an idle
  value written as fields has one the type lacks, or lacks one it needs;
- an *Activity* names a *Sequence* its workload lacks, or names none where the workload has
  several, or names one of a library or of a workload of one; or one side of a roofline's
  kernels apart feeds no *Activity*.

Passes on what the workloads' constructors refuse once the files are read, as they refuse it
in code.

# Examples
A core whose one *Activity* replays a trace of labels, from a scenario, its workload file,
its data and a value table written in a folder:
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, power_model_library

julia> using CalvanaEngine.Workload: activity_values, load_scenario, next_input!, build_workload

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: "**"}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: default, activity: COMPUTE}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> models = align_power_models(catalog, power_model_library());

julia> study = mktempdir();

julia> write(joinpath(study, "values.yaml"), "values: {BUSY: {ceq: 1.0e-9}, QUIET: {ceq: 0}}");

julia> write(joinpath(study, "trace.csv"), "seconds,label\\n0.002,BUSY\\n");

julia> write(joinpath(study, "trace.yaml"), "type: trace\\ndata: trace.csv\\n");

julia> write(joinpath(study, "burst.yaml"), \"\"\"
       values: values.yaml
       workloads:
         - workload: trace.yaml
           activities:
             COMPUTE: {idle: QUIET}
       \"\"\");

julia> scenario = load_scenario(joinpath(study, "burst.yaml"), catalog, models);

julia> scenario.workloads[1].second    # each Activity by name, its Stream's one sequence and idle
1-element Vector{Pair{Symbol, @NamedTuple{sequence::Int64, idle::CMOSActivity}}}:
 :COMPUTE => (sequence = 1, idle = CMOSActivity(0.0, 0.0, 0.0))

julia> wl_manager = build_workload(chip, models, resolve_workload_streams(catalog, scenario.workloads));

julia> next_input!(wl_manager, [2e9], [0.8], 100, 1e-3), activity_values(wl_manager)
(2, (CMOSActivity[CMOSActivity(1.0e-9, 0.0, 0.0)],))
```
"""
function load_scenario(
    path::AbstractString, catalog::CompiledCatalog, models::AbstractVector
)
    document = load_scenario_document(path)
    what = "the scenario `$(path)`"
    names = declared_symbols(catalog, ActivityName)
    types = _activity_types(catalog.chip, models, names)
    workloads = Pair[]
    for (i, item) in enumerate(document.workloads)
        context = "item $(i) of $(what) (`$(item.workload)`)"
        if isempty(item.activities)
            @warn "$(context) names no Activity; it is left out"
            continue
        end
        activities = filter(item.activities) do activity
            activity.name in names && return true
            @warn "$(context) feeds `$(activity.name)`, which the chip does not declare " *
                "as an Activity; it is left out"
            return false
        end
        isempty(activities) && continue
        T = _item_type(activities, types, context)
        if T === nothing
            @warn "$(context) feeds only Activities that drive no dynamic power, so no " *
                "model gives its values a type; it is left out"
            continue
        end
        file = item.values === nothing ? document.values : item.values
        table = _item_table(file, T)
        built = _built_workload(item.workload, T, table, item.seed, context)
        push!(workloads, built.workload => _paired(activities, built, table, T, context))
    end
    return (workloads=workloads, settings=document.settings, simulation=document.simulation)
end

"""
    _activity_types(chip::CompiledChip, models::AbstractVector, names::Vector{Symbol})
        -> Dict{Symbol,Vector{Type}}

Return, for each *Activity* of `chip` that drives dynamic power, by its name in `names`, the
*Activity* types its dynamic models read under `models`, each once.
"""
function _activity_types(chip::CompiledChip, models::AbstractVector, names::Vector{Symbol})
    channels = dynamic_channels(chip, models)
    by_position = _by_position(chip, models)
    types = Dict{Symbol,Vector{Type}}()
    for (a, j) in zip(channels.activity, channels.model)
        T = activity_type(by_position[j].dynamic)
        list = get!(types, names[a], Type[])
        T in list || push!(list, T)
    end
    return types
end

"""
    _item_type(activities, types::Dict, context::AbstractString) -> Type, or nothing

Return the *Activity* type that `activities`, an item's *Activities*, read, from `types`;
`nothing` where none drives dynamic power. Throws `ArgumentError` where they read two types, naming them.
"""
function _item_type(activities, types::Dict, context::AbstractString)
    read = unique(T for a in activities for T in get(types, a.name, Type[]))
    isempty(read) && return nothing
    length(read) == 1 && return only(read)
    listing = join(
        (
            "`$(a.name)`, whose models read " * join(nameof.(types[a.name]), " and ") for
            a in activities if haskey(types, a.name)
        ),
        "; ",
    )
    return throw(
        ArgumentError(
            "$(context) feeds $(listing); one workload writes one type, so write one " *
            "workload file for the Activities of each",
        ),
    )
end

"""
    _item_table(path, T::Type) -> Dict{Symbol,T}, or nothing

Return the value table in the file at `path`, each *Label*'s value built as a `T` by its
fields; `nothing` where no table is named, `path` being `nothing`.
"""
_item_table(::Nothing, ::Type) = nothing
function _item_table(path::AbstractString, ::Type{T}) where {T}
    what = "the value table `$(path)`"
    return Dict{Symbol,T}(
        label => _value_of(T, fields, "the label `$(label)` of $(what)") for
        (label, fields) in load_value_table_document(path)
    )
end

"""
    _value_of(T::Type, fields::NamedTuple, context::AbstractString) -> T

Return the value of the *Activity* type `T` that `fields` write, built by its keywords, which
are its fields. Throws `ArgumentError` naming `context` for a field `T` does not have,
listing its fields, and for a field it needs and `fields` leaves out.
"""
function _value_of(::Type{T}, fields::NamedTuple, context::AbstractString) where {T}
    unknown = setdiff(keys(fields), fieldnames(T))
    isempty(unknown) || throw(
        ArgumentError(
            "$(context) gives " *
            join(("`$(f)`" for f in unknown), ", ") *
            ", which a $(nameof(T)) does not have; its fields are " *
            join(("`$(f)`" for f in fieldnames(T)), ", "),
        ),
    )
    # The one call whose error is the caller's: a field the type needs and the file leaves
    # out, which Julia reports as a keyword not assigned.
    try
        return T(; fields...)
    catch error
        error isa UndefKeywordError || rethrow()
        throw(
            ArgumentError("$(context) gives no `$(error.var)`, which a $(nameof(T)) needs")
        )
    end
end

"""
    _need_table(table, context::AbstractString) -> Nothing

Throw `ArgumentError` naming `context`, which writes *Labels*, where `table` is `nothing`, no
value table being named.
"""
function _need_table(table, context::AbstractString)
    table === nothing || return nothing
    return throw(
        ArgumentError(
            "$(context) writes labels, and neither the item nor the scenario names a " *
            "`values:` table to value them",
        ),
    )
end

"""
    _check_labels(table::AbstractDict, labels, context::AbstractString) -> Nothing

Throw `ArgumentError` naming `context` where `table` has no value for some of `labels`,
naming every one, sorted, and the labels it values.
"""
function _check_labels(table::AbstractDict, labels, context::AbstractString)
    absent = sort!(unique(l for l in labels if !haskey(table, l)))
    isempty(absent) && return nothing
    return throw(
        ArgumentError(
            "$(context) writes the label$(length(absent) == 1 ? "" : "s") " *
            "$(_label_list(absent)), which its table does not value; it values " *
            _label_list(keys(table)),
        ),
    )
end

"""
    _built_workload(path::AbstractString, T::Type, table, seed, context::AbstractString)
        -> @NamedTuple{workload, sequences::Union{Nothing,Vector{Symbol}}, all_read::Bool}

Return the workload the *Workload file* at `path` describes, its values of the type `T`, its
*Labels* valued by `table`, with `seed` where it draws; its *Sequences*' names in order, an
empty list for one unnamed *Sequence*, `nothing` for a library, whose *Streams* each draw
their own; and whether every *Sequence* must be read, as a roofline's kernels apart need.
"""
function _built_workload(path::AbstractString, ::Type{T}, table, seed, context) where {T}
    document = load_workload_document(path)
    haskey(WORKLOAD_KINDS, document.type) || throw(
        ArgumentError(
            "$(context) is of the kind `$(document.type)`, which is not a workload kind; " *
            "the kinds are $(_keys_listed(WORKLOAD_KINDS)), and a workload of one's own " *
            "type is built in code",
        ),
    )
    kind = WORKLOAD_KINDS[document.type]
    kind === SampleLibrary ||
        seed === nothing ||
        @warn "$(context) is a $(document.type), which draws nothing; its `seed:` is ignored"
    return _built(kind, document, T, table, seed, context)
end

"""
    _keys_listed(table::NamedTuple) -> String

Return the keys of `table` as a list, each between backticks.
"""
_keys_listed(table::NamedTuple) = join(("`$(k)`" for k in keys(table)), ", ")

"""
    _check_parameters(given::NamedTuple, accepted::Tuple, kind, context) -> Nothing

Throw `ArgumentError` naming `context` where `given` holds a parameter not in `accepted`,
listing those `kind` takes.
"""
function _check_parameters(given::NamedTuple, accepted::Tuple, kind, context)
    unknown = setdiff(keys(given), accepted)
    isempty(unknown) && return nothing
    takes = isempty(accepted) ? "no parameters" : join(("`$(a)`" for a in accepted), ", ")
    return throw(
        ArgumentError(
            "$(context): $(kind) takes no parameter " *
            join(("`$(u)`" for u in unknown), ", ") *
            "; it takes $(takes)",
        ),
    )
end

"""
    _only_file(document::NamedTuple, csv::Bool, kind, context) -> NamedTuple

Return the one data file of `document`, a workload file read, checking that it is one,
unnamed, and a CSV file where `csv`, a YAML one otherwise.
"""
function _only_file(document::NamedTuple, csv::Bool, kind, context)
    data = document.data
    ok =
        length(data) == 1 &&
        only(data).sequence === nothing &&
        (only(data).content isa NamedTuple) == csv
    ok || throw(
        ArgumentError(
            "$(context): $(kind)'s data is one $(csv ? "CSV" : "YAML") file, `data: file`",
        ),
    )
    return only(data)
end

"""
    _built(kind::Type, document::NamedTuple, T::Type, table, seed, context)

Return the workload of `kind` that `document`, a *Workload file* as
[`load_workload_document`](@ref CalvanaEngine.Description.Format.load_workload_document)
reads it, describes, with its *Sequences*' names and whether all must be read, as
[`_built_workload`](@ref) returns them.
"""
function _built(::Type{TraceData}, document, ::Type{T}, table, seed, context) where {T}
    _check_parameters(document.parameters, (), "trace", context)
    read = map(document.data) do entry
        place = "$(context), its data file `$(entry.file)`"
        entry.content isa NamedTuple ||
            throw(ArgumentError("$(place) holds samples; a trace's data is a CSV file"))
        return _trace_rows(entry.content, T, place)
    end
    names = Symbol[e.sequence for e in document.data if e.sequence !== nothing]
    labelled = [r.labelled for r in read if !isempty(r.rows)]
    allequal(labelled) || throw(
        ArgumentError(
            "$(context) writes labels in some data files and values in others; a trace " *
            "holds labels or values, not both",
        ),
    )
    sequences = [r.rows for r in read]
    if isempty(labelled) || !first(labelled)
        # A trace of values whose files hold no row gives no value to read its type off.
        all(isempty, sequences) && return (
            workload=TraceData{T,Seconds,Tuple{}}(sequences),
            sequences=names,
            all_read=false,
        )
        return (
            workload=TraceData(_plain_rows.(sequences)), sequences=names, all_read=false
        )
    end
    _need_table(table, context)
    _check_labels(table, (_label(x) for seq in sequences for x in seq), context)
    # A roofline value takes its knee from its row where the row asks for both kinds; a
    # trace of labels holds one value a label, so such a trace is valued as it is built.
    if T <: RooflineActivity && any(seq -> any(x -> x isa _BothRow, seq), sequences)
        w = TraceData(_valued_rows.(sequences, Ref(table)))
        return (workload=w, sequences=names, all_read=false)
    end
    w = TraceData(_plain_rows.(sequences), table)
    return (workload=w, sequences=names, all_read=false)
end

function _built(
    ::Type{RooflineKernels}, document, ::Type{T}, table, seed, context
) where {T}
    given = document.parameters
    _check_parameters(given, (:per_cycle, :bandwidth, :form), "roofline_kernels", context)
    for k in (:per_cycle, :bandwidth)
        haskey(given, k) ||
            throw(ArgumentError("$(context): roofline_kernels needs `$(k)`"))
    end
    form = get(given, :form, :unit)
    form in (:unit, :split) || throw(
        ArgumentError(
            "$(context): a roofline's form is `unit` or `split`; `$(form)` is given"
        ),
    )
    entry = _only_file(document, true, "roofline_kernels", context)
    (; header, rows) = entry.content
    place = "$(context), its data file `$(entry.file)`"
    split = form === :split
    columns = split ? (:ops, :bytes, :compute, :memory) : (:ops, :bytes, :label)
    _check_columns(header, columns, columns, place)
    isempty(rows) && throw(ArgumentError("$(place) holds no kernel"))
    kernels = map(enumerate(rows)) do (r, row)
        cell = Dict(zip(header, row))
        for c in columns
            cell[c] === nothing &&
                throw(ArgumentError("row $(r) of $(place) has no `$(c)`"))
        end
        split && return (
            ops=cell[:ops],
            bytes=cell[:bytes],
            compute=cell[:compute],
            memory=cell[:memory],
        )
        return (ops=cell[:ops], bytes=cell[:bytes], value=cell[:label])
    end
    _need_table(table, context)
    labels = split ? (:compute, :memory) : (:value,)
    _check_labels(table, (k[c] for k in kernels for c in labels), place)
    w = RooflineKernels(
        kernels, table; per_cycle=given.per_cycle, bandwidth=given.bandwidth, form
    )
    return (workload=w, sequences=split ? [:compute, :memory] : Symbol[], all_read=split)
end

function _built(::Type{SampleLibrary}, document, ::Type{T}, table, seed, context) where {T}
    given = document.parameters
    _check_parameters(given, (:mix, :length), "sample_library", context)
    entry = _only_file(document, false, "sample_library", context)
    place = "$(context), its samples file `$(entry.file)`"
    isempty(entry.content) && throw(ArgumentError("$(place) holds no sample"))
    samples = map(enumerate(entry.content)) do (i, sample)
        haskey(sample, :label) ||
            throw(ArgumentError("sample $(i) of $(place) has no `label`"))
        drawn = (
            k => _drawn(sample[k], "the `$(k)` of sample $(i) of $(place)") for
            k in (:cycles, :seconds, :weight) if haskey(sample, k)
        )
        return (; value=sample.label, drawn...)
    end
    _need_table(table, context)
    _check_labels(table, (s.value for s in samples), place)
    keywords = (; mix=_mix(get(given, :mix, nothing), context), _length(given, context)...)
    w = SampleLibrary(samples, table; keywords..., seed)
    return (workload=w, sequences=nothing, all_read=false)
end

"""
    _mix(value, context) -> Vector{Pair{Int,Float64}}

Return a library's `mix:` as written, a list of `[count, probability]`, as `SampleLibrary`
takes it; `[1 => 1.0]` where it writes none. Throws `ArgumentError` naming `context` for
anything else.
"""
_mix(::Nothing, context) = [1 => 1.0]
function _mix(value, context)
    ok =
        value isa AbstractVector && all(value) do x
            return x isa AbstractVector &&
                   length(x) == 2 &&
                   first(x) isa Integer &&
                   !(first(x) isa Bool) &&
                   last(x) isa Real
        end
    ok || throw(
        ArgumentError(
            "$(context): `mix` is a list of `[count, probability]`, such as " *
            "`[[1, 0.8], [2, 0.2]]`; got `$(value)`",
        ),
    )
    return [Int(first(x)) => Float64(last(x)) for x in value]
end

"""
    _length(given::NamedTuple, context) -> NamedTuple

Return a library's `length`, as a keyword, where `given` writes one, a whole number; throws
`ArgumentError` naming `context` otherwise.
"""
function _length(given::NamedTuple, context)
    haskey(given, :length) || return (;)
    n = given.length
    n isa Integer && !(n isa Bool) ||
        throw(ArgumentError("$(context): `length` is a whole number of Quanta; got `$(n)`"))
    return (; length=n)
end

"""
    _drawn(value, context::AbstractString)

Return a sample's amount or weight: a number as it is, a distribution built from its key in
[`DISTRIBUTIONS`](@ref) and its parameters as keywords. Throws `ArgumentError` naming
`context` for a key not in the table, or parameters its constructor does not take.
"""
_drawn(value::Real, context) = value
function _drawn(value::NamedTuple, context)
    haskey(DISTRIBUTIONS, value.type) || throw(
        ArgumentError(
            "$(context) is of the distribution `$(value.type)`; the distributions are " *
            _keys_listed(DISTRIBUTIONS),
        ),
    )
    D = DISTRIBUTIONS[value.type]
    # The one call whose error is the caller's: parameters the distribution's constructor
    # does not take, or one it needs left out.
    try
        return D(; value.parameters...)
    catch error
        error isa Union{MethodError,UndefKeywordError} || rethrow()
        given = join(("`$(k)`" for k in keys(value.parameters)), ", ")
        throw(
            ArgumentError(
                "$(context): the distribution `$(value.type)` cannot be built from " *
                (isempty(given) ? "no parameters" : given) *
                "; see `$(nameof(D))` for the parameters it takes",
            ),
        )
    end
end

"""
    _BothRow{K}

A trace's row asking for both cycles and seconds, held until it is valued: its key, a value
or a *Label*, and the [`Roofline`](@ref) it asks for.
"""
struct _BothRow{K}
    "The row's value, or its *Label*."
    key::K
    "What it asks for: its cycles at the clock, its seconds at least."
    requirement::Roofline
end

"""
    _trace_rows(content::NamedTuple, T::Type, place)
        -> @NamedTuple{rows::Vector{Any}, labelled::Bool}

Return the rows of a trace's CSV `content`, each a phase `seconds => key`, a *Quantum*
`key => Cycles(cycles)`, or, where it asks for both, as [`_both`](@ref) reads it; and whether
its keys are *Labels*, from a `label` column, or values of the type `T`, from its fields.
`place` names the file in every error.
"""
function _trace_rows(content::NamedTuple, ::Type{T}, place) where {T}
    (; header, rows) = content
    labelled = :label in header
    labelled &&
        any(in(header), fieldnames(T)) &&
        throw(
            ArgumentError(
                "$(place) gives a `label` column beside the fields of a $(nameof(T)); a " *
                "row's value is its label or its fields, not both",
            ),
        )
    amounts = (:seconds, :cycles)
    _check_columns(
        header, (amounts..., (labelled ? (:label,) : fieldnames(T))...), (), place
    )
    any(in(header), amounts) ||
        throw(ArgumentError("$(place) has neither a `seconds` nor a `cycles` column"))
    read = map(enumerate(rows)) do (r, row)
        cell = Dict(zip(header, row))
        key = if labelled
            cell[:label]
        else
            given = (f => cell[f] for f in fieldnames(T) if get(cell, f, nothing) !== nothing)
            _value_of(T, (; given...), "row $(r) of $(place)")
        end
        key === nothing && throw(ArgumentError("row $(r) of $(place) has no `label`"))
        s, c = get(cell, :seconds, nothing), get(cell, :cycles, nothing)
        s === nothing &&
            c === nothing &&
            throw(
                ArgumentError(
                    "row $(r) of $(place) asks for neither `seconds` nor `cycles`"
                ),
            )
        c === nothing && return s => key
        s === nothing && return key => Cycles(c)
        return _both(key, c, s, "row $(r) of $(place)")
    end
    return (rows=Any[read...], labelled=labelled)
end

"""
    _both(key, cycles::Real, seconds::Real, context)

Return a trace's row of `key` asking for both `cycles` and `seconds`, lasting the longer of
the two at its *Entry*'s frequency: a [`_BothRow`](@ref) of `Roofline(cycles, 1, cycles /
seconds)`; a phase of `seconds` where `cycles` is `0`, or either is `Inf`, holding for ever;
a *Quantum* of `cycles` where `seconds` is `0`. Throws `ArgumentError` naming `context` for
an amount negative or `NaN`.
"""
function _both(key, cycles::Real, seconds::Real, context)
    for (name, x) in ((:cycles, cycles), (:seconds, seconds))
        isnan(x) || x < 0 || continue
        throw(ArgumentError("$(context) asks for $(x) `$(name)`; an amount is 0 or more"))
    end
    (iszero(cycles) || isinf(cycles) || isinf(seconds)) &&
        return max(seconds, cycles) => key
    iszero(seconds) && return key => Cycles(cycles)
    return _BothRow(key, Roofline(cycles, 1.0, cycles / seconds))
end

"""
    _label(row) -> Symbol

Return the *Label* of a trace's row of *Labels*, in any of its forms.
"""
_label(row::_BothRow) = row.key
_label(row::Pair{<:Real,Symbol}) = last(row)
_label(row::Pair{Symbol}) = first(row)

"""
    _check_columns(header, accepted, required, place) -> Nothing

Throw `ArgumentError` naming `place` where `header` names a column not in `accepted`, or
lacks one of `required`, listing what it takes.
"""
function _check_columns(header, accepted, required, place)
    unknown = setdiff(header, accepted)
    isempty(unknown) || throw(
        ArgumentError(
            "$(place) has the column" *
            (length(unknown) == 1 ? " " : "s ") *
            join(("`$(u)`" for u in unknown), ", ") *
            ", which it does not take; it takes " *
            join(("`$(a)`" for a in accepted), ", "),
        ),
    )
    absent = setdiff(required, header)
    isempty(absent) || throw(
        ArgumentError("$(place) has no column " * join(("`$(m)`" for m in absent), ", ")),
    )
    return nothing
end

"""
    _plain_rows(rows::Vector) -> Vector

Return a trace's rows with each [`_BothRow`](@ref) as the *Quantum* `key => Roofline(…)`,
a value given the `Roofline`'s knee where it holds one.
"""
function _plain_rows(rows)
    return [
        x isa _BothRow ? (_with_knee(x.key, knee(x.requirement)) => x.requirement) : x for
        x in rows
    ]
end

"""
    _valued_rows(rows::Vector, table) -> Vector

Return a trace's rows of *Labels*, every one in `table`, with each *Label* replaced by its
value, a [`_BothRow`](@ref)'s value given the knee of its `Roofline`.
"""
function _valued_rows(rows, table)
    return map(rows) do x
        x isa _BothRow &&
            return _with_knee(table[x.key], knee(x.requirement)) => x.requirement
        first(x) isa Real && return first(x) => table[last(x)]
        return table[first(x)] => last(x)
    end
end

"""
    _paired(activities, built::NamedTuple, table, T::Type, context) -> Vector{Pair}

Return a scenario item's `activities` as `align` takes them, each *Activity*'s name and its
*Stream*'s settings: the number of the *Sequence* it reads, from its name among `built`'s, and its
idle value, from its *Label* in `table` or built as a `T` from the fields it is written as.
`built` is as [`_built_workload`](@ref) returns it.
"""
function _paired(activities, built::NamedTuple, table, ::Type{T}, context) where {T}
    sequences = built.sequences
    read = Symbol[]
    given = map(activities) do activity
        where_ = "the Activity `$(activity.name)` of $(context)"
        # In a fixed order, the sequence first, then the settings as the scenario writes them.
        settings = Pair{Symbol,Any}[]
        for (key, value) in pairs(activity.settings)
            if key === :idle
                if value isa NamedTuple
                    value = _value_of(T, value, "the `idle:` of $(where_)")
                else
                    _need_table(table, where_)
                    _check_labels(table, (value,), where_)
                    value = table[value]
                end
            end
            push!(settings, key => value)
        end
        name = activity.sequence
        if sequences === nothing || isempty(sequences)
            name === nothing || throw(
                ArgumentError(
                    "$(where_) names the sequence `$(name)`, and its workload has none to " *
                    "name: " *
                    (
                        if sequences === nothing
                            "a library draws a sequence of its own for each Activity"
                        else
                            "its one sequence feeds every Activity"
                        end
                    ),
                ),
            )
            sequences === nothing || pushfirst!(settings, :sequence => 1)
        else
            name === nothing && throw(
                ArgumentError(
                    "$(where_) names no `sequence:`, and its workload has several: " *
                    join(("`$(s)`" for s in sequences), ", "),
                ),
            )
            position = findfirst(==(name), sequences)
            position === nothing && throw(
                ArgumentError(
                    "$(where_) names the sequence `$(name)`, which its workload lacks; it " *
                    "has " *
                    join(("`$(s)`" for s in sequences), ", "),
                ),
            )
            pushfirst!(settings, :sequence => position)
            push!(read, name)
        end
        return activity.name => (; settings...)
    end
    if built.all_read
        side = setdiff(sequences, read)
        isempty(side) || throw(
            ArgumentError(
                "$(context) feeds no Activity from its kernels' `$(first(side))` side; a " *
                "roofline's kernels apart need both sides read, each waiting for the other",
            ),
        )
    end
    return given
end

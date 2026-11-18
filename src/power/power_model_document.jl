# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A document names a model's type by a key, and these two tables are the only place a key
# meets its type. `Format` reads a document into a plain value and writes one back, knowing
# no type; this file builds the model from that value, and the value from the model.

"""
    DYNAMIC_MODELS

The dynamic models a *Power model document* can name, by the key written after `type:` under
`dynamic:`: each model's name in snake_case.

```julia
(cmos_dynamic = CMOSDynamic, roofline_dynamic = RooflineDynamic, no_dynamic = NoDynamic)
```
"""
const DYNAMIC_MODELS = (
    cmos_dynamic=CMOSDynamic, roofline_dynamic=RooflineDynamic, no_dynamic=NoDynamic
)

"""
    STATIC_MODELS

The static models a *Power model document* can name, by the key written after `type:` under
`static:`: each model's name in snake_case, mapped to the type a user writes for it, which
is the model's law where the model built for a chip differs from it.

```julia
(exponential_static = ExponentialStaticLaw, no_static = NoStatic)
```
"""
const STATIC_MODELS = (exponential_static=ExponentialStaticLaw, no_static=NoStatic)

"""
    PowerModel(value::NamedTuple)

Build the power model a *Power model document* describes, from its plain form as
[`parse_power_model_document`](@ref CalvanaEngine.Description.Format.parse_power_model_document)
returns it: each model's type looked up by its key in [`DYNAMIC_MODELS`](@ref) or
[`STATIC_MODELS`](@ref), and called with its parameters as keywords. A type's parameters are
its fields.

# Errors

Throws `ArgumentError`:

- for a key that is not in its family's table, naming that family's keys;
- for parameters other than the type's, naming the type's.

Passes on what the type's constructor throws, such as `ExponentialStaticLaw`'s refusal of a
negative `vbase`.
"""
PowerModel(value::NamedTuple) = _power_model(value, "the power model")

"""
    _power_model(value::NamedTuple, what::AbstractString) -> PowerModel

Build a [`PowerModel`](@ref) from the plain form of a *Power model document*, `what` naming
the document in every error.
"""
function _power_model(value::NamedTuple, what::AbstractString)
    dynamic = _model(DYNAMIC_MODELS, :dynamic, value.dynamic, what)
    static = _model(STATIC_MODELS, :static, value.static, what)
    return PowerModel(dynamic, static)
end

"""
    _model(table::NamedTuple, family::Symbol, entry::NamedTuple, what::AbstractString)

Return the model of `family` that `entry`, a key and its parameters, names in `table`.
"""
function _model(table::NamedTuple, family::Symbol, entry::NamedTuple, what::AbstractString)
    (; type, parameters) = entry
    haskey(table, type) || throw(
        ArgumentError(
            "$(what)'s $(family) model is `$(type)`, which names no $(family) model; the " *
            "$(family) models are $(_keys(table))",
        ),
    )
    T = table[type]
    expected = fieldnames(T)
    Set(keys(parameters)) == Set(expected) || throw(
        ArgumentError(
            "$(what)'s $(family) model `$(type)` takes " *
            (
                if isempty(expected)
                    "no parameters"
                else
                    "the parameters $(_keys(expected))"
                end
            ) *
            "; got " *
            (isempty(parameters) ? "none" : _keys(keys(parameters))),
        ),
    )
    return T(; parameters...)
end

"""
    _keys(names) -> String

Return `names`, the keys of a `NamedTuple` or the `Symbol`s themselves, as a list in
backticks.
"""
_keys(table::NamedTuple) = _keys(keys(table))
_keys(names) = join(("`$(name)`" for name in names), ", ")

"""
    parse_power_model(text::AbstractString) -> PowerModel

Build the power model the *Power model document* in `text` describes: its dynamic model and
its static model, each named by its key in [`DYNAMIC_MODELS`](@ref) or
[`STATIC_MODELS`](@ref) and given its parameters, as numbers.

# Errors

Throws `ArgumentError`, naming the document, for what
[`parse_power_model_document`](@ref CalvanaEngine.Description.Format.parse_power_model_document)
refuses in the document's shape, and for what [`PowerModel`](@ref)`(value)` refuses in its
keys and parameters. Passes on what a type's constructor throws.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSDynamic, NoStatic, PowerModel, parse_power_model

julia> parse_power_model(\"\"\"
       dynamic: {type: cmos_dynamic}
       static: {type: no_static}
       \"\"\")
PowerModel{CMOSDynamic, NoStatic}(CMOSDynamic(), NoStatic())

julia> parse_power_model(\"\"\"
       dynamic: {type: exponential_static}
       static: {type: no_static}
       \"\"\")
ERROR: ArgumentError: the power model document's dynamic model is `exponential_static`, which names no dynamic model; the dynamic models are `cmos_dynamic`, `roofline_dynamic`, `no_dynamic`
[...]
```

See also [`load_power_model`](@ref), [`emit_power_model`](@ref) and
[`load_power_models`](@ref).
"""
function parse_power_model(text::AbstractString)
    return _power_model(parse_power_model_document(text), "the power model document")
end

"""
    load_power_model(path::AbstractString) -> PowerModel

Build the power model the *Power model document* in the file at `path` describes.

Reads the file and then behaves as [`parse_power_model`](@ref), its errors naming `path`.
Throws `SystemError` if `path` cannot be opened.
"""
function load_power_model(path::AbstractString)
    what = "the power model document `$(path)`"
    return _power_model(load_power_model_document(path), what)
end

"""
    emit_power_model(model::PowerModel) -> String

Render `model` as a *Power model document*: each of its two models under its key in
[`DYNAMIC_MODELS`](@ref) or [`STATIC_MODELS`](@ref), with the type's fields as its
parameters. [`parse_power_model`](@ref) reads the result back to a model equal to `model`.

Throws `ArgumentError` naming the type for a model whose type has no key in its family's
table, such as a model defined outside the engine: no document could name it, so none is
written.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: emit_power_model, power_models

julia> print(emit_power_model(power_models()[:default]))
dynamic:
  type: cmos_dynamic
static:
  type: exponential_static
  icc: 10000
  vexp: 1
  vbase: 2
  vnom: 0.8
  vstep: 0.1
  tbase: 2
  tnom: 318
  tstep: 25
```
"""
function emit_power_model(model::PowerModel)
    value = (
        dynamic=_entry(DYNAMIC_MODELS, :dynamic, model.dynamic),
        static=_entry(STATIC_MODELS, :static, model.static),
    )
    return emit_power_model_document(value)
end

"""
    _entry(table::NamedTuple, family::Symbol, model) -> NamedTuple

Return `model`, of `family`, as a document's entry: its key in `table` and its fields as
parameters.
"""
function _entry(table::NamedTuple, family::Symbol, model)
    T = typeof(model)
    index = findfirst(==(T), values(table))
    index === nothing && throw(
        ArgumentError(
            "the $(family) model $(_as_written(T)) has no key to write after `type:`, so " *
            "the document could not be read back; the $(family) models a document can " *
            "name are $(_keys(table))",
        ),
    )
    names = fieldnames(T)
    parameters = NamedTuple{names}(map(name -> getfield(model, name), names))
    return (type=keys(table)[index], parameters=parameters)
end

"""
    load_power_models(description::ChipDescription, folder::AbstractString)
        -> Dict{Symbol,PowerModel}

Read every *Power model document* that `description`'s `power_models:` section binds to a
power model by its `file:`, and return the models by name.

`folder` is the folder a relative `file:` is read from: the one the *Chip document* is in.
An absolute `file:` is read as written.

Only the power models with a `file:` are returned. One given no file, such as a model the
engine ships or one built in code, is added by the caller: `merge` the result into
[`power_models`](@ref)`()`, or add to it with [`add_power_model!`](@ref).

# Errors

Throws `ArgumentError` for a file that does not exist, naming the power model, the path the
chip document writes and the path looked for; and passes on what
[`load_power_model`](@ref) throws.

# Examples
```jldoctest
julia> using CalvanaEngine: parse_config

julia> using CalvanaEngine.Power: load_power_models, power_models

julia> folder = mktempdir();

julia> mkdir(joinpath(folder, "power_models"));

julia> write(joinpath(folder, "power_models", "sram.yaml"), "dynamic: {type: cmos_dynamic}\\nstatic: {type: no_static}\\n");

julia> description = parse_config(\"\"\"
       vocabulary:
         power_models: [default, sram]
       power_models:
         sram: {file: power_models/sram.yaml}
       \"\"\");

julia> sort!(collect(keys(load_power_models(description, folder))))
1-element Vector{Symbol}:
 :sram

julia> library = merge(power_models(), load_power_models(description, folder));

julia> sort!(collect(keys(library)))
4-element Vector{Symbol}:
 :default
 :none
 :roofline
 :sram
```
"""
function load_power_models(description::ChipDescription, folder::AbstractString)
    library = Dict{Symbol,PowerModel}()
    for name in declared_symbols(description.vocabulary, PowerModelType)
        file = domain_property(description.tree, PowerModelType, name, :file)
        file === nothing && continue
        path = joinpath(folder, file)
        isfile(path) || throw(
            ArgumentError(
                "the power model `:$(name)` names the file `$(file)`, which does not " *
                "exist: looked for at `$(path)`",
            ),
        )
        library[name] = load_power_model(path)
    end
    return library
end

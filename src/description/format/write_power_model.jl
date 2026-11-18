# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    emit_power_model_document(value::NamedTuple) -> String

Render the plain form of a power model, as [`parse_power_model_document`](@ref) returns
it, as a *Power model document*: `dynamic:` and then `static:`, each with its `type:` first
and then its parameters, in the order `parameters` holds them.

Reading the result back with [`parse_power_model_document`](@ref) gives `value` again, its
parameters sorted by name.

# Examples
```jldoctest
julia> using CalvanaEngine.Format: emit_power_model_document

julia> print(emit_power_model_document((
           dynamic=(type=:cmos_dynamic, parameters=(;)),
           static=(type=:exponential_static, parameters=(icc=1e4, vexp=1.0)),
       )))
dynamic:
  type: cmos_dynamic
static:
  type: exponential_static
  icc: 10000
  vexp: 1
```
"""
function emit_power_model_document(value::NamedTuple)
    io = IOBuffer()
    for (role, word) in pairs(Grammar.POWER_MODEL_DOCUMENT)
        model = value[role]
        println(io, word, ":")
        println(io, "  ", Grammar.MODEL.type, ": ", _emit(model.type))
        for (name, number) in pairs(model.parameters)
            println(io, "  ", name, ": ", _emit(number))
        end
    end
    return String(take!(io))
end

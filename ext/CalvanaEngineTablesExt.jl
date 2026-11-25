# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Loaded with Tables.jl: a simulation record's rows, or a run's (`temperature_rows` and its
# siblings), become tables, read row by row as they are produced, so that CSV.jl writes them
# and DataFrames.jl reads them with no copy made first.
module CalvanaEngineTablesExt

using CalvanaEngine: _RunRows
using CalvanaEngine.Simulation: _Rows
using Tables: Tables

Tables.istable(::Type{<:Union{_Rows,_RunRows}}) = true
Tables.rowaccess(::Type{<:Union{_Rows,_RunRows}}) = true
Tables.rows(rows::Union{_Rows,_RunRows}) = rows
Tables.schema(rows::Union{_Rows,_RunRows}) = Tables.Schema(eltype(rows))

end # module CalvanaEngineTablesExt

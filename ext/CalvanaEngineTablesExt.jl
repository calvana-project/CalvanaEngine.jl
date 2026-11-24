# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# Loaded with Tables.jl: a simulation record's rows (`temperature_rows` and its siblings)
# become tables, read row by row as they are produced, so that CSV.jl writes them and
# DataFrames.jl reads them with no copy made first.
module CalvanaEngineTablesExt

using CalvanaEngine.Simulation: _Rows
using Tables: Tables

Tables.istable(::Type{<:_Rows}) = true
Tables.rowaccess(::Type{<:_Rows}) = true
Tables.rows(rows::_Rows) = rows
Tables.schema(rows::_Rows) = Tables.Schema(eltype(rows))

end # module CalvanaEngineTablesExt

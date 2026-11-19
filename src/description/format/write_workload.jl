# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    save_workload_document(path::AbstractString, value::NamedTuple) -> String

Write the plain form of a *Workload file*, as [`load_workload_document`](@ref) returns it,
as the file at `path` and its CSV data files, and return `path`:

    (type = :trace, parameters = (;),
     data = [(sequence = :s1, file = "recorded/s1.csv",
              content = (header = [:seconds, :ceq], rows = [Any[0.002, 1.0e-9], …])), …])

- **The workload file** writes `type:`, `parameters:` where there are any, and `data:`, one
  file, or a mapping of each *Sequence*'s name to its file, every name quoted where YAML
  would read it as something else.
- **Each data file** is written at its `file`, resolved against the folder of `path` where
  relative, its folder made where missing: the header, then each row, a `nothing` cell left
  empty, a number written so that it reads back exactly, a *Label* as its text.
- **Existing files are overwritten**; files of the folder it names none of are left as they
  are.

Reading the result back with `load_workload_document` gives `value` again, its cells as the
reader holds them (numbers as `Float64`s) and its *Sequences* sorted by name.

Only CSV data is written: the content of every entry is a header and its rows.
"""
function save_workload_document(path::AbstractString, value::NamedTuple)
    words = Grammar.WORKLOAD_DOCUMENT
    folder = dirname(abspath(path))
    io = IOBuffer()
    println(io, words.type, ": ", _emit(value.type))
    if !isempty(value.parameters)
        println(io, words.parameters, ":")
        for (name, x) in pairs(value.parameters)
            println(io, "  ", _scalar(String(name)), ": ", _emit(x))
        end
    end
    data = value.data
    if length(data) == 1 && only(data).sequence === nothing
        println(io, words.data, ": ", _scalar(only(data).file))
    else
        println(io, words.data, ":")
        for entry in data
            println(io, "  ", _emit(entry.sequence), ": ", _scalar(entry.file))
        end
    end
    for entry in data
        file = isabspath(entry.file) ? entry.file : joinpath(folder, entry.file)
        mkpath(dirname(file))
        write(file, _csv_text(entry.content))
    end
    write(path, take!(io))
    return path
end

"""
    _csv_text(content::NamedTuple) -> String

Return the CSV text of a data file's `content`, its `header` and `rows`: a `nothing` cell
empty, a number as the shortest text that reads back as the same `Float64`, a *Label* as its
text.
"""
function _csv_text(content::NamedTuple)
    io = IOBuffer()
    println(io, join(content.header, ","))
    for row in content.rows
        println(io, join((_csv_cell(x) for x in row), ","))
    end
    return String(take!(io))
end

"""
    _csv_cell(x) -> String

Return one CSV cell's text: empty for `nothing`, a number as the shortest text that reads
back as the same `Float64`, a *Label* as its name.
"""
_csv_cell(::Nothing) = ""
_csv_cell(x::Real) = string(Float64(x))
_csv_cell(x::Symbol) = String(x)

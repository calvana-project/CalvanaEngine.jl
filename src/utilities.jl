# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Utilities

Helpers every other module of the package uses, none of them for a caller: how an error
message shows a type or a value.
"""
module Utilities

# Every name here is internal to the package, and is not `public`: each module that uses one
# imports it by name, as the one exception to keeping a name shared across modules public.

"""
    _as_written(x) -> String

Return `x` as a caller writes it in Julia, for an error message: a type or a value whose type
is shown by its short name, `Class` or `Scaled(-1.0)`, whatever the caller has imported.
Type parameters are kept, `P{Class}`. Other modules add methods for values a caller writes
in another form, such as a *Typed symbol* written `:core`.
"""
_as_written(T::Type) = sprint(show, T; context=_context(T))
_as_written(value) = repr(value; context=_context(typeof(value)))

# Julia prints a type's full path unless its name is visible from the `:module` of the
# context, `Main` by default, so a message would depend on what the caller has imported. A
# type's own module always sees its name. Base's and Core's types are visible from `Main`
# already, and printed from `Core` an alias such as `Vector` would gain a `Base.` prefix.
"""
    _context(T::Type) -> Pair{Symbol,Module}

Return the IO context under which `T` prints by its short name.
"""
function _context(T::Type)
    home = _home(T)
    return :module => (home === Core || home === Base ? Main : home)
end

"""
    _home(T::Type) -> Module

Return the module `T` is defined in, or `Main` for a type with none, such as a `Union`.
"""
_home(T::Union{DataType,UnionAll}) = parentmodule(T)
_home(::Type) = Main

end # module Utilities

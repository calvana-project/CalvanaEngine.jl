```@meta
CurrentModule = CalvanaEngine
```

# Workload — internals of the step

The internal helpers that run at every step of the simulation, inside
[`next_input!`](@ref CalvanaEngine.Workload.next_input!): how the manager turns *Quanta* into
steps, serves and ends them, and records the history.

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Public = false
Pages = ["workload/stepping.jl", "workload/chip_workload.jl"]
```

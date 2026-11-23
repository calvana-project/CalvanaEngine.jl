```@meta
CurrentModule = CalvanaEngine
```

# Workload — internals of the setup

The internal helpers that run once, when [`build_workload`](@ref CalvanaEngine.Workload.build_workload)
builds a workload: how its inputs are checked and what it refuses, how the *Entries* are built
and routed to the power models' *Channels*, how a workload's labels are given their values, the
tools that run a workload by hand, and the helpers of the models the engine ships.

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Public = false
Pages = [
    "workload/workload_setup.jl",
    "workload/quantum.jl",
    "workload/tools.jl",
    "workload/value_table.jl",
    "workload/scenario.jl",
    "workload/trace_file.jl",
    "workload/models/trace_replay.jl",
    "workload/models/stochastic.jl",
]
```

```@meta
CurrentModule = CalvanaEngine
```

# Workload — internals

The internal helpers of the workload setup, how the *Entries* are built and routed to the
power models' *Channels* and what `workload` refuses, and those of the models the engine
ships.

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Public = false
Pages = [
    "workload/chip_workload.jl",
    "workload/workload_setup.jl",
    "workload/reroute.jl",
    "workload/tools.jl",
    "workload/models/trace_replay.jl",
    "workload/models/stochastic.jl",
]
```

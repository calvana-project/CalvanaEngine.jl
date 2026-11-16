```@meta
CurrentModule = CalvanaEngine
```

# Workload — the shipped models

The public names of the models the engine ships: a trace replayed as written, and a library of
samples drawn at random.

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Private = false
Pages = [
    "workload/models/trace_replay.jl",
    "workload/models/stochastic.jl",
    "workload/sampling.jl",
]
```

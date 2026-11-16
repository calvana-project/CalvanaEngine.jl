```@meta
CurrentModule = CalvanaEngine
```

# Workload — writing a model

The public names a workload model is written against: the interface a model implements, the
kinds of requirement that say how a *Quantum*'s work is timed, and the *Quantum* with its
barriers.

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Private = false
Pages = ["workload/interface.jl", "workload/requirement.jl", "workload/quantum.jl"]
```

```@meta
CurrentModule = CalvanaEngine
```

# Workload

The public names of [`Workload`](@ref CalvanaEngine.Workload). Its internal helpers are on the
next page, and the roofline's names on [Roofline](../roofline.md).

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Private = false
Filter = t -> !(nameof(t) in (:Roofline, :RooflineKernels, :knee))
```

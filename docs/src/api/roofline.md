```@meta
CurrentModule = CalvanaEngine
```

# Roofline

The names of the roofline, an add-on built on the interfaces any model uses: its kind of
requirement and its model, in [`Workload`](@ref CalvanaEngine.Workload), and its power, in
[`Power`](@ref CalvanaEngine.Power). [The roofline](../workload/roofline.md) explains how they
fit.

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Workload, Main.CalvanaEngine.Power]
Pages = [
    "workload/models/roofline/roofline.jl",
    "workload/models/roofline/kernels.jl",
    "power/models/roofline_dynamic.jl",
]
Private = false
```

## Internals

```@autodocs
Modules = [Main.CalvanaEngine.Workload, Main.CalvanaEngine.Power]
Pages = [
    "workload/models/roofline/roofline.jl",
    "workload/models/roofline/kernels.jl",
    "power/models/roofline_dynamic.jl",
]
Public = false
```

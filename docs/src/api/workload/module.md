```@meta
CurrentModule = CalvanaEngine
```

# Workload

The public names of [`Workload`](@ref CalvanaEngine.Workload) used to build and run a workload:
the stage, the bound workload the simulation steps, and the tools that run one by hand. The names
a model is written against are on [Writing a model](interface.md), the models the engine ships
on [The shipped models](models.md), the internal helpers on [Internals: setup](setup.md) and [Internals: the step](stepping.md), and the
roofline's names on [Roofline](../roofline.md).

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Workload]
Private = false
Pages = [
    "workload/Workload.jl",
    "workload/workload_setup.jl",
    "workload/chip_workload.jl",
    "workload/tools.jl",
    "workload/scenario.jl",
    "workload/trace_file.jl",
]
```

## Index

```@index
Modules = [Main.CalvanaEngine.Workload]
```

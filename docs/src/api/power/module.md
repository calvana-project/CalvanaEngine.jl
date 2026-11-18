```@meta
CurrentModule = CalvanaEngine
```

# Power

The public names of [`Power`](@ref CalvanaEngine.Power). Its internal helpers are on the next
page, and the roofline's power on [Roofline](../roofline.md).

The examples run after the `using` lines of [Running the examples](@ref running-the-examples).

```@autodocs
Modules = [Main.CalvanaEngine.Power]
Private = false
Filter = t -> !(t isa Type && nameof(t) in (:RooflineActivity, :RooflineDynamic))
```

## Index

```@index
Modules = [Main.CalvanaEngine.Power]
```

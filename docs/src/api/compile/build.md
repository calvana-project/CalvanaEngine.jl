```@meta
CurrentModule = CalvanaEngine
```

# Compile — build

The internal helpers of the build phase: the graphs over the *Tiles*, the compiled chip
made from numbers only, the *Tiles* grouped into *Drives*, and the check that every *Tile*
whose temperature evolves reaches one held at a fixed temperature.

```@autodocs
Modules = [Main.CalvanaEngine.Compile]
Public = false
Pages = ["compile/build/graphs.jl", "compile/build/adjacency.jl", "compile/build/compiled_chip.jl", "compile/build/drives.jl", "compile/build/reach.jl"]
```

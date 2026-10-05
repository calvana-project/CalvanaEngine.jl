```@meta
CurrentModule = CalvanaEngine
```

# Geometry — regions

The internal helpers behind regions: the operations every region answers, rectangles and
regions made of them, their construction and set operations, and placing one region against
another.

```@autodocs
Modules = [Main.CalvanaEngine.Geometry]
Public = false
Pages = [
    "geometry/operations.jl",
    "geometry/regions/region.jl",
    "geometry/regions/axis_aligned/aarect.jl",
    "geometry/regions/axis_aligned/aaregion.jl",
]
```

# CalvanaEngine

[![Dev](https://img.shields.io/badge/docs-dev-blue.svg)](https://calvana-project.github.io/CalvanaEngine.jl/dev/)
[![Build Status](https://github.com/calvana-project/CalvanaEngine.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/calvana-project/CalvanaEngine.jl/actions/workflows/CI.yml?query=branch%3Amain)
[![Coverage](https://codecov.io/gh/calvana-project/CalvanaEngine.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/calvana-project/CalvanaEngine.jl)
[![Aqua](https://raw.githubusercontent.com/JuliaTesting/Aqua.jl/master/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

CalvanaEngine is the core of Calvana, a family of Julia packages for modelling the temperature
and power of chips and for controlling them. With it you describe a chip and run it under a
workload fast enough to compare many designs, or to test a thermal or power controller in the
loop. The other Calvana packages build on it.

**Status:** an early public preview. It is not registered in Julia's General registry yet, and
names may change before the first release.

## Install

Julia 1.12 or later:

```julia
using Pkg; Pkg.add(url="https://github.com/calvana-project/CalvanaEngine.jl")
```

## What is inside

| Part | What it does | Read |
|---|---|---|
| Description | a chip in two YAML files: its parts, its stack of layers, its floorplan | [overview](https://calvana-project.github.io/CalvanaEngine.jl/dev/description/overview/) · [tree](https://calvana-project.github.io/CalvanaEngine.jl/dev/description/tree/) · [stack](https://calvana-project.github.io/CalvanaEngine.jl/dev/description/stack/) · [floorplan](https://calvana-project.github.io/CalvanaEngine.jl/dev/description/floorplan/) |
| Compile | turns the two files into the numbered tiles a model runs on | [API](https://calvana-project.github.io/CalvanaEngine.jl/dev/api/compile/module/) |
| Thermal | the chip's thermal model, built from its stack and floorplan | [API](https://calvana-project.github.io/CalvanaEngine.jl/dev/api/thermal/module/) |
| Power | dynamic and static power models, and the ones the engine ships | [API](https://calvana-project.github.io/CalvanaEngine.jl/dev/api/power/module/) |
| Workload | what the chip runs, and the activity its power reads | [how it is built](https://calvana-project.github.io/CalvanaEngine.jl/dev/workload/structure/) · [the roofline](https://calvana-project.github.io/CalvanaEngine.jl/dev/workload/roofline/) |
| Simulation | the thermal model stepped in time with its power and workload, and the record of each run | — |

## Where next

- [The documentation](https://calvana-project.github.io/CalvanaEngine.jl/dev/): the guides,
  [how the parts fit](https://calvana-project.github.io/CalvanaEngine.jl/dev/developer/), the
  [glossary](https://calvana-project.github.io/CalvanaEngine.jl/dev/description/overview/#Glossary)
  and the [API reference](https://calvana-project.github.io/CalvanaEngine.jl/dev/api/engine/).
- [CalvanaPlots](https://github.com/calvana-project/CalvanaPlots.jl): a 3D viewer and figures of
  what the engine describes and runs.
- [calvana-demos](https://github.com/calvana-project/calvana-demos): chips from published
  thermal tools, run with the engine and drawn with the plots.

## Licence

Apache License 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).

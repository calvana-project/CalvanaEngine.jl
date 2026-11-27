```@meta
CurrentModule = CalvanaEngine
```

# Simulation — internals

The internal helpers of the simulation: the form every step takes, how a step solves, and the
step functions a simulation calls.

```@autodocs
Modules = [Main.CalvanaEngine.Simulation]
Public = false
Pages = ["simulation/Simulation.jl", "simulation/discretization/interface.jl", "simulation/discretization/zero_order_hold.jl", "simulation/discretization/euler.jl", "simulation/discretization/auto_discretization.jl", "simulation/discrete_thermal.jl", "simulation/coupling.jl", "simulation/simulator.jl", "simulation/record.jl", "simulation/rows.jl", "simulation/simulate.jl", "simulation/steady_state.jl", "simulation/reports.jl"]
```

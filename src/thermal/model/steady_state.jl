# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    steady_state(thermal::ChipThermal, P::AbstractVector, T_boundary) -> Vector{Float64}

Return the temperature of every *Tile*, in K, once `thermal` has settled under a constant
power `P` on every *Tile*, in W, with its *Boundary Tiles* held at `T_boundary`, in K, one
number for all or one temperature each: the states first, by *Tile* number, then the
*Boundary Tiles*' temperatures, so the result is a temperature vector over every *Tile* as a
simulation takes one.

**No starting temperature is taken: the result depends only on `P` and `T_boundary`.** The
model is linear and every state's heat reaches a *Boundary Tile*, so wherever the
temperatures start, their difference from the steady state decays to zero; the start shapes
the way there, never where it ends. The *Boundary Tiles* set the level: with no power, every
*Tile* settles at the boundary temperature, or between them where several differ.

The power is held as given: a static power that rises with temperature is not followed to
its own steady state, which the methods taking a `ChipPower` find, in
[`Simulation`](@ref CalvanaEngine.Simulation). The cost is one sparse factorization of
`thermal.A`.

# Errors

- Throws `DimensionMismatch` where `P` does not hold one power per *Tile*, or `T_boundary`,
  as a vector, one temperature per *Boundary Tile*.
- Throws `ArgumentError` where the chip has no *Boundary Tile*, since its heat has nowhere to
  go and its temperatures no steady state.

# Examples
A die of four *Tiles* under air at 298.15 K, one *Tile* heated by 1 W; the rise of the heated
*Tile*, its two neighbours, the far one and the air:
```jldoctest
julia> using CalvanaEngine.Thermal: build_thermal, steady_state

julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE}]
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip) = compile_chip(description, floorplan);

julia> T = steady_state(build_thermal(chip), [1.0, 0, 0, 0, 0], [298.15]);

julia> round.(T .- 298.15; sigdigits=3)
5-element Vector{Float64}:
 0.18
 0.00339
 0.00339
 0.000128
 0.0
```
"""
function steady_state(thermal::ChipThermal, P::AbstractVector, T_boundary::AbstractVector)
    n, N = size(thermal.B_power)
    length(P) == N || throw(
        DimensionMismatch(
            "`P` holds $(length(P)) powers; the chip has $N Tiles, one power each"
        ),
    )
    length(T_boundary) == N - n || throw(
        DimensionMismatch(
            "`T_boundary` holds $(length(T_boundary)) temperatures; the chip has $(N - n) " *
            "Boundary Tiles, one temperature each",
        ),
    )
    N > n || throw(
        ArgumentError(
            "the chip has no Boundary Tile: its heat has nowhere to go, so its temperatures " *
            "have no steady state",
        ),
    )
    # At a steady state ẋ = 0, so A x = -(B_power P + B_boundary T_b).
    x = -(thermal.A \ (thermal.B_power * P + thermal.B_boundary * T_boundary))
    # The result is laid out as the simulation's temperature vector, every Tile by number, the
    # states then the Boundary Tiles, so what reads or plots one reads this.
    return [x; T_boundary]
end

function steady_state(thermal::ChipThermal, P::AbstractVector, T_boundary::Real)
    n, N = size(thermal.B_power)
    return steady_state(thermal, P, fill(Float64(T_boundary), N - n))
end

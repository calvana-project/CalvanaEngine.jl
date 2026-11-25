# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    time_constants(thermal::ChipThermal) -> Vector{Float64}
    time_constants(A::AbstractMatrix, capacity::AbstractVector) -> Vector{Float64}

Return the time constants of a thermal model, in seconds, one for each state, slowest
first: the [`ChipThermal`](@ref) that [`build_thermal`](@ref) returns, or its `A` and
`capacity`.

The slowest is how long the chip takes to settle; the fastest bounds the time step a
simulation may take. A group of states whose heat reaches no *Boundary Tile* has an
infinite time constant.

The cost is that of a dense symmetric eigenvalue problem: memory in the square of the number
of states, and time in its cube.

# Errors

Throws `DimensionMismatch` where `A` is not square with one row per entry of `capacity`.

# Examples
```jldoctest
julia> using CalvanaEngine.Thermal: build_thermal, time_constants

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
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip) = compile_chip(description, floorplan);

julia> round.(time_constants(build_thermal(chip)); sigdigits=4)
1-element Vector{Float64}:
 0.005328
```
"""
function time_constants(A::AbstractMatrix, capacity::AbstractVector)
    n = length(capacity)
    size(A) == (n, n) || throw(
        DimensionMismatch(
            "`A` is $(size(A)), where $(length(capacity)) capacities need ($n, $n)"
        ),
    )
    # A = -Θ⁻¹Γ with Γ symmetric, so Θ^½ (-A) Θ^-½ = Θ^-½ Γ Θ^-½ is symmetric and has the
    # rates of A, negated: real, and found by the symmetric solver.
    root = sqrt.(capacity)
    scaled = -Matrix{Float64}(A) .* root ./ transpose(root)
    rates = eigvals(Symmetric(scaled))
    return sort!(inv.(rates); rev=true)
end

time_constants(thermal::ChipThermal) = time_constants(thermal.A, thermal.capacity)

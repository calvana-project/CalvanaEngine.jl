# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    _STEADY_TOL

The largest change, in K, of any *Tile* in a pass of [`steady_state`](@ref) at which it
takes the temperatures as settled, where the caller gives no `tol`.
"""
const _STEADY_TOL = 1e-6

"""
    _STEADY_MAXITER

The most passes [`steady_state`](@ref) runs where the caller gives no `maxiter`.
"""
const _STEADY_MAXITER = 1_000

"""
    steady_state(thermal::ChipThermal, chip_power::ChipPower, F, V, values::Tuple, T_boundary;
                 tol=1e-6, maxiter=1000, relaxation=1.0)
        -> @NamedTuple{T, static, status, iterations}
    steady_state(thermal::ChipThermal, chip_power::ChipPower, p_dynamic::AbstractVector, V,
                 T_boundary; tol=1e-6, maxiter=1000, relaxation=1.0)
        -> @NamedTuple{T, static, status, iterations}

Find the temperature of every *Tile*, in K, at which `thermal` settles under the power of
`chip_power`: the dynamic power held, the static power followed to its own steady state as
it changes with the temperatures it causes. The *Boundary Tiles* are held at `T_boundary`,
in K, one number for all or one temperature each.

- **The first form** takes the dynamic power from `F`, each clock domain's frequency in Hz,
  `V`, each voltage domain's voltage in V, and `values`, the *Activity* values of each
  model's dynamic *Channels*, as [`dynamic_power!`](@ref CalvanaEngine.Power.dynamic_power!)
  takes them; the workload's current ones are
  [`activity_values`](@ref CalvanaEngine.Workload.activity_values)`(wl)`.
- **The second form** takes `p_dynamic`, the power of each dynamic *Channel*, in W, as
  `dynamic_power!` returns it, and `V` for the static power.
- **`F` and `V`** are each one number, for every domain, or a vector by name, as
  [`align`](@ref CalvanaEngine.Compile.Catalog.align)`(catalog, ClockDomain, (CLK=2e9,))` or
  `align(catalog, VoltageDomain, …)` returns it for the chip.

The result is a `NamedTuple`:

- **`status`**: `:converged`, where the largest change of any *Tile* in a pass fell below
  `tol` K; `:runaway`, where a temperature or a static power became infinite, a chip that
  heats without end at this power; `:oscillating` or `:max_iterations`, where `maxiter`
  passes ended with the temperatures still moving, the last two passes in opposite
  directions or not. Neither of the last two says whether a steady state exists.
- **`T`**: every *Tile*'s temperature, the states by *Tile* number then `T_boundary`, as a
  simulation takes it. **Only a `:converged` `T` is a steady state**; otherwise it holds the
  last pass's temperatures, where a runaway was heading.
- **`static`**: the static power of each static *Channel* at `T`, in W, a vector the result
  owns. `sum(result.static)` is the chip's.
- **`iterations`**: the passes run.

The iteration starts from the steady state of the dynamic power alone and, where a static
power never falls as its *Tile* warms, climbs from there to the coolest steady state, the
one a chip warming up reaches. Each pass costs one evaluation of the static power and one
solve, with the factorization of the thermal model made once per call. `relaxation`, in
`(0, 1]`, moves the temperatures that share of each pass's change, for a static power that
falls as its *Tile* warms and makes the passes overshoot.

Note that near a runaway the passes' changes shrink slowly, and the error left at
`:converged` can then be many times `tol`.

!!! note "The call uses `chip_power`'s voltage and buffers"
    It gives `chip_power` the voltages `V`, as
    [`static_voltage!`](@ref CalvanaEngine.Power.static_voltage!) does, and overwrites the
    power its evaluations return, as a simulation does at each call.

# Errors

- Throws `ArgumentError` where `thermal` and `chip_power` were built for different chips,
  where the chip has no *Boundary Tile*, and where `F` or `V` is a plain vector, or a vector
  `align` returned for another chip or another kind of name.
- Throws `DomainError` where a value in `F` or `V` is not finite and 0 or more, where `tol`
  is not above 0, where `maxiter` is below 1, and where `relaxation` is outside `(0, 1]`.
- Throws `DimensionMismatch` where `p_dynamic` does not hold one power per dynamic *Channel*,
  or `T_boundary`, as a vector, one temperature per *Boundary Tile*.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity

julia> using CalvanaEngine.Thermal: build_thermal, steady_state

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
         activities: [COMPUTE]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       clock_domains: {CLK: {nominal: 2.0e9, matching: "**"}}
       tree:
         - {block: CORE, voltage_domain: VDD, power_model: default, activity: COMPUTE}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10], subdivision: grid_2x2}]
       \"\"\");

julia> (; chip, catalog) = compile_chip(description, floorplan);

julia> chip_power = build_power(chip, align_power_models(catalog, power_model_library()));

julia> thermal = build_thermal(chip);

julia> busy = ([CMOSActivity(1e-9, 0.0, 0.0)],);   # the one dynamic Channel, CORE's

julia> r = steady_state(thermal, chip_power, 2e9, 0.8, busy, 318.15);

julia> r.status, round(maximum(r.T); digits=2), round(sum(r.static); digits=2)
(:converged, 318.25, 3.22)

julia> steady_state(thermal, chip_power, 2e9, 1.6, busy, 318.15).status   # leakage outruns cooling
:runaway
```
"""
function steady_state(
    thermal::ChipThermal,
    chip_power::ChipPower,
    F,
    V,
    values::Tuple,
    T_boundary;
    tol::Real=_STEADY_TOL,
    maxiter::Integer=_STEADY_MAXITER,
    relaxation::Real=1.0,
)
    chip = _same_chip(thermal, chip_power)
    _check_iteration(tol, maxiter, relaxation)
    F_codes = _chip_domain_values(chip, ClockDomain, F, "F")
    V_codes = _chip_domain_values(chip, VoltageDomain, V, "V")
    p_dynamic = copy(dynamic_power!(chip_power, V_codes, F_codes, values))
    return _steady_state(
        thermal, chip_power, p_dynamic, V_codes, T_boundary, tol, maxiter, relaxation
    )
end

function steady_state(
    thermal::ChipThermal,
    chip_power::ChipPower,
    p_dynamic::AbstractVector{<:Real},
    V,
    T_boundary;
    tol::Real=_STEADY_TOL,
    maxiter::Integer=_STEADY_MAXITER,
    relaxation::Real=1.0,
)
    chip = _same_chip(thermal, chip_power)
    _check_iteration(tol, maxiter, relaxation)
    V_codes = _chip_domain_values(chip, VoltageDomain, V, "V")
    return _steady_state(
        thermal, chip_power, p_dynamic, V_codes, T_boundary, tol, maxiter, relaxation
    )
end

"""
    _same_chip(thermal::ChipThermal, chip_power::ChipPower) -> CompiledChip

Return the chip both were built for; throw `ArgumentError` where they were built for two.
"""
function _same_chip(thermal::ChipThermal, chip_power::ChipPower)
    thermal.chip === chip_power.chip || throw(
        ArgumentError(
            "`thermal` and `chip_power` were built for different chips; build both from the " *
            "same `CompiledChip`",
        ),
    )
    return thermal.chip
end

"""
    _chip_domain_values(chip::CompiledChip, T, given, argument::String) -> Vector{Float64}

Return the values of `chip`'s domains of kind `T`, by code, from `given`: one number for
every domain, or the vector `align` returned for this chip and kind, `NaN` where it holds
`nothing`, a domain no *Tile* has. Throw `ArgumentError` for any other `given`, and
`DomainError` for a value not finite and 0 or more, `argument` naming it in the messages.
"""
function _chip_domain_values(chip::CompiledChip, ::Type{T}, given::Real, argument) where {T}
    _check_domain_value(given, argument, nothing)
    return fill(Float64(given), length(nominal(chip, T)))
end
function _chip_domain_values(
    chip::CompiledChip, ::Type{T}, given::Aligned{T}, argument
) where {T}
    given.chip === chip || throw(
        ArgumentError(
            "`$(argument)` was aligned for another chip; align it with the catalog compiled " *
            "with this one: `align(catalog, $(nameof(T)), values)`",
        ),
    )
    for (code, value) in enumerate(given)
        isnothing(value) || _check_domain_value(value, argument, code)
    end
    return Float64[something(value, NaN) for value in given]
end
function _chip_domain_values(::CompiledChip, ::Type{T}, ::Aligned{S}, argument) where {T,S}
    return throw(
        ArgumentError(
            "`$(argument)` was aligned for the $(nameof(S)) names; it takes the " *
            "$(nameof(T)) names, `align(catalog, $(nameof(T)), values)`",
        ),
    )
end
function _chip_domain_values(::CompiledChip, ::Type{T}, given, argument) where {T}
    # A vector by code passes in the wrong order where its caller wrote the domains as the
    # chip declares them, not sorted, as codes number them.
    return throw(
        ArgumentError(
            "`$(argument)` takes one number, or the values by name as " *
            "`align(catalog, $(nameof(T)), values)` puts them in the chip's order; got a " *
            "$(nameof(typeof(given)))",
        ),
    )
end

"""
    _check_domain_value(value, argument::String, code) -> Nothing

Throw `DomainError` where `value` is not finite and 0 or more, naming `argument` and, where
`code` is not `nothing`, the domain's code.
"""
function _check_domain_value(value, argument, code)
    which = isnothing(code) ? "" : " for domain $(code)"
    isfinite(value) && value >= 0 ||
        throw(DomainError(value, "`$(argument)`$(which) must be finite and not negative"))
    return nothing
end

"""
    _steady_state(thermal, chip_power, p_dynamic, V, T_boundary, tol, maxiter, relaxation)
        -> @NamedTuple{T, static, status, iterations}

Run [`steady_state`](@ref)'s iteration, `V` by code, after checking the lengths and the
*Boundary Tiles*; the keywords are checked by the caller.
"""
function _steady_state(
    thermal::ChipThermal,
    chip_power::ChipPower,
    p_dynamic::AbstractVector{<:Real},
    V::Vector{Float64},
    T_boundary,
    tol::Real,
    maxiter::Integer,
    relaxation::Real,
)
    n, N = size(thermal.B_power)
    N > n || throw(
        ArgumentError(
            "the chip has no Boundary Tile: its heat has nowhere to go, so its temperatures " *
            "have no steady state",
        ),
    )
    channels = size(dynamic_map(chip_power), 2)
    length(p_dynamic) == channels || throw(
        DimensionMismatch(
            "`p_dynamic` holds $(length(p_dynamic)) powers; the chip has $(channels) " *
            "dynamic Channels, one power each",
        ),
    )
    T_b = _boundary_temperatures(T_boundary, N - n)

    (; Γ, ΘB) = _symmetric_parts(thermal)
    L = _Cholesky(sparse(Γ))
    heat_power = ΘB[:, 1:N]
    # The heat the dynamic power and the Boundary Tiles bring each state, held every pass.
    held = heat_power * (dynamic_map(chip_power) * p_dynamic) + ΘB[:, (N + 1):end] * T_b
    heat_static = heat_power * static_map(chip_power)

    static_voltage!(chip_power, V)
    T = [zeros(n); T_b]
    x = view(T, 1:n)
    x_next, rhs, step, last_step = zeros(n), copy(held), zeros(n), zeros(n)
    _solve!(x, L, rhs)                    # the start: the dynamic power alone

    status, iterations = :max_iterations, 0
    while iterations < maxiter
        s = static_power!(chip_power, T)
        if any(isinf, s)
            status = :runaway
            break
        end
        mul!(copyto!(rhs, held), heat_static, s, true, true)
        _solve!(x_next, L, rhs)
        iterations += 1
        if !all(isfinite, x_next)
            status = :runaway
            break
        end
        copyto!(last_step, step)
        @. step = relaxation * (x_next - x)
        x .+= step
        if maximum(abs, step) < tol
            status = :converged
            break
        end
    end
    # At the cap, two passes moving the temperatures in opposite directions are an
    # oscillation; one pass alone says nothing of a direction.
    if status === :max_iterations && iterations >= 2 && _inner(step, last_step) < 0
        status = :oscillating
    end
    static = copy(static_power!(chip_power, T))
    return (; T, static, status, iterations)
end

"""
    _check_iteration(tol, maxiter, relaxation) -> Nothing

Throw `DomainError` where `tol` is not above 0, `maxiter` is below 1, or `relaxation` is
outside `(0, 1]`; a `NaN` fails each comparison, and is refused too.
"""
function _check_iteration(tol, maxiter, relaxation)
    tol > 0 || throw(DomainError(tol, "`tol` must be above 0, in K"))
    maxiter >= 1 || throw(DomainError(maxiter, "`maxiter` must be 1 or more"))
    0 < relaxation <= 1 || throw(DomainError(relaxation, "`relaxation` must be in (0, 1]"))
    return nothing
end

"""
    _boundary_temperatures(T_boundary, count::Int) -> Vector{Float64}

Return `count` *Boundary Tile* temperatures from one number or a vector; throw
`DimensionMismatch` where a vector does not hold `count`.
"""
_boundary_temperatures(T_boundary::Real, count::Int) = fill(Float64(T_boundary), count)
function _boundary_temperatures(T_boundary::AbstractVector{<:Real}, count::Int)
    length(T_boundary) == count || throw(
        DimensionMismatch(
            "`T_boundary` holds $(length(T_boundary)) temperatures; the chip has $(count) " *
            "Boundary Tiles, one temperature each",
        ),
    )
    return Vector{Float64}(T_boundary)
end

"""
    _inner(a, b) -> Float64

Return the sum of `a[i] * b[i]`, allocating nothing.
"""
function _inner(a, b)
    total = 0.0
    for i in eachindex(a, b)
        total += a[i] * b[i]
    end
    return total
end

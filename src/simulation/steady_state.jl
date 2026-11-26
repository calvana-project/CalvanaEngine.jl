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
    steady_state(thermal::ChipThermal, chip_power::ChipPower, F, V, values::Tuple,
                 T_boundary; tol=1e-6, maxiter=1000, relaxation=1.0)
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
  `tol` K; `:runaway`, where a static power became infinite or the temperatures it caused
  overflowed, a chip that heats without end at this power; `:oscillating` or
  `:max_iterations`, where `maxiter` passes ended with the temperatures still moving,
  `:oscillating` where the last two passes' changes, taken over every state, point in
  opposite directions (their inner product is negative). Neither of the last two says
  whether a steady state exists.
- **`T`**: every *Tile*'s temperature, the states by *Tile* number then `T_boundary`, as a
  simulation takes it. **Only a `:converged` `T` is a steady state**; otherwise it holds the
  last pass's temperatures, where a runaway was heading.
- **`static`**: the static power of each static *Channel* at `T`, in W, a vector the result
  owns. `sum(result.static)` is the chip's.
- **`iterations`**: the passes run.

The iteration starts from the steady state of the dynamic power alone and, where a static
power is never negative and never falls as its *Tile* warms, climbs from there to the
coolest steady state, the one a chip warming up reaches. Each pass costs one evaluation of
the static power and one solve, with the factorization of the thermal model made once per
call. `relaxation`, in `(0, 1]`, moves the temperatures that share of each pass's change,
for a static power that falls as its *Tile* warms and makes the passes overshoot.

Note that near a runaway the passes' changes shrink slowly, and the error left at
`:converged` can then be many times `tol`.

!!! note "`chip_power` is left at the voltages `V`"
    The call gives each static model the voltages `V`, as
    [`static_voltage!`](@ref CalvanaEngine.Power.static_voltage!) does, and overwrites the
    buffers `dynamic_power!` and
    [`static_power!`](@ref CalvanaEngine.Power.static_power!) return. Afterwards,
    `static_power!(chip_power, T)` computes at `V`, not at the voltages given before, until
    `static_voltage!` is called again, and a vector either function returned before the
    call holds this call's values. A [`simulate!`](@ref) that follows is unaffected: it
    gives the voltages again at its start. A call refused by its arguments changes nothing;
    one refused for its dynamic power has written that power's buffer.

# Errors

- Throws `ArgumentError` where `thermal` and `chip_power` were built for different chips,
  where the chip has no *Boundary Tile*, where `F` or `V` is a plain vector, or a vector
  `align` returned for another chip or another kind of name, and where a vector of `values`
  holds another type than its model reads.
- Throws `DomainError` where a value in `F`, `V` or `p_dynamic` is not finite and 0 or more,
  where a temperature in `T_boundary` is not finite and above 0 K, where `tol` is not above
  0, `maxiter` below 1 or `relaxation` outside `(0, 1]`, and where a model returns a power
  that is `NaN`, the message naming its *Channel*.
- Throws `DimensionMismatch` where `p_dynamic` does not hold one power per dynamic
  *Channel*, `T_boundary`, as a vector, one temperature per *Boundary Tile*, or `values` one
  vector per model, each as long as the model's dynamic *Channels*.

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

julia> steady_state(thermal, chip_power, 2e9, 1.6, busy, 318.15).status  # heats without end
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
    T_b = _boundary_temperatures(thermal, T_boundary)
    _check_activity_values(chip_power, values)
    # Every argument is checked above: nothing is written into `chip_power` before.
    p_dynamic = dynamic_power!(chip_power, V_codes, F_codes, values)
    _check_power(p_dynamic, "dynamic", "from its Activity values at the `F` and `V` given")
    return _steady_state(
        thermal, chip_power, p_dynamic, V_codes, T_b, tol, maxiter, relaxation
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
    T_b = _boundary_temperatures(thermal, T_boundary)
    channels = size(dynamic_map(chip_power), 2)
    length(p_dynamic) == channels || throw(
        DimensionMismatch(
            "`p_dynamic` holds $(length(p_dynamic)) powers; the chip has $(channels) " *
            "dynamic Channels, one power each",
        ),
    )
    for (k, power) in enumerate(p_dynamic)
        isfinite(power) && power >= 0 || throw(
            DomainError(
                power,
                "`p_dynamic` for dynamic Channel $(k) must be finite and not negative",
            ),
        )
    end
    return _steady_state(
        thermal, chip_power, p_dynamic, V_codes, T_b, tol, maxiter, relaxation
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
    _steady_state(thermal, chip_power, p_dynamic, V, T_b, tol, maxiter, relaxation)
        -> @NamedTuple{T, static, status, iterations}

Run [`steady_state`](@ref)'s iteration on arguments already checked, `V` by code and `T_b`
one temperature per *Boundary Tile*.
"""
function _steady_state(
    thermal::ChipThermal,
    chip_power::ChipPower,
    p_dynamic::AbstractVector{<:Real},
    V::Vector{Float64},
    T_b::Vector{Float64},
    tol::Real,
    maxiter::Integer,
    relaxation::Real,
)
    n, N = size(thermal.B_power)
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
        _check_power(s, "static", "at its Tile's temperature", chip_power, T)
        if any(isinf, s)
            status = :runaway
            break
        end
        mul!(copyto!(rhs, held), heat_static, s, true, true)
        _solve!(x_next, L, rhs)
        iterations += 1
        # Every power is finite here, so temperatures that are not come from an overflow.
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
    if status === :max_iterations && iterations >= 2 && dot(step, last_step) < 0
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
    _boundary_temperatures(thermal::ChipThermal, T_boundary) -> Vector{Float64}

Return one temperature per *Boundary Tile* of `thermal` from `T_boundary`, one number or
a vector. Throw `ArgumentError` where the chip has no *Boundary Tile*, `DimensionMismatch`
where a vector does not hold one per *Boundary Tile*, and `DomainError` for a temperature
not finite and above 0 K.
"""
function _boundary_temperatures(thermal::ChipThermal, T_boundary)
    n, N = size(thermal.B_power)
    N > n || throw(
        ArgumentError(
            "the chip has no Boundary Tile: its heat has nowhere to go, so its temperatures " *
            "have no steady state",
        ),
    )
    T_b = _boundary_vector(T_boundary, N - n)
    for t in T_b
        isfinite(t) && t > 0 ||
            throw(DomainError(t, "`T_boundary` must be finite and above 0 K, in K"))
    end
    return T_b
end

"""
    _boundary_vector(T_boundary, count::Int) -> Vector{Float64}

Return `count` temperatures from one number or a vector; throw `DimensionMismatch` where a
vector does not hold `count`.
"""
_boundary_vector(T_boundary::Real, count::Int) = fill(Float64(T_boundary), count)
function _boundary_vector(T_boundary::AbstractVector{<:Real}, count::Int)
    length(T_boundary) == count || throw(
        DimensionMismatch(
            "`T_boundary` holds $(length(T_boundary)) temperatures; the chip has $(count) " *
            "Boundary Tiles, one temperature each",
        ),
    )
    return Vector{Float64}(T_boundary)
end

"""
    _check_activity_values(chip_power::ChipPower, values::Tuple) -> Nothing

Throw `DimensionMismatch` where `values` does not hold one vector per model of
`chip_power`, each as long as the model's dynamic *Channels*, and `ArgumentError` where a
vector's elements are not of the type the model reads.
"""
function _check_activity_values(chip_power::ChipPower, values::Tuple)
    power_models = models(chip_power)
    length(values) == length(power_models) || throw(
        DimensionMismatch(
            "`values` holds $(length(values)) vectors of Activity values; the chip's power " *
            "has $(length(power_models)) models, and takes one vector for each",
        ),
    )
    owner = dynamic_channels(chip_power).model
    for (j, (model, given)) in enumerate(zip(power_models, values))
        expected = activity_type(model.dynamic)
        given isa AbstractVector{<:expected} || throw(
            ArgumentError(
                "`values` for model $(j) must be a vector of $(nameof(expected)); got a " *
                "$(nameof(typeof(given)))",
            ),
        )
        channels = count(==(j), owner)
        length(given) == channels || throw(
            DimensionMismatch(
                "`values` holds $(length(given)) Activity values for model $(j); it has " *
                "$(channels) dynamic Channels, one value each",
            ),
        )
    end
    return nothing
end

"""
    _check_power(power, family::String, origin::String[, chip_power, T]) -> Nothing

Throw `DomainError` where a *Channel*'s power in `power` is `NaN`, naming the *Channel* of
`family`, `"dynamic"` or `"static"`, and `origin`; given `chip_power` and `T`, every
*Tile*'s temperature, the message also gives the static *Channel*'s *Tile* temperature.
"""
function _check_power(power, family, origin, chip_power=nothing, T=nothing)
    k = findfirst(isnan, power)
    isnothing(k) && return nothing
    at = isnothing(T) ? "" : " ($(T[_static_tile(chip_power, k)]) K)"
    return throw(
        DomainError(
            power[k],
            "$(family) Channel $(k)'s power is NaN, $(origin)$(at): its model returned " *
            "no number",
        ),
    )
end

"""
    _static_tile(chip_power::ChipPower, k::Int) -> Int

Return the *Tile* static *Channel* `k` of `chip_power` reads its temperature from.
"""
function _static_tile(chip_power::ChipPower, k::Int)
    map = static_map(chip_power)
    return rowvals(map)[first(nzrange(map, k))]
end

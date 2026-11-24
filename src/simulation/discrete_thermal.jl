# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    DiscreteThermal

A chip's thermal model stepped at a fixed `dt` by a *Discretization*, with its power inputs
taken per *Channel*: what [`discretize`](@ref) returns, and what every simulation of the
chip at that `dt` reads. It holds no temperature and no buffer, so several simulations may
share one. A caller reads its fields `method`, the [`AbstractDiscretization`](@ref) it was
built with (the one [`AutoDiscretization`](@ref) picked, where it was given that), `dt`, in
s, and `fingerprint`, a SHA-256 in hexadecimal of what was discretized: the continuous
model, the power maps, `dt` and the method.
"""
struct DiscreteThermal{D<:AbstractDiscretization,TR,TD,TS,TB,TL}
    "The discretization it was built with."
    method::D
    "The step, in s."
    dt::Float64
    "The step's matrix on the states."
    R::TR
    "The step's matrix on the dynamic *Channels*' power."
    G_dynamic::TD
    "The step's matrix on the static *Channels*' power."
    G_static::TS
    "The step's matrix on the *Boundary Tiles*' temperatures."
    G_boundary::TB
    "The factor of the step's left-hand side, or a marker that the step is explicit."
    L::TL
    "A SHA-256, in hexadecimal, of what was discretized."
    fingerprint::String
    "The `CompiledChip` the model was built for, compared by identity; it carries no data."
    chip::CompiledChip
end

function Base.show(io::IO, discrete::DiscreteThermal)
    n = size(discrete.R, 1)
    print(io, "DiscreteThermal: ", n, " state", n == 1 ? "" : "s", ", dt = ", discrete.dt)
    print(io, " s, ", discrete.method)
    return nothing
end

"""
    discretize(thermal::ChipThermal, chip_power::ChipPower, dt::Real;
               method::AbstractDiscretization=AutoDiscretization()) -> DiscreteThermal

Return `thermal` stepped at `dt`, in s, by `method`, with its power inputs taken per
*Channel* of `chip_power`, so that a step reads the power the step functions of `chip_power`
return. Heavy, done once per `dt`: by [`ZeroOrderHold`](@ref), a dense eigendecomposition; by
the others, at most a sparse Cholesky factorization. The concrete type of the result depends
on `method` and on how full each matrix is (see [`DENSE_FILL`](@ref)), so a caller holding
one in a field types the field by a parameter.

Warns:

- where `method` is a [`ZeroOrderHold`](@ref) on more than $(DENSE_STATES) states, naming the
  memory its matrices take;
- where a [`ForwardEuler`](@ref) step may be unstable, or a [`CrankNicolson`](@ref) step's
  fastest modes may oscillate: where `dt` passes `2 / ρ̂`, `ρ̂` a bound on the model's
  fastest rate, never below it. Each step multiplies a mode of rate `λ` by `1 − λ dt`
  (forward Euler), which falls below −1 past `dt = 2 / λ`, and by
  `(1 − λ dt / 2) / (1 + λ dt / 2)` (Crank–Nicolson), which turns negative there.

# Errors

- `ArgumentError` where `thermal` and `chip_power` were built for different chips;
- `DomainError` where `dt` is not finite or not above zero.

# Examples
```jldoctest
julia> using CalvanaEngine.Simulation:
           AbstractDiscretization, AutoDiscretization, CrankNicolson, ZeroOrderHold,
           discretize

julia> using CalvanaEngine.Catalog: align_power_models

julia> description = parse_config(\"\"\"
       vocabulary: {voltage_domains: [VDD], clock_domains: [CLK], power_models: [default], activities: [COMPUTE]}
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       voltage_domains: {VDD: "**"}
       clock_domains: {CLK: "**"}
       power_models: {default: "**"}
       tree: [{block: CORE, activity: COMPUTE}]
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

julia> discretize(build_thermal(chip), chip_power, 1e-4)
DiscreteThermal: 4 states, dt = 0.0001 s, ZeroOrderHold(mask=true, rtol=1.0e-7, atol=1.0e-9)

julia> thermal = build_thermal(chip);

julia> discretize(thermal, chip_power, 1e-4; method=CrankNicolson())
DiscreteThermal: 4 states, dt = 0.0001 s, CrankNicolson()

julia> sparse_only = AutoDiscretization(; dense_states=0);   # the default on a large chip

julia> [discretize(thermal, chip_power, dt; method=sparse_only).method for dt in (1e-7, 1e-4, 1.0)]
3-element Vector{AbstractDiscretization}:
 ForwardEuler()
 CrankNicolson()
 BackwardEuler()
```
"""
function discretize(
    thermal::ChipThermal,
    chip_power::ChipPower,
    dt::Real;
    method::AbstractDiscretization=AutoDiscretization(),
)
    thermal.chip === chip_power.chip || throw(
        ArgumentError(
            "`thermal` and `chip_power` were built for different chips; build both from the " *
            "same `CompiledChip`",
        ),
    )
    # Checked after the conversion, which may turn a finite value into Inf or 0.0.
    dt = Float64(dt)
    isfinite(dt) && dt > 0 ||
        throw(DomainError(dt, "`dt` must be a finite step above zero, in s"))
    chosen = _chosen(method, thermal, dt)
    _warn(chosen, thermal, dt)
    (; R, G, L) = _step_matrices(chosen, thermal, dt)
    N = size(thermal.B_power, 2)
    G_power, G_boundary = G[:, 1:N], G[:, (N + 1):end]
    D, S = dynamic_map(chip_power), static_map(chip_power)
    return DiscreteThermal(
        chosen,
        dt,
        _stored(R),
        _stored(G_power * D),
        _stored(G_power * S),
        _stored(G_boundary),
        L,
        _fingerprint(thermal, D, S, dt, chosen),
        thermal.chip,
    )
end

"""
    _warn(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64) -> Nothing

Warn where `method` at `dt` is costly or may misbehave on `thermal`, as
[`discretize`](@ref) says.
"""
_warn(::AbstractDiscretization, ::ChipThermal, ::Float64) = nothing

function _warn(::ZeroOrderHold, thermal::ChipThermal, ::Float64)
    n = size(thermal.A, 1)
    n > DENSE_STATES || return nothing
    @warn "A ZeroOrderHold of $n states builds dense matrices of $(round(8n^2 / 1e6; digits=1)) " *
        "MB each, by a dense eigendecomposition whose time grows as the cube of the states; " *
        "a sparse method, such as CrankNicolson(), builds in milliseconds"
    return nothing
end

function _warn(method::Union{ForwardEuler,CrankNicolson}, thermal::ChipThermal, dt::Float64)
    bound = 2 / _gershgorin(thermal)
    dt > bound || return nothing
    hazard =
        method isa ForwardEuler ? "grow instead of decaying" : "oscillate as they decay"
    @warn "dt = $dt s exceeds 2/ρ̂ = $bound s, ρ̂ a bound on the model's fastest rate: the " *
        "$(nameof(typeof(method))) step's fastest modes may $hazard; BackwardEuler() does neither"
    return nothing
end

"""
    _fingerprint(thermal::ChipThermal, D, S, dt::Float64, method) -> String

Return a SHA-256, in hexadecimal, of what [`discretize`](@ref) discretized: `thermal`'s
matrices and capacities, the power maps `D` and `S`, `dt` and `method`.
"""
function _fingerprint(thermal::ChipThermal, D, S, dt::Float64, method)
    context = SHA.SHA2_256_CTX()
    for M in (thermal.A, thermal.B_power, thermal.B_boundary, D, S)
        for part in (M.colptr, rowvals(M), nonzeros(M))
            SHA.update!(context, reinterpret(UInt8, part))
        end
    end
    SHA.update!(context, reinterpret(UInt8, thermal.capacity))
    SHA.update!(context, reinterpret(UInt8, [dt]))
    # The method by its name and its fields' values, never by how it prints, which depends on
    # what the caller imported.
    SHA.update!(context, codeunits(String(nameof(typeof(method)))))
    for field in fieldnames(typeof(method))
        SHA.update!(context, reinterpret(UInt8, [Float64(getfield(method, field))]))
    end
    return bytes2hex(SHA.digest!(context))
end

"""
    _held_input!(u, discrete::DiscreteThermal, p, T_boundary) -> u

Write into `u` the part of a step's input that holds while the dynamic power does: the
dynamic *Channels*' power `p` and the *Boundary Tiles*' temperatures, through their matrices.
Allocates nothing.
"""
function _held_input!(u, discrete::DiscreteThermal, p, T_boundary)
    mul!(u, discrete.G_dynamic, p)
    mul!(u, discrete.G_boundary, T_boundary, true, true)
    return u
end

"""
    _advance!(x_next, discrete::DiscreteThermal, x, u, s, w) -> x_next

Write into `x_next` the states one step after `x`, under the held input `u` (see
[`_held_input!`](@ref)) and the static *Channels*' power `s`. `w` is a work vector of the
states' length, overwritten; `x_next`, `x` and `w` are distinct. Allocates nothing.
"""
function _advance!(x_next, discrete::DiscreteThermal, x, u, s, w)
    mul!(w, discrete.R, x)
    w .+= u
    mul!(w, discrete.G_static, s, true, true)
    return _solve!(x_next, discrete.L, w)
end

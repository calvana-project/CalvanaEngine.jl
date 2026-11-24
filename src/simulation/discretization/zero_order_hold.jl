# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ZeroOrderHold(; mask=false, rtol=1e-7, atol=1e-9)

The exact *Discretization* of a model whose inputs are held through each step:
`x₊ = exp(A dt) x + ∫₀^dt exp(A τ) dτ B u`, which multiplies a mode of rate `λ` by
`exp(−λ dt)`, as the continuous model does. No error for a power held through the step;
dense matrices, `n²` memory for `n` states, and a build of one dense eigendecomposition,
`n³` time: about half a second at a thousand states, and some twenty seconds at four
thousand.

With **`mask`**, the step's matrices on the states and on the power lose their smallest
entries between *Tiles* that touch through no conductance, for a cheaper step: each is then
stored sparse, unless it stays fuller than [`DENSE_FILL`](@ref). An entry between two *Tiles*
that touch, and a diagonal entry, are always kept.

- **On the states**, the entries `(i, j)` and `(j, i)` are dropped together, where their
  geometric mean is below `max(rtol · d, atol)`, `d` the largest diagonal entry; each is
  added to its own row's diagonal. A uniform temperature with no power then stays uniform,
  and a step moves heat between *Tiles* without creating or destroying any.
- **On the power**, in the column of each state *Tile*'s power, an entry is dropped where
  the heat it carries, the entry times its state's capacity, is below `rtol` times the
  column's largest; that heat is added to the *Tile*'s own entry, so the power puts the
  same heat into the chip.

Note that a masked step keeps the steady state at a constant power only to within what it
drops, the more at shorter steps: on a die over a copper sink 5 mm thick, at a rise of
163 K, by about 0.06 K at `dt = 1e-5`, 0.002 to 0.014 K at `1e-4`, and 0.002 K or less at
`1e-3`.

[`discretize`](@ref) warns past $(DENSE_STATES) states, the size
[`AutoDiscretization`](@ref) leaves it at.

# Errors

Throws `DomainError` where `rtol` or `atol` is negative or not finite.
"""
Base.@kwdef struct ZeroOrderHold <: AbstractDiscretization
    "Whether the step's smallest entries are dropped, the heat they carry kept."
    mask::Bool = false
    """
    The share below which an entry may be dropped: of the largest diagonal entry on the
    states, of the largest heat in its column on the power.
    """
    rtol::Float64 = 1e-7
    "The value below which an entry on the states may be dropped."
    atol::Float64 = 1e-9

    # Validates: a tolerance is a finite number, not below zero.
    function ZeroOrderHold(mask, rtol, atol)
        _check_tolerance(rtol, "rtol")
        _check_tolerance(atol, "atol")
        return new(mask, rtol, atol)
    end
end

"""
    _check_tolerance(value::Real, name::String) -> Nothing

Throw `DomainError` where the tolerance `value`, the field `name`, is negative or not
finite.
"""
function _check_tolerance(value::Real, name::String)
    isfinite(value) && value >= 0 ||
        throw(DomainError(value, "`$name` must be finite and not negative"))
    return nothing
end

function _step_matrices(method::ZeroOrderHold, thermal::ChipThermal, dt::Float64)
    (; A, B_power, B_boundary, capacity) = thermal
    # A = −Θ⁻¹Γ is similar to the symmetric S = −Θ^-½ Γ Θ^-½ = Θ^½ A Θ^-½. With S = Q Λ Qᵀ,
    # exp(A dt) = Θ^-½ Q e^{Λ dt} Qᵀ Θ^½, and its integral the same with φ(λ) = (e^{λ dt} − 1)/λ
    # in place of e^{λ dt}: one symmetric eigendecomposition, several times faster than the
    # exponential of the augmented matrix and the same to rounding.
    r = sqrt.(capacity)
    S = Matrix(A) .* r ./ transpose(r)
    # S is symmetric up to rounding; the mean of the two triangles makes it exact, as the
    # implicit methods make Γ.
    λ, Q = eigen(Symmetric((S + transpose(S)) / 2))
    scaled(f) = (Q * Diagonal(f.(λ)) * transpose(Q)) ./ r .* transpose(r)
    Ad = scaled(l -> exp(l * dt))
    Φ = scaled(l -> iszero(l) ? dt : expm1(l * dt) / l)
    G = Φ * [B_power B_boundary]
    method.mask || return (; R=Ad, G, L=_NoSolve())
    return (;
        R=_masked_states(Ad, A, method),
        G=_masked_power(G, A, capacity, method),
        L=_NoSolve(),
    )
end

"""
    _masked_states(Ad::Matrix, A::SparseMatrixCSC, method::ZeroOrderHold) -> SparseMatrixCSC

Return `Ad` without the pairs of entries `method` drops, each entry added to its own row's
diagonal.
"""
function _masked_states(Ad::Matrix, A::SparseMatrixCSC, method::ZeroOrderHold)
    n = size(Ad, 1)
    tol = max(method.rtol * maximum(Ad[i, i] for i in 1:n), method.atol)
    R = copy(Ad)
    # The two entries of a pair are dropped together, because they carry one exchange of
    # heat: C_i Ad[i,j] = C_j Ad[j,i]. They differ in size by C_j / C_i, so tested alone
    # one may be dropped and the other kept; every step would then create or destroy heat
    # between the two Tiles, and the slowest modes would build that into a shifted steady
    # state.
    for j in 1:n, i in (j + 1):n
        iszero(A[i, j]) && iszero(A[j, i]) || continue
        sqrt(abs(Ad[i, j] * Ad[j, i])) < tol || continue
        R[i, i] += R[i, j]
        R[j, j] += R[j, i]
        R[i, j] = R[j, i] = 0.0
    end
    return sparse(R)
end

"""
    _masked_power(G::Matrix, A::SparseMatrixCSC, capacity::Vector{Float64},
                  method::ZeroOrderHold) -> SparseMatrixCSC

Return `G`, the step's matrix on the power on every *Tile* then on the *Boundary Tiles*'
temperatures, without the entries `method` drops from the columns of the state *Tiles*'
power, the heat each dropped entry carried added to its column's own *Tile*.
"""
function _masked_power(
    G::Matrix, A::SparseMatrixCSC, capacity::Vector{Float64}, method::ZeroOrderHold
)
    M = copy(G)
    # Column t is the temperature rise one watt on Tile t gives each state over a step, so
    # Σᵢ Cᵢ M[i, t] is the heat that watt leaves in the chip. The columns past the states
    # are the Boundary Tiles' power, which raises no temperature, then the boundaries' own
    # temperatures, which are held through a run and cost nothing a step.
    for t in axes(A, 1)
        column = view(M, :, t)
        # An entry is judged by the heat it carries, not by its temperature: a sink Tile's
        # entry is small in kelvin but, through its large capacity, may carry much heat.
        # One rtol serves both masks; atol is not used here, since it is in the states'
        # units, K per K, while a power entry, in K per W, is judged by its heat, in J per W,
        # against its own column's largest.
        tol = method.rtol * maximum(capacity[i] * abs(column[i]) for i in eachindex(column))
        dropped = 0.0
        for i in eachindex(column)
            heat = capacity[i] * column[i]
            (i == t || !iszero(A[i, t]) || abs(heat) >= tol) && continue
            dropped += heat
            column[i] = 0.0
        end
        # The dropped heat goes to Tile t's own entry: the far Tiles it was bound for lie in
        # t's layer, and from t it reaches them a step later. Spread over the entries kept
        # in proportion to their heat, measured, it went mostly to the entry carrying the
        # most, often a sink Tile a layer away, and erred 1 to 10^8 times more.
        column[t] += dropped / capacity[t]
    end
    return sparse(M)
end

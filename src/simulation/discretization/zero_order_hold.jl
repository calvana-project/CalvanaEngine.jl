# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ZeroOrderHold(; mask=false, rtol=1e-7, atol=1e-9)

The exact *Discretization* of a model whose inputs are held through each step:
`x₊ = exp(A dt) x + ∫₀^dt exp(A τ) dτ B u`. No error for a power held through the step; dense
matrices, `n²` memory for `n` states, and a build of one dense eigendecomposition, `n³`
time: about half a second at a thousand states, and some twenty seconds at four thousand.

With **`mask`**, an entry of `exp(A dt)` is dropped where the two *Tiles* touch through no
conductance and the entry is below `max(rtol · d, atol)`, `d` the largest diagonal entry;
what a row drops is added to its diagonal, so that a uniform temperature with no power stays
uniform. The stepping matrix is then stored sparse, for a cheaper step; the input matrices
stay dense. Note that a masked step keeps the steady state at a constant power only to within
what it drops: on a stiff chip of 20 states at `dt = 1e-4`, about 1e-8 K.

[`discretize`](@ref) warns past $(DENSE_STATES) states, the size [`AutoDiscretization`](@ref)
leaves it at.

"""
Base.@kwdef struct ZeroOrderHold <: AbstractDiscretization
    "Whether the stepping matrix's smallest entries are dropped, their weight kept."
    mask::Bool = false
    "The share of the largest diagonal entry below which an entry may be dropped."
    rtol::Float64 = 1e-7
    "The value below which an entry may be dropped, whatever the diagonal."
    atol::Float64 = 1e-9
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
    R = method.mask ? _masked(Ad, A, method) : Ad
    return (; R, G, L=_NoSolve())
end

"""
    _masked(Ad::Matrix, A::SparseMatrixCSC, method::ZeroOrderHold) -> SparseMatrixCSC

Return `Ad` without the entries `method` drops, each row's dropped sum added to its diagonal.
"""
function _masked(Ad::Matrix, A::SparseMatrixCSC, method::ZeroOrderHold)
    n = size(Ad, 1)
    tol = max(method.rtol * maximum(Ad[i, i] for i in 1:n), method.atol)
    rows, columns, values = Int[], Int[], Float64[]
    dropped = zeros(n)
    for j in 1:n, i in 1:n
        v = Ad[i, j]
        if i == j || abs(v) >= tol || !iszero(A[i, j])
            push!(rows, i)
            push!(columns, j)
            push!(values, v)
        else
            dropped[i] += v
        end
    end
    return sparse(rows, columns, values, n, n) + Diagonal(dropped)
end

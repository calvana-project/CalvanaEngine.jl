# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractDiscretization

A *Discretization*, the way a continuous thermal model is turned into steps of a fixed length
`dt`, which [`discretize`](@ref) is given (its example compares them):
[`ZeroOrderHold`](@ref), [`ForwardEuler`](@ref), [`BackwardEuler`](@ref),
[`CrankNicolson`](@ref), or [`AutoDiscretization`](@ref), which picks one of them from the
chip and `dt`.

Every one of them steps the states `x` as

    L x₊ = R x + G u,

with `u` the power on every *Tile* and the temperature of every *Boundary Tile*, held through
the step; the methods differ in `L`, `R` and `G`. Every one keeps the continuous model's steady
state at a constant power, a masked [`ZeroOrderHold`](@ref) only to within what it drops.
How each method treats the model's modes, and why the default picks as it does, is on the
page [Discretizations](@ref).
"""
abstract type AbstractDiscretization end

# A method prints as its constructor call, unqualified and with its keywords named, whatever
# the caller has imported: `ForwardEuler()`, `ZeroOrderHold(mask=true, rtol=1.0e-7, atol=1.0e-9)`.
function Base.show(io::IO, method::AbstractDiscretization)
    T = typeof(method)
    fields = join(("$(f)=$(repr(getfield(method, f)))" for f in fieldnames(T)), ", ")
    print(io, nameof(T), "(", fields, ")")
    return nothing
end

"""
    _NoSolve

The `L` of an explicit step, the identity: nothing to solve.
"""
struct _NoSolve end

"""
    _Cholesky

The `L` of an implicit step, `P' F F' P` with `F` lower triangular: its factor `F`, in CSC,
and its permutation `p`, so that a step's two triangular solves allocate nothing.
"""
struct _Cholesky
    "The lower triangular factor, in CSC."
    factor::SparseMatrixCSC{Float64,Int}
    "The permutation: row `i` of the factored matrix is row `p[i]` of the original."
    p::Vector{Int}
end

"""
    _Cholesky(M::SparseMatrixCSC) -> _Cholesky

Factor the symmetric positive definite `M`, reading its lower triangle.
"""
function _Cholesky(M::SparseMatrixCSC)
    # CHOLMOD's own solves allocate at every call, so its factor is read out once and solved
    # with the two loops of `_solve!`.
    F = cholesky(Symmetric(M, :L))
    return _Cholesky(sparse(F.L), F.p)
end

"""
    _solve!(x, L, y) -> x

Write `L⁻¹ y` into `x`. `y` is overwritten; `x` and `y` are distinct vectors of the states'
length. Allocates nothing.
"""
_solve!(x, ::_NoSolve, y) = copyto!(x, y)

function _solve!(x, L::_Cholesky, y)
    (; factor, p) = L
    rows, values = rowvals(factor), nonzeros(factor)
    # x holds the permuted right-hand side while the two triangular solves run, then y the
    # permuted solution, put back in order into x.
    for i in eachindex(p)
        x[i] = y[p[i]]
    end
    # F w = w, by columns; each column's first stored entry is its diagonal.
    for j in axes(factor, 2)
        range = nzrange(factor, j)
        wj = x[j] / values[first(range)]
        x[j] = wj
        for k in (first(range) + 1):last(range)
            x[rows[k]] -= values[k] * wj
        end
    end
    # F' w = w: column j of F is row j of F'.
    for j in reverse(axes(factor, 2))
        range = nzrange(factor, j)
        s = x[j]
        for k in (first(range) + 1):last(range)
            s -= values[k] * x[rows[k]]
        end
        x[j] = s / values[first(range)]
    end
    for i in eachindex(p)
        y[p[i]] = x[i]
    end
    return copyto!(x, y)
end

"""
    _step_matrices(method::AbstractDiscretization, thermal::ChipThermal, dt::Float64)
        -> @NamedTuple{R, G, L}

Return `method`'s step matrices for `thermal` at `dt`: `R` on the states, `G` on the inputs
(the power on every *Tile*, then the temperature of every *Boundary Tile*), each dense, sparse
or diagonal as built, and `L`, a `_NoSolve` or a `_Cholesky`. [`discretize`](@ref) decides how
each is stored.
"""
function _step_matrices end

"""
    _stored(M::AbstractMatrix) -> AbstractMatrix

Return `M` as a step multiplies it, a copy where its form changes: a sparse matrix of at
most [`DENSE_COLUMNS`](@ref) columns, or holding more than a share [`DENSE_FILL`](@ref) of
nonzero entries, as a dense `Matrix`, and any other as a `Transpose` of a `SparseMatrixCSC`,
read by rows, which reads its input gathered and writes its result in order; a dense or
diagonal one as it is, not copied.
"""
function _stored(M::SparseMatrixCSC)
    size(M, 2) <= DENSE_COLUMNS && return Matrix(M)
    nnz(M) > DENSE_FILL * length(M) && return Matrix(M)
    return transpose(sparse(transpose(M)))
end
_stored(M::AbstractMatrix) = M

"""
    _symmetric_parts(thermal::ChipThermal) -> @NamedTuple{Θ, Γ, ΘB}

Return the diagonal of capacities `Θ`, the states' conductance matrix `Γ = −Θ A`, made exactly
symmetric, and `Θ [B_power B_boundary]`, the inputs as heat: the energy balance
`Θ ẋ = −Γ x + Θ B u`.
"""
function _symmetric_parts(thermal::ChipThermal)
    Θ = Diagonal(thermal.capacity)
    Γ = -(Θ * thermal.A)
    # Θ A is symmetric up to rounding; the mean of the two triangles makes it exact.
    Γ = (Γ + transpose(Γ)) / 2
    ΘB = Θ * [thermal.B_power thermal.B_boundary]
    return (; Θ, Γ, ΘB)
end

"""
    _gershgorin(thermal::ChipThermal) -> Float64

Return a bound on the fastest rate of `thermal`, in 1/s: the largest absolute row sum of `A`,
never below the true fastest rate. One pass over the nonzeros of `A`.
"""
_gershgorin(thermal::ChipThermal) = maximum(sum(abs, thermal.A; dims=2); init=0.0)

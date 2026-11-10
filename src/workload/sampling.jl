# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ShapedGaussian(m, shape, D)

A distribution of values within `m ± D`, gathered around `m` as tightly as `shape` says: a
normal of spread `D σ`, `σ = (1 − s) + 0.01 s` with `s = clamp(shape, 0, 1)`, cut at `±D`.
`rand(rng, d)` draws one value.

- **`shape` 0** spreads values over `m ± D` as a normal of spread `D` cut at `±D`: a value at
  either edge is `exp(-1/2)`, about 0.61, times as likely as one at `m`. **`shape` 1** gathers
  them as a normal of spread `D/100`, two thirds of them within `D/100` of `m`.
- **No value leaves `m ± D`**, whatever `shape`: `minimum(d)` is `m − |D|`, `maximum(d)`
  `m + |D|`. `D = 0` gives `m`.
- **The generator passed to `rand` draws every random number**, so a seeded one repeats the
  values.

At `shape` 0 a value takes about 1.5 normal draws on average, and fewer as `shape` grows.

# Errors

Throws `ArgumentError` where `m`, `shape` or `D` is `NaN`.

# Examples
```jldoctest
julia> using CalvanaEngine.Workload: ShapedGaussian

julia> using Random: Xoshiro

julia> rng = Xoshiro(1);

julia> x = [rand(rng, ShapedGaussian(10.0, 0.0, 2.0)) for _ in 1:1000];

julia> all(v -> 8 <= v <= 12, x)
true

julia> isapprox(rand(Xoshiro(7), ShapedGaussian(10.0, 1.0, 2.0)), 10.0; atol=0.1)
true

julia> minimum(ShapedGaussian(1e6, 0.5, -4e5))    # m − |D|
600000.0
```
"""
struct ShapedGaussian
    "The centre, `m`."
    m::Float64
    "The spread of the normal drawn from, `|D| σ`."
    spread::Float64
    "The largest distance a value lies from `m`, `|D|`."
    bound::Float64

    # Validates its arguments, and stores the spread they give: the fields are not what a
    # caller passes, so the default constructor taking the fields would be a trap.
    function ShapedGaussian(m::Real, shape::Real, D::Real)
        isnan(m) && throw(ArgumentError("a ShapedGaussian's `m` is NaN; give a number"))
        (isnan(shape) || isnan(D)) && throw(
            ArgumentError(
                "a ShapedGaussian's `shape` and `D` are $(shape) and $(D); give numbers, " *
                "`shape` from 0 to 1",
            ),
        )
        s, bound = clamp(Float64(shape), 0.0, 1.0), abs(Float64(D))
        return new(Float64(m), bound * ((1 - s) + 0.01 * s), bound)
    end
end

Base.minimum(d::ShapedGaussian) = d.m - d.bound
Base.maximum(d::ShapedGaussian) = d.m + d.bound
Base.eltype(::Type{ShapedGaussian}) = Float64

function Random.rand(rng::AbstractRNG, sampler::SamplerTrivial{ShapedGaussian})
    d = sampler[]
    iszero(d.bound) && return d.m
    while true
        x = d.spread * randn(rng)
        abs(x) <= d.bound && return d.m + x
    end
end

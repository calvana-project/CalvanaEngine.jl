# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    ShapedGaussian(; mean, bound, tightness)

A distribution of values within `mean ± bound`, gathered around `mean` as tightly as
`tightness` says: a normal of spread `|bound| σ`, `σ = (1 − t) + 0.01 t` with
`t = clamp(tightness, 0, 1)`, cut at `±|bound|`. `rand(rng, d)` draws one value.

- **`tightness` 0** spreads values over `mean ± bound` as a normal of spread `bound` cut at
  `±bound`: a value at either edge is `exp(-1/2)`, about 0.61, times as likely as one at
  `mean`. **`tightness` 1** gathers them as a normal of spread `bound/100`, two thirds of them
  within `bound/100` of `mean`.
- **No value leaves `mean ± bound`**, whatever `tightness`: `minimum(d)` is `mean − |bound|`,
  `maximum(d)` `mean + |bound|`. `bound = 0` gives `mean`.
- **The generator passed to `rand` draws every random number**, so a seeded one repeats the
  values.

At `tightness` 0 a value takes about 1.5 normal draws on average, and fewer as `tightness`
grows.

# Errors

Throws `ArgumentError` where `mean`, `bound` or `tightness` is `NaN`.

# Examples
```jldoctest
julia> using CalvanaEngine.Workload: ShapedGaussian

julia> using Random: Xoshiro

julia> rng = Xoshiro(1);

julia> x = [rand(rng, ShapedGaussian(; mean=10.0, bound=2.0, tightness=0.0)) for _ in 1:1000];

julia> all(v -> 8 <= v <= 12, x)
true

julia> d = ShapedGaussian(; mean=10.0, bound=2.0, tightness=1.0);

julia> isapprox(rand(Xoshiro(7), d), 10.0; atol=0.1)
true

julia> minimum(ShapedGaussian(; mean=1e6, bound=-4e5, tightness=0.5))    # mean − |bound|
600000.0
```
"""
struct ShapedGaussian
    "The centre of the values, `mean`."
    mean::Float64
    "The spread of the normal drawn from, `|bound| σ`."
    spread::Float64
    "The largest distance a value lies from `mean`, `|bound|`."
    bound::Float64

    # Validates its arguments, and stores the spread they give: the fields are not what a
    # caller passes, so the default constructor taking the fields would be a trap. Keywords
    # only: three numbers of one type passed by position can be swapped with no error.
    function ShapedGaussian(; mean::Real, bound::Real, tightness::Real)
        (isnan(mean) || isnan(bound) || isnan(tightness)) && throw(
            ArgumentError(
                "a ShapedGaussian's `mean`, `bound` and `tightness` are $(mean), $(bound) " *
                "and $(tightness); give numbers, `tightness` from 0 to 1",
            ),
        )
        t, b = clamp(Float64(tightness), 0.0, 1.0), abs(Float64(bound))
        return new(Float64(mean), b * ((1 - t) + 0.01 * t), b)
    end
end

Base.minimum(d::ShapedGaussian) = d.mean - d.bound
Base.maximum(d::ShapedGaussian) = d.mean + d.bound
Base.eltype(::Type{ShapedGaussian}) = Float64

function Random.rand(rng::AbstractRNG, sampler::SamplerTrivial{ShapedGaussian})
    d = sampler[]
    iszero(d.bound) && return d.mean
    while true
        x = d.spread * randn(rng)
        abs(x) <= d.bound && return d.mean + x
    end
end

# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    shaped_gaussian(m, shape, D; rng=Random.default_rng()) -> Float64

Draw a value within `m ± D`, gathered around `m` as tightly as `shape` says: a normal draw of
spread `D σ`, `σ = (1 − s) + 0.01 s` with `s = clamp(shape, 0, 1)`, drawn again until it lies
within `±D`.

- **`shape` 0** spreads values over `m ± D` as a normal of spread `D` cut at `±D`: a value at
  either edge is `exp(-1/2)`, about 0.61, times as likely as one at `m`. **`shape` 1** gathers
  them as a normal of spread `D/100`, two thirds of them within `D/100` of `m`.
- **No value leaves `m ± D`**, whatever `shape`; `D = 0` gives `m`.
- **`rng`** draws every random number, so a seeded generator repeats the values.

At `shape` 0 a value takes about 1.5 normal draws on average, and fewer as `shape` grows.

# Examples
```jldoctest
julia> using CalvanaEngine.Workload: shaped_gaussian

julia> using Random: Xoshiro

julia> rng = Xoshiro(1);

julia> x = [shaped_gaussian(10.0, 0.0, 2.0; rng) for _ in 1:1000];

julia> all(v -> 8 <= v <= 12, x)
true

julia> isapprox(shaped_gaussian(10.0, 1.0, 2.0; rng=Xoshiro(7)), 10.0; atol=0.1)
true
```
"""
function shaped_gaussian(m::Real, shape::Real, D::Real; rng::AbstractRNG=default_rng())
    s = clamp(Float64(shape), 0.0, 1.0)
    spread = abs(Float64(D)) * ((1 - s) + 0.01 * s)
    bound = abs(Float64(D))
    iszero(bound) && return Float64(m)
    while true
        x = spread * randn(rng)
        abs(x) <= bound && return m + x
    end
end

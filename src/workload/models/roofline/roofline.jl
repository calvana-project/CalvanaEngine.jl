# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

# A kind of requirement built on the interface any model may use, as a caller's own would be:
# `Seconds` and `Cycles` are the kinds every model speaks, and this one adds a law. The chip's
# peak and the ceiling its memory sets travel in each Quantum, since a law reads only its own
# fields and the frequency.

"""
    Roofline(ops, per_cycle, ceiling)

A requirement of `ops` operations, bound by the clock or by memory, whichever is slower: at a
frequency `F` it is served `min(per_cycle · F, ceiling)` operations a second.

- **`per_cycle`** is the operations done a cycle at the peak;
- **`ceiling`** is the operations a second memory allows: its bandwidth, in bytes a second,
  times the operations done for each byte moved. `Inf` where the work moves no bytes.

Below its [`knee`](@ref), `ceiling / per_cycle`, it lasts `ops / (per_cycle · F)`, faster at a
higher clock; above it, `ops / ceiling`, whatever the clock. Its progress is its time at the
nominal frequency, so that above the knee a higher clock makes no more of it.

# Examples
Four operations a cycle, against a ceiling of 5 × 10⁹ a second:
```jldoctest
julia> using CalvanaEngine.Workload: Roofline, amount, knee, service_rate

julia> r = Roofline(4e6, 4, 5e9);

julia> knee(r)    # Hz
1.25e9

julia> amount(r) / service_rate(r, 1e9), amount(r) / service_rate(r, 2e9)    # s
(0.001, 0.0008)
```
"""
struct Roofline <: AbstractRequirement
    "The operations required."
    ops::Float64
    "The operations done a cycle at the peak."
    per_cycle::Float64
    "The operations a second memory allows, `Inf` where the work moves no bytes."
    ceiling::Float64
end

amount(r::Roofline) = r.ops
service_rate(r::Roofline, F) = min(r.per_cycle * F, r.ceiling)

"""
    knee(r::Roofline) -> Float64

Return the frequency, in Hz, above which `r` is bound by memory, `ceiling / per_cycle`: `Inf`
for work that moves no bytes.
"""
knee(r::Roofline) = r.ceiling / r.per_cycle

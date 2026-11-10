# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    RooflineActivity(ceq, ceq_wait, coff, pact, knee, transfer)
    RooflineActivity(; ceq, ceq_wait=0, coff=0, pact=0, knee=Inf, transfer=0)

The *Activity* values [`RooflineDynamic`](@ref) reads for one *Channel*: a piece of hardware
whose work is bound by its clock up to a frequency, the knee, and by memory above it.

- **`ceq`**, the capacitance switched per clock cycle while working, in F;
- **`ceq_wait`**, the capacitance switched per clock cycle while waiting on memory, in F, `0`
  where the clock is gated;
- **`coff`**, the power drawn per V² whatever the frequency, in W/V²;
- **`pact`**, a power drawn whatever the voltage and the frequency, in W;
- **`knee`**, the frequency, in Hz, above `0`, above which the work waits on memory; `Inf`
  where it never does;
- **`transfer`**, the power, in W, drawn while memory moves data at its full bandwidth.

Left out of the keyword form, `knee` is `Inf`, and the other fields but `ceq` are `0`. A
[`RooflineKernels`](@ref CalvanaEngine.Workload.RooflineKernels) sets each value's `knee` to its
kernel's.
"""
struct RooflineActivity <: AbstractActivity
    "The capacitance switched per clock cycle while working, in F."
    ceq::Float64
    "The capacitance switched per clock cycle while waiting on memory, in F."
    ceq_wait::Float64
    "The power drawn per V² whatever the frequency, in W/V²."
    coff::Float64
    "A power drawn whatever the voltage and the frequency, in W."
    pact::Float64
    "The frequency, in Hz, above which the work waits on memory; `Inf` where it never does."
    knee::Float64
    "The power, in W, drawn while memory moves data at its full bandwidth."
    transfer::Float64
end

function RooflineActivity(; ceq, ceq_wait=0, coff=0, pact=0, knee=Inf, transfer=0)
    return RooflineActivity(ceq, ceq_wait, coff, pact, knee, transfer)
end

"""
    RooflineDynamic()

The dynamic power of a piece of hardware whose work is bound by its clock up to a knee `κ` and
by memory above it. For each *Channel*, at a frequency `F`,

    p = V² (min(F, κ) C_eq + (F − min(F, κ)) C_wait + C_off) + P_act + (min(F, κ) / κ) P_transfer,

with `V` in V, `F` in Hz, and the *Channel*'s [`RooflineActivity`](@ref) values. Of its `F`
cycles a second, `min(F, κ)` work and the rest wait on memory; memory moves data a share
`min(F, κ) / κ` of the time, all of it above the knee.

The model holds no constants: every value it reads comes with the *Channel*. Its values are
combined for the frequency they are held at (see
[`combine_activities`](@ref)), so a step that mixes values of different knees draws the mean of
their powers.

# Examples
A knee at 1.25 GHz: above it, a higher clock adds only the cycles spent waiting.
```jldoctest
julia> using CalvanaEngine.Power: RooflineActivity, RooflineDynamic, dynamic_power!

julia> a = RooflineActivity(; ceq=1e-9, knee=1.25e9, transfer=0.5);

julia> dynamic_power!(zeros(3), RooflineDynamic(), [1.0, 1.0, 1.0], [1e9, 2e9, 3e9], fill(a, 3))
3-element Vector{Float64}:
 1.4
 1.75
 1.75
```
"""
struct RooflineDynamic <: AbstractDynamicModel end

activity_type(::RooflineDynamic) = RooflineActivity

function dynamic_power!(p, ::RooflineDynamic, V, F, a::AbstractVector{RooflineActivity})
    for k in eachindex(p, V, F, a)
        (; ceq, ceq_wait, coff, pact, knee, transfer) = a[k]
        busy = min(F[k], knee)
        # V (V x) rather than V² x, as for CMOS: a voltage whose square overflows still gives
        # the rest where the switching is 0.
        switching = busy * ceq + (F[k] - busy) * ceq_wait + coff
        p[k] = V[k] * (V[k] * switching) + pact + busy / knee * transfer
    end
    return p
end

function combine_activities(
    values::Tuple{RooflineActivity,Vararg{RooflineActivity,N}},
    weights::Tuple{Real,Vararg{Real,N}},
    F::Real,
) where {N}
    # Combined for F, a value's power is linear in what it switches and moves at F: its busy
    # cycles min(F, κ) and its memory's share min(F, κ) / κ. The result holds their means with
    # its knee at F, where it works every cycle and memory moves data all the time, so that
    # combined again at F it stays as it is. At 0 Hz nothing switches or moves.
    f = Float64(F)
    # The sums are loops rather than `sum` over a tuple, which on Julia 1.12 can leave the
    # calls between a fold over a generator in the caller's code and this one unspecialised,
    # each allocating every time it is made; the default method in `power/activity.jl` says
    # more. The form this replaces, which does the same arithmetic:
    #
    #     total = Float64(sum(weights))
    #     mean(g) = sum(ntuple(i -> Float64(weights[i]) * g(values[i]), Val(N + 1))) / total
    function weighted(g)
        s = 0.0
        for k in 1:(N + 1)
            s += Float64(weights[k]) * g(values[k])
        end
        return s
    end
    total = weighted(Returns(1.0))
    mean(g) = weighted(g) / total
    coff, pact = mean(x -> x.coff), mean(x -> x.pact)
    f > 0 || return RooflineActivity(0.0, 0.0, coff, pact, Inf, 0.0)
    busy(x) = min(f, x.knee)
    ceq = mean(x -> busy(x) * x.ceq + (f - busy(x)) * x.ceq_wait) / f
    return RooflineActivity(
        ceq, 0.0, coff, pact, f, mean(x -> busy(x) / x.knee * x.transfer)
    )
end

# The roofline

A roofline bounds a piece of work by whichever is slower, the hardware's peak or its memory's
bandwidth (Williams, Waterman and Patterson, 2009). A kernel of ``r`` operations over ``b``
bytes, on hardware doing ``p`` operations a cycle at frequency ``F`` with memory moving ``B``
bytes a second, lasts

```math
t(F) = \max\!\Big(\frac{r}{p F},\ \frac{b}{B}\Big),
```

bound by the clock below its **knee**, ``\kappa = B r / (b p)``, and by memory above it, where a
higher clock makes it no faster.

The engine ships the roofline as an add-on, built on the interfaces any model uses: a kind of
requirement, [`Roofline`](@ref CalvanaEngine.Workload.Roofline); a model,
[`RooflineKernels`](@ref CalvanaEngine.Workload.RooflineKernels), which writes kernels as a trace;
and a dynamic power model, [`RooflineDynamic`](@ref CalvanaEngine.Power.RooflineDynamic),
shipped as `:roofline` in [`power_model_library`](@ref CalvanaEngine.Power.power_model_library). The kinds
the workload is built on stay [`Seconds`](@ref CalvanaEngine.Workload.Seconds) and
[`Cycles`](@ref CalvanaEngine.Workload.Cycles) ([How the workload is built](structure.md)).

## Two ways to describe the hardware

The same kernels describe the hardware as one piece, or with its compute and its memory apart.
`RooflineKernels`' `form` says which, and the chip has to match it.

| | One piece, `form = :unit` | Compute and memory apart, `form = :split` |
|---|---|---|
| *Streams* | one | two: the compute's and the memory's |
| what the chip needs | one *Activity*, on any clock domain; the memory on the die or off it | the compute and the memory each an *Activity* with *Tiles* of its own, on clock domains of their own |
| each kernel's *Quanta* | one, `value => Roofline(r, p, B r / b)` | `Cycles(r / p)` on the compute side, `Seconds(b / B)` on the memory, each waiting for the other side's kernel before it |
| its values | a `RooflineActivity`, under `RooflineDynamic` | any, each side its own, such as `CMOSActivity` under `CMOSDynamic` |
| its energy | exact for each kernel at any frequency, and in steps that mix kernels | exact on both *Channels* at any frequency |
| what to know | the knee is in both the requirement and the value; the model sets the value's | the memory must have *Tiles*: a *Stream* whose *Activity* has none gets no *Entry*, and the barriers on it pass at once, so each kernel lasts its compute's time alone |

## One piece: the time and the power

A `Roofline` is served ``\mu(F) = \min(p F, c)`` operations a second, ``c = B r / b`` the
operations a second memory allows; its [`knee`](@ref CalvanaEngine.Workload.knee) is
``c / p``. Like every kind, its progress is its time at the nominal frequency, so above the knee
a higher clock makes no more of it.

One value held over a kernel cannot give its power with the plain CMOS model. Above the knee,
of its ``F`` cycles a second only ``\kappa`` work; the rest wait on memory. A
`CMOSActivity` held throughout switches at every cycle, and overstates the switching energy by
``F / \kappa - 1``: 60 % at 2 GHz on a knee of 1.25 GHz, where the clock is gated while it
waits. Below the knee, memory moves data a share ``F / \kappa`` of the time, and a constant
memory power overstates its transfer energy by ``\kappa / F - 1``.

`RooflineDynamic` reads the knee from the value, a
[`RooflineActivity`](@ref CalvanaEngine.Power.RooflineActivity):

```math
p = V^2 \big(\min(F, \kappa)\, C_\text{eq} + (F - \min(F, \kappa))\, C_\text{wait} + C_\text{off}\big)
    + P_\text{act} + s\, P_\text{transfer},
```

where memory's share of the time, ``s``, is ``F / \kappa`` below the knee and ``1`` at or
above it: exact for a kernel at any frequency. `RooflineKernels` sets each value's knee to its
kernel's, so that the value and the requirement agree. A copy, a kernel of no operations that
moves bytes, is a *Quantum* of `Seconds(b / B)` instead: it lasts its bytes' time whatever the
clock, ``0`` Hz included, and its value's knee is ``0``, so memory moves data all that time.

A step that holds several kernels holds the mix of their values, and the power of a mix of
knees is not the mix of their powers: two kernels of knees 25 and 0.625 GHz, half a step each
at 2 GHz, switch at a mean 1.31 GHz, while the mean knee, 12.8 GHz, caps nothing and gives
2 GHz. A `RooflineActivity` is therefore combined for the frequency of its step (see
[A step's value: the mix of its *Quanta*](structure.md)): its busy cycles, ``\min(F,
\kappa)``, and its memory's share are mixed, and the step draws the mean of its kernels'
powers.

## Compute and memory apart

With `form = :split`, kernel ``k`` is a *Quantum* of ``r / p`` cycles on the compute *Stream* and
one of ``b / B`` seconds on the memory's, each waiting for the other side's kernel ``k - 1``
(see [`Quantum`](@ref CalvanaEngine.Workload.Quantum)). Both start kernel ``k`` together, and it
ends when the slower side does: ``t(F)``, with perfect overlap. The side done first holds its
*Stream*'s idle value meanwhile, so the compute side waits above the knee and the memory below it.

Each side's work is linear in its own clock, so any linear power model, such as
[`CMOSDynamic`](@ref CalvanaEngine.Power.CMOSDynamic), gives both *Channels* their exact energy
at any frequency. Within a kernel longer than a step, the compute side serves its cycles first and waits
after, where real hardware interleaves the two: the energy is exact, but the compute side's power comes
early in the kernel, which a thermal model sees.

## References

- S. Williams, A. Waterman and D. Patterson, *Roofline: an insightful visual performance model
  for multicore architectures*, Communications of the ACM 52(4), 2009.

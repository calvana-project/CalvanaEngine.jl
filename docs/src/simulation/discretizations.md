# Discretizations

The thermal model of a chip is continuous in time. A simulation advances it in steps of a
fixed length `dt`, and a *Discretization* is the way the continuous model is turned into one
such step. [`discretize`](@ref CalvanaEngine.Simulation.discretize) does it once per `dt`, by
the method it is given, and every step of every simulation at that `dt` reads the result.

This page gives each method's formula, what it does to the model's modes, what it keeps
exactly and what it costs, and the reasons behind the default,
[`AutoDiscretization`](@ref CalvanaEngine.Simulation.AutoDiscretization).

How a simulation is set up and called, and where the step sits in it, is on
[The simulation](overview.md).

## The continuous model

The states `x` are the temperatures of the *Tiles* that are not *Boundary Tiles*, in K. Their
energy balance is

```math
\Theta \dot x = -\Gamma x + \Theta B u ,
```

with `Θ` the diagonal matrix of the states' heat capacities, in J/K, `Γ` the matrix of the
conductances between them, in W/K, and `u` the inputs: the power on every *Tile*, in W, then
the temperature of every *Boundary Tile*. `Γ` is symmetric, since a conductance joins two
*Tiles* both ways. [`build_thermal`](@ref CalvanaEngine.Thermal.build_thermal) returns it as

```math
\dot x = A x + B u, \qquad A = -\Theta^{-1}\Gamma .
```

**Modes.** `A` is not symmetric, but it is similar to `S = Θ^{½} A Θ^{-½} = −Θ^{-½} Γ Θ^{-½}`,
which is. Where every state reaches a *Boundary Tile* through some path of conductances, `−S`
is positive definite, so the eigenvalues of `A` are real and negative, `−λ₁, …, −λₙ`. Each
`λₖ`, in 1/s, is the rate of a mode, and `τₖ = 1/λₖ` its time constant: with no power and the
boundaries at zero, a state made of one mode decays as `exp(−λₖ t)`. The fastest rate, `ρ`,
belongs to the smallest and best-connected *Tiles*; the slowest to the heat sink, whose time
constant may be seconds or minutes.

## One form for every step

Every method steps the states as

```math
L x_{k+1} = R x_k + G u_k ,
```

with `u` held through the step. The methods differ only in `L`, `R` and `G`:

| Method | `L` | `R` | `G` |
|---|---|---|---|
| [`ZeroOrderHold`](@ref CalvanaEngine.Simulation.ZeroOrderHold) | `I` | `exp(A dt)` | `Φ B`, with `Φ = ∫₀^dt exp(A τ) dτ` |
| [`ForwardEuler`](@ref CalvanaEngine.Simulation.ForwardEuler) | `I` | `I + dt A` | `dt B` |
| [`BackwardEuler`](@ref CalvanaEngine.Simulation.BackwardEuler) | `Θ + dt Γ` | `Θ` | `dt Θ B` |
| [`CrankNicolson`](@ref CalvanaEngine.Simulation.CrankNicolson) | `Θ + dt Γ / 2` | `Θ − dt Γ / 2` | `dt Θ B` |

The implicit methods are written with `Θ` and `Γ` rather than `A`, so that `L` is symmetric
and positive definite and is solved by a sparse Cholesky factorization, made once. The power
on the *Tiles* is folded with the power maps into one matrix on the dynamic *Channels* and one
on the static *Channels*, so a step reads the power as the power functions return it.

## What a step does to a mode

Applied to one mode of rate `λ`, with no input, each step multiplies it by a factor `g` of
`z = λ dt` alone:

| Method | `g(z)` | Below 1 in size | Sign | Error of one step |
|---|---|---|---|---|
| `ZeroOrderHold` | `exp(−z)` | always | positive | none, for an input held through the step |
| `ForwardEuler` | `1 − z` | for `z < 2` | negative past `z = 1` | proportional to `dt²` |
| `BackwardEuler` | `1 / (1 + z)` | always | positive | proportional to `dt²` |
| `CrankNicolson` | `(1 − z/2) / (1 + z/2)` | always | negative past `z = 2` | proportional to `dt³` |

Each row says something a caller sees:

- **Forward Euler is unstable past `dt = 2/λ`**: the factor's size passes 1, and the mode
  grows by that factor every step instead of decaying. Its fastest mode sets the limit, so
  every step must be below `2/ρ`.
- **Crank–Nicolson oscillates past `dt = 2/λ`**: its factor stays below 1 in size, so the mode
  decays, but it turns negative and the mode changes sign at every step. As `z` grows the
  factor tends to −1, so a very fast mode is barely damped.
- **Backward Euler is stable and free of oscillation at any `dt`**: its factor is between 0
  and 1, and tends to 0 as `z` grows, so the fast modes are damped at once.
- **The error of one step** falls with `dt` as the method's order says: halving `dt` divides it
  by 4 for the Euler steps and by 8 for Crank–Nicolson. Over a fixed time, with twice as many
  steps, the error falls by 2 and by 4.

## The bound `2 / ρ̂`

Finding `ρ` exactly takes a dense eigenproblem, `n³` work. A bound needs one pass over the
nonzeros of `A`. By Gershgorin's theorem every eigenvalue of `A` lies in a disc centred on a
diagonal entry `A_ii` with radius `Σ_{j≠i} |A_ij|`. The diagonal entries are negative and the
eigenvalues real, so

```math
\rho \le \hat\rho = \max_i \sum_j |A_{ij}| ,
```

and `2/ρ̂` is never above `2/ρ`: a step below it is safe for forward Euler and free of
oscillation for Crank–Nicolson. On a die over a copper sink the bound was within a factor of
1.5 of the true limit. `discretize` warns where `dt` passes `2/ρ̂` for those two methods.

## The steady state

At a constant input, a step's fixed point solves `(L − R) x = G u`. For forward Euler,
`(L − R) = −dt A` and `G = dt B`; for the implicit methods, `(L − R) = dt Γ` and
`G = dt Θ B`; for `ZeroOrderHold`, `(L − R) = I − exp(A dt)` and `G = Φ B`, with
`Φ = A⁻¹(exp(A dt) − I)`. In every case the fixed point solves

```math
A x + B u = 0 ,
```

the continuous model's steady state, which
[`steady_state`](@ref CalvanaEngine.Thermal.steady_state) returns. **Every method keeps the
steady state exactly**, so their errors live in the transients, where the power changes, and
decay after it. A masked `ZeroOrderHold` keeps it only to within what it drops (below).

## The exact step: `ZeroOrderHold`

`exp(A dt)` and `Φ` come from one symmetric eigendecomposition, `S = Q M Qᵀ`, whose
eigenvalues, on the diagonal of `M`, are those of `A`, `−λ₁, …, −λₙ`:

```math
\exp(A\,dt) = \Theta^{-1/2} Q\, e^{M dt} Q^\top \Theta^{1/2}, \qquad
\Phi = \Theta^{-1/2} Q\, \varphi(M) Q^\top \Theta^{1/2}, \quad
\varphi(\mu) = \frac{e^{\mu\, dt} - 1}{\mu} = \frac{1 - e^{-\lambda dt}}{\lambda}
\ \text{for}\ \mu = -\lambda .
```

One decomposition serves every `dt`. Both matrices are dense: `n²` numbers each, 32 MB at
2,000 states, and the decomposition takes `n³` time, about half a second at a thousand states
and twenty seconds at four thousand. Unmasked, a step is a dense product with `exp(A dt)` and,
with leakage on every *Tile*, a second one with the matrix on the static power.

## The mask

The entries of `exp(A dt)` and of `Φ` fall off fast with the distance between two *Tiles*, so
most of them are tiny. `ZeroOrderHold(; mask=true)` drops the smallest, under three rules,
and stores each matrix sparse where few enough entries remain (below).

**What touches is kept.** An entry between two *Tiles* joined by a conductance (`A_ij ≠ 0`),
and every diagonal entry, is kept however small.

**On the states, a pair goes together.** Heat that flows from `j` to `i` in a step leaves `j`:
`C_i exp(A dt)_ij = C_j exp(A dt)_ji`. The two entries differ in size by `C_j / C_i`, which
between a die *Tile* and a sink *Tile* may be a hundred. Tested alone, the small one could be
dropped and the large one kept; every step would then create or destroy heat in proportion
to the difference between the two temperatures, a small source that holds as long as the die
is hotter than the sink, and the slow modes would build it into a shifted steady state, the
larger the slower the sink. So the pair is tested on one number, the geometric mean of the
two entries, against `max(rtol · d, atol)`, `d` the largest diagonal entry, and dropped or
kept as one. Each dropped entry is added to its own row's diagonal:

- every row keeps its sum, so a uniform temperature with no power stays uniform;
- every column keeps its heat, `Σᵢ Cᵢ Rᵢⱼ`, so a step leaves in the chip the heat the exact
  step leaves, no more and no less.

**On the power, each watt keeps its heat.** Column `t` of `G` is the rise one watt on *Tile*
`t` gives each state over a step, and `C_i G_it` the heat it leaves in state `i`. An entry is
dropped where that heat is below `rtol` times the column's largest, and the heat it carried
is added to *Tile* `t`'s own entry, so that the watt keeps its heat. Spreading it over the
entries kept, in proportion to their heat, was measured worse: most of it went to the entry
carrying the most heat, often a sink *Tile* a layer away from the die *Tiles* it was bound
for. Testing the heat, not the temperature, matters: a sink *Tile*'s entry
is small in kelvin but carries much heat through its large capacity.

**What remains.** Each dropped pair is a removed path between two far *Tiles*, so the steady
state moves a little. On a die over a copper sink 5 mm thick, at a rise of 163 K, it moved by
about 0.06 K at `dt = 1e-5`, 0.002 to 0.014 K at `1e-4`, and 0.002 K or less at `1e-3`; on
sinks of 20 and 80 mm, time constants of 3.5 and 55 s and rises of 423 and 1,464 K, by the
same at `1e-5` and `1e-4`. Shorter steps drop more, since an entry is small against the diagonal,
about 1, while a step moves heat in proportion to `dt`.

**What it saves.** At about a thousand states with leakage on every *Tile*, a masked step took
45 to 83 thousand cycles on one laptop's processor, against 1.0 to 1.3 million unmasked.

## How a step matrix is stored

A product with a sparse matrix pays for each entry and for an index; a dense one pays for
every entry, zeros included, but in order and in wide registers. Measured, the two cost the
same cycles where some 14 to 20 % of the entries are nonzero, so every step matrix with more
than 15 % nonzero entries is stored dense, and any other sparse, read by rows. A matrix of
16 columns or fewer is stored dense whatever its fill: a sparse product pays some 4 cycles a
row however little the row holds, more than a dense row that narrow costs. A masked step on
a thousand states at `dt = 1e-4` keeps some 2 % of its entries and is stored sparse; at
`dt = 1e-3` it keeps a quarter and is stored dense; a tiny chip's is dense at any `dt`.

## The default: `AutoDiscretization`

`AutoDiscretization(; dense_states=2_000, euler_share=0.01)` picks a method from the number of
states `n` and the step `dt`, with `b = 2 / ρ̂`:

| Where | It picks | Why |
|---|---|---|
| `n ≤ dense_states` | `ZeroOrderHold(; mask=true)` | exact but for the mask; its dense build still takes seconds at most |
| `dt ≤ euler_share · b` | `ForwardEuler()` | the cheapest step, its error small at so short a step |
| `dt ≤ b` | `CrankNicolson()` | the most accurate sparse step while `dt` is short against the fastest time constant |
| otherwise | `BackwardEuler()` | neither grows nor oscillates at any `dt` |

**`dense_states`** bounds the dense build: its time grows as `n³` and its memory as `n²`.
At 2,000 states a matrix takes 32 MB and the build some seconds; past it, `discretize` warns of
a `ZeroOrderHold` given by hand. A value of 0 never picks `ZeroOrderHold`.

**`euler_share`** is how far below the bound forward Euler is still taken. Its error is
proportional to `dt`, so far below the bound it is small, while its step costs a few times
less than an implicit one. A value of 0 never picks forward Euler; 1 and above are refused,
since at the bound forward Euler's fastest mode may stop being damped, and past it grows.

The figures below were measured on chips of a die over a copper sink, one laptop's processor,
one thread; they are orders of magnitude, not promises:

| Method | Setup at 1,000 states | Cycles a step at 1,000 states | Largest error, `dt` = 1e-5 / 1e-4 / 1e-3 |
|---|---|---|---|
| `ZeroOrderHold`, exact | about 0.5 s | 1.0 to 1.3 million | none |
| `ZeroOrderHold`, masked | about 0.5 s | 45 to 83 thousand | 0.004 / 0.0001 / below 1e-9 K |
| `ForwardEuler` | milliseconds | 16 to 22 thousand | 0.004 / 0.04 / 0.4 K |
| `BackwardEuler` | milliseconds | about 75 thousand | 0.004 / 0.04 / 0.3 K |
| `CrankNicolson` | milliseconds | 95 to 108 thousand | 0.000002 / 0.0002 / 0.02 K |

The cycles were measured with leakage on every *Tile*. The errors are the largest over every
state and step of a run of 0.6 s without leakage, against the exact step, on a chip of 68
states whose cores each drew a random power of up to 2 W, changed every 10 ms, with a largest
rise of 6.1 K. At `dt = 1e-3`, just above the fastest time constant,
forward Euler is close to its bound.

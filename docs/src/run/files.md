```@meta
CurrentModule = CalvanaEngine
DocTestSetup = quote
    using CalvanaEngine
end
```

# The files of a run

A run can be set up from files as well as from code, and the files hold nothing code cannot
say: each is read into the objects the stages already take, so a file and a line of code meet
at the same object, and either can be changed before the stage that reads it.

This page describes each file of a run, what it may name, and how the files are loaded
together. It follows one example study, whose files are shown as the docs build reads them.

## Six files, one job each

| File | Holds | Never names |
|---|---|---|
| the [*Chip document*](@ref glossary-documents) | what the chip is: its tree, [*Stack*](@ref glossary-stack) and [*Domains*](@ref glossary-tree), its power models by name and the files of their parameters, its [*Activities*](@ref glossary-power) and the [*Leaves*](@ref glossary-tree) each drives | a workload |
| the [*Floorplan*](@ref glossary-documents) | where the chip's parts sit, on each [*Layer*](@ref glossary-stack) | anything of the run |
| a [*Power model document*](@ref glossary-documents) | one named set of a power model's parameters | a chip |
| a [*Workload file*](@ref glossary-documents) | one workload: its kind, its parameters and its data, and so its [*Sequences*](@ref glossary-workload), named where it has several | an *Activity*, a chip |
| a [*Value table*](@ref glossary-workload) | each [*Label*](@ref glossary-workload)'s value, for one type of *Activity* value | a workload, a chip |
| a [*Scenario*](@ref glossary-documents) | what runs on the chip and how: which workloads, the *Activities* each feeds and the *Sequence* each reads, the value tables, the run's settings | anything of the chip but its *Activities*' names |

**The scenario is the one file that sees both sides.** The chip declares the *Activities*, a
workload its *Sequences*, and only the scenario pairs them. So a workload file names nothing of
a chip, and loads for any (though roofline kernels' `per_cycle` and `bandwidth` describe one
kind of hardware), and a chip document says nothing of what runs on it.

The chip document and the floorplan have pages of their own ([The description](../description/overview.md));
this page shows only the parts of the chip document a run reads.

## A study, laid out

The example is an accelerator: two compute units, `SM0` and `SM1`, a memory stack `HBM`, an
I/O block and a copy engine, all under one power model whose parameters are in a file.

```text
example_study/
├── chip.yaml
├── floorplan.yaml
├── power_models/
│   └── gpu_7nm.yaml
├── workloads/
│   ├── gemm.yaml               roofline kernels, compute and memory apart
│   ├── io.yaml                 a trace
│   ├── copy.yaml               a library of samples
│   ├── data/
│   │   ├── gemm.csv
│   │   ├── io.csv
│   │   └── copy_samples.yaml
│   └── values/
│       └── cmos_7nm.yaml       a value table
└── scenarios/
    └── burst.yaml
```

**A path is read against the folder of the file that writes it**, in every file: the chip
document's `power_models/gpu_7nm.yaml` from the study's folder, the scenario's
`../workloads/gemm.yaml` from `scenarios/`, a workload's `data/gemm.csv` from `workloads/`.
A study can be moved, or a scenario copied into another folder of it with its `../` adjusted,
and nothing else changes.

## Three kinds of name

A run names three kinds of thing, each declared in one place:

| Name | Such as | Declared by | Names |
|---|---|---|---|
| an [*Activity*](@ref glossary-power) | `SM0`, `HBM` | the chip document | an input of the power models, and the *Leaves* its values drive |
| a [*Sequence*](@ref glossary-workload) | `compute`, `memory` | a workload's data | one of a workload's sequences of [*Quanta*](@ref glossary-workload) |
| a [*Label*](@ref glossary-workload) | `FMA`, `LOAD` | a workload's data rows | a value, which a value table gives |

The scenario pairs the first two, and a value table gives the third its numbers. Several
*Activities* may read one *Sequence*: in the example, `SM0` and `SM1` both read the `compute`
side of one set of kernels, in lockstep, from one data file.

What an *Activity* is given over a run, its idle stretches and restarts included, is its
[*Stream*](@ref glossary-workload). A *Stream* is never named on its own: the files, and code,
write the *Activity*'s name.

## The chip document: *Activities* and power models

```@eval
Main.study_file("chip.yaml")
```

A run reads two parts of the chip document besides the chip itself:

- **`activities:`**, declared in the vocabulary, and given to *Leaves* by the `activity`
  attribute or by membership (the section Activities of [The logical tree](../description/tree.md)). A *Leaf*
  may run several *Activities*, or none.
- **`power_models:`**, whose names are declared in the vocabulary; a name bound to a `file:`
  has its parameters in that file. A name with no file is given in code, or is one the engine
  ships (`default`, `roofline`, `none`).

The domains' `nominal:` values, a clock's frequency in Hz and a rail's voltage in V, are
optional and change no timing: a clock's nominal frequency is only what a workload's progress
is measured at; without one, the progress of work asked in cycles is `NaN`.

## A power model document

```@eval
Main.study_file("power_models/gpu_7nm.yaml")
```

A power model is a dynamic part and a static part, each a formula named after `type:` and that
formula's parameters beside it. The keys a file may name:

| Part | `type:` | Parameters |
|---|---|---|
| `dynamic:` | `cmos_dynamic`, `roofline_dynamic`, `no_dynamic` | none |
| `static:` | `exponential_static` | `icc`, `vexp`, `vbase`, `vnom`, `vstep`, `tbase`, `tnom`, `tstep` |
| `static:` | `no_static` | none |

A parameter the formula does not take, or one it needs left out, is refused, listing those it
takes. The tables are [`DYNAMIC_MODELS`](@ref CalvanaEngine.Power.DYNAMIC_MODELS) and
[`STATIC_MODELS`](@ref CalvanaEngine.Power.STATIC_MODELS); a model of one's own is built in
code and given to [`load_setup`](@ref) by name.

## A workload file

A workload file holds one workload for any chip: its kind after `type:`, its kind's
`parameters:`, and its `data:`, one file, or a map of *Sequence* names to files. It names no
*Activity*, and no type of value: the values take the type the power models of the *Activities*
they feed read, which the chip gives. So one item of a scenario feeds *Activities* whose models
read one type; feeding two is refused, and an item whose *Activities* drive no dynamic power is
warned about and left out.

| `type:` | Built in code as | `parameters:` | `data:` |
|---|---|---|---|
| `trace` | [`TraceData`](@ref CalvanaEngine.Workload.TraceData) | none | a CSV file, or *Sequence* names mapped to CSV files |
| `roofline_kernels` | [`RooflineKernels`](@ref CalvanaEngine.Workload.RooflineKernels) | `per_cycle`, `bandwidth`, `form` (`unit` or `split`) | a CSV file of kernels |
| `sample_library` | [`SampleLibrary`](@ref CalvanaEngine.Workload.SampleLibrary) | `mix`, `length` | a YAML file of samples |

**A workload's *Sequences* are named where their data is written**, never by their position:

- a trace of several *Sequences* names each by its key in `data:`, `{compute: c.csv, memory:
  m.csv}`;
- roofline kernels with their compute and memory apart (`form: split`) have the two
  *Sequences* `compute` and `memory`, the names of their data file's columns;
- a trace whose `data:` is one file, and kernels as one piece (`form: unit`), have one
  *Sequence*, which has no name;
- a library has none to name: it draws for each *Activity* on its own.

### Kernels

```@eval
Main.study_file("workloads/gemm.yaml")
```

```@eval
Main.study_file("workloads/data/gemm.csv")
```

`per_cycle` is the operations the hardware does a cycle at its peak and `bandwidth` its
memory's bytes a second, both required; `form` is `unit`, the hardware as one piece, unless
given. Each row is a kernel: its operations and its bytes, then, with `form: split`, the *Label*
of its `compute` side and of its `memory` side, both of which must feed an *Activity*; with
`form: unit`, one `label` column. Each kernel's side waits for the other side's previous kernel,
so the two run in lockstep. [The roofline](../workload/roofline.md) explains the model.

### A trace

```@eval
Main.study_file("workloads/io.yaml")
```

```@eval
Main.study_file("workloads/data/io.csv")
```

Each row is a *Quantum*, asking for `seconds`, for `cycles`, or for both, lasting then the
longer of the two at the frequency it runs at; `Inf` holds it for ever. A line starting with `#`
is a comment. A file has the columns it needs, and a trace of one kind
writes only that one (`seconds,label`). Its value is a `label`, or the value's own fields as
columns (`seconds,ceq,coff,pact`), the form [`save_trace`](@ref CalvanaEngine.Workload.save_trace)
writes; one trace holds *Labels* or values, not both.

### A library of samples

```@eval
Main.study_file("workloads/copy.yaml")
```

```@eval
Main.study_file("workloads/data/copy_samples.yaml")
```

Each sample is a *Label*, what it asks for, `cycles` or `seconds`, and its `weight`, each a
number or a distribution: `type:` names it and its parameters sit beside it, as a power model's
do. The one distribution a file can name is `shaped_gaussian`
([`ShapedGaussian`](@ref CalvanaEngine.Workload.ShapedGaussian)), with `mean`, `bound` and
`tightness`. `mix` gives how many samples one *Quantum* blends and the probability of each
count, as a list of `[count, probability]` (left out, every *Quantum* is one sample);
`length`, how many *Quanta* make the *Sequence*. Note that a library with no `length` never
ends, and a run with `until: last` then never ends either.

## A value table

```@eval
Main.study_file("workloads/values/cmos_7nm.yaml")
```

A value table gives each *Label* its value, by the fields of the type the *Activities* it is
used for read: here `CMOSActivity`'s `ceq`, `coff` and `pact`. A field left out takes its
default where the type has one (`coff` and `pact` are `0`); `ceq` has none, so every *Label*
gives it. The same holds for a trace's value columns. It names no type: a field the type lacks is refused, naming the *Label* and the field.
The same workload runs on another technology by another table. A table may hold *Labels* no
workload uses.

## The scenario

```@eval
Main.study_file("scenarios/burst.yaml")
```

**The run's settings** come first, any of [`build_workload`](@ref CalvanaEngine.Workload.build_workload)'s
keywords:

| Key | Says | Left out |
|---|---|---|
| `until` | when the workloads end: `first` at the first *Stream*'s end, `last` once every one has reached its end, a number `n` once every one has reached it `n` times, `limit` never | `last` |
| `record` | whether the run keeps its history | `true` |
| `seed` | the number the seeds of the workloads that draw derive from | drawn at random |
| `at_end` | what every *Activity* does when its *Sequence* ends, unless it says otherwise | `idle` |
| `multiclock` | how every *Activity* on several clock domains runs, unless it says otherwise | none: such an *Activity* then gives its own, or is refused |

**`values:`** names the default value table.

**`run:`** holds the run's own settings, which [`load_run`](@ref CalvanaEngine.load_run)
builds a run at, each replaced by a keyword of the same name given to it;
[`load_setup`](@ref) returns the block as read, its keys and the kinds of its values checked,
as `run_settings`:

| Key | Says | Left out |
|---|---|---|
| `dt` | the length of a *Step*, in s | given to `load_run`, or refused: a run needs one |
| `initial_temperature` | every *Tile*'s temperature at the start, in K, one number | given to `load_run`, or refused: a run needs one |
| `duration` | how long a call runs when given no length, in s | every call is given its length |
| `F`, `V` | the frequencies in Hz and the voltages in V, by domain name, `F: {CLK_CORE: 1.5e9}` | each domain at its nominal value |
| `discretization` | the *Discretization*, a word (`auto`, `zero_order_hold`, `forward_euler`, `backward_euler`, `crank_nicolson`), or a mapping whose `type:` names it beside its parameters, `{type: zero_order_hold, mask: true}` | `auto` |
| `coupling` | the *Coupling*: `explicit`, or `{type: theta, theta: 0.5}` with `passes` and `tol` | `explicit` |

A starting temperature that differs from *Tile* to *Tile* is given in code, to `load_run` or
to `build_run`.

**`workloads:`** lists the workloads that run, each an item with:

- **`workload:`**, its workload file. One file may serve several items, each running its own
  copy;
- **`values:`**, a value table of its own, in place of the default;
- **`seed:`**, its own seed, in place of the one derived from the scenario's; given to a
  workload that draws nothing, it is ignored with a warning;
- **`activities:`**, the *Activities* it feeds, each with its *Stream*'s settings:

  | Setting | Says |
  |---|---|
  | `sequence` | the *Sequence* it reads, by name; needed where its workload names its *Sequences* (a trace whose `data:` names its files, even one, and kernels with `form: split`), refused where it names none (a trace whose `data:` is one file, kernels with `form: unit`, a library) |
  | `idle` | its idle value, which it holds while it waits and, as `at_end` says, after its end: a *Label*, valued by the value table, or the value's own fields written there, `idle: {ceq: 0, coff: 0, pact: 0}`, with no table. **Required**: no workload file gives one |
  | `at_end` | what it does when its *Sequence* ends: `restart`, it starts again on its own; `restart_together`, it holds its idle value until every *Activity* of its item under `restart_together` has ended, and they start again at once; `hold`, it holds its last value; `idle`, it holds its idle value |
  | `multiclock` | for an *Activity* on several clock domains: `duplicate`, each runs its *Sequence* at its own pace, or `link`, they wait for each other at each *Quantum*'s end |

An *Activity* the chip does not declare is warned about, and left out, so a scenario still runs
on a variant of its chip; an *Activity* that drives dynamic power and is fed by no item is
refused.

## Loading a run

[`load_setup`](@ref) reads the three files a run starts from, and the files they name, and sets
up the chip's power and its workloads:

```jldoctest run-files
julia> study = joinpath(pkgdir(CalvanaEngine), "docs", "src", "run", "example_study");

julia> files = joinpath.(study, ["chip.yaml", "floorplan.yaml", "scenarios/burst.yaml"]);

julia> (; chip, chip_power, wl_manager) = load_setup(files...);

julia> chip_power
ChipPower: 5 dynamic and 5 static Channels, 1 power model

julia> wl_manager
ChipWorkload: 3 workloads, 5 Streams, 5 Entries
```

It returns the chip as each stage gives it: the description and the floorplan read, the
compiled chip and its catalog, the power models by code, the chip's power, the `ChipWorkload`
that runs the workloads, and the settings given. The run's own inputs, each domain's frequency
and voltage over time, the step and its length, are given in code. `F` and `V` hold a value for
each clock domain and each voltage domain by code, which numbers the names sorted, whatever
order the chip document declares them in; [`build_run`](@ref CalvanaEngine.build_run)
takes them by name, and checks them. Here the run is stepped at the nominal values until it
ends, as `until: last` says, once every *Activity* has reached its end; the dynamic energy is
summed on the way:

```jldoctest run-files
julia> using CalvanaEngine.Power: dynamic_power!

julia> using CalvanaEngine.Workload: next_input!, activity_values

julia> F, V, dt = [1.5e9, 1.0e9], [0.8, 0.75], 1e-4;    # CLK_CORE, CLK_MEM; VDD_CORE, VDD_MEM

julia> steps, energy = 0, 0.0;

julia> while (n = next_input!(wl_manager, F, V, 100_000, dt)) > 0
           power = sum(dynamic_power!(chip_power, V, F, activity_values(wl_manager)))
           steps += n
           energy += power * n * dt
       end

julia> steps, round(energy; digits=4)    # in steps of 0.1 ms, and in J
(1200, 0.5543)
```

**Code and files mix**: `load_setup` takes power models built in code (`library`), each
replacing the model of its name; run settings (`seed = 7`), each replacing the scenario's; and
workloads built in code (`workloads`), added beside the scenario's for *Activities* it does not
feed. To
change anything else between two stages, such as the tree before it is compiled, call the stages
one by one; `load_setup`'s docstring lists them.

## Saving a recorded run

[`save_trace`](@ref CalvanaEngine.Workload.save_trace) writes a trace, such as one recorded from
a run by [`as_trace`](@ref CalvanaEngine.Workload.as_trace) or
[`frozen_trace`](@ref CalvanaEngine.Workload.frozen_trace), as a workload file and one CSV file
per *Sequence*, in a folder named after the workload file (`recorded.yaml`, `recorded/s1.csv`),
its values written as fields, for a scenario to replay. A trace of one *Sequence* has `data:` as
that one file, so the replaying scenario names no `sequence:`; a trace of several names its
files `s1`, `s2`, …, and each *Activity* names the `sequence:` it reads. Note that the file
holds no idle value: the replaying scenario writes each *Activity*'s `idle:`, as a *Label* with
a value table, or as the value's fields.

## What is checked, and when

Everything is checked as the run is set up. While it runs, only a *Stream* repeating faster than
a step can resolve is refused. Errors met reading the files name the file and the item; those
met by `align` name the *Activity*, and those met by `build_workload` write it as `IO (Activity 2)`.
`load_setup` gives `build_workload` the catalog that names it; called by hand, `build_workload` takes
`catalog=` for that, and without it writes `Activity 2`, the code, the names sorted.

| When | Checked |
|---|---|
| reading the files | each file's keys and values; that every path names a file; each data file's columns and cells; the *Sequence* names against the workload's; every *Label* against its table, and every table field and every idle value written as fields against the type its *Activities* read |
| `align` | that every *Activity* is fed once at most |
| `build_workload` | that every *Activity* driving dynamic power is fed and has an idle value; the run's settings, and each *Activity*'s `at_end` and `multiclock`, against its clock domains |
| the run | that no *Stream* repeats faster than a step can resolve |

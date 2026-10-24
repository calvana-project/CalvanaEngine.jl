# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    Reroute(f, w, T::Type{<:AbstractActivity})
    Reroute(w, T) do x, V, F … end

Wrap the workload `w`, a workload model or what one is built from, such as a
[`TraceData`](@ref), so that it also feeds power models reading `T`: each value `w` writes
reaches such a model's *Channels* as `f(x, V, F)`, a `T`, where `V` and `F` are the voltage, in
V, and the frequency, in Hz, of the *Channel* it reaches, `0` where it has no domain. Every
other *Channel* is fed as `w` alone would feed it. The idle value `w` gives, if any, is
converted the same way. Reroute a rerouted workload to feed a third type.

`f` is called once for each *Channel* fed, whenever the *Entry* feeding it is written, and so
again whenever its voltage or frequency changes.

# Examples
A trace of [`CMOSActivity`](@ref CalvanaEngine.Power.CMOSActivity) values measured on one
core, run on a core with twice the switched capacitance:
```jldoctest
julia> using CalvanaEngine: parse_config, parse_floorplan

julia> using CalvanaEngine.Compile: compile

julia> using CalvanaEngine.Catalog: align, tiles

julia> using CalvanaEngine.Power: CMOSActivity, power, power_models

julia> using CalvanaEngine.Vocabulary: PowerModelType

julia> using CalvanaEngine.Workload: Reroute, TraceData, activity_values, next_input!, workload

julia> description = parse_config(\"\"\"
       vocabulary:
         voltage_domains: [VDD]
         clock_domains: [CLK]
         power_models: [default]
       materials:
         silicon: {conductivity: 150, density: 2330, specific_heat: 700}
         air: {conductivity: 1000, density: .inf, specific_heat: .inf}
       stack:
         - {layer: DIE, material: silicon, thickness: 0.7, datum: true}
         - {layer: AMBIENT, material: air, thickness: 1, on: DIE}
       tree:
         - {block: CORE, voltage_domain: VDD, clock_domain: CLK, power_model: default}
       \"\"\");

julia> floorplan = parse_floorplan(\"\"\"
       floorplan:
         - {layer: AMBIENT, extent: [0, 0, 10, 10]}
         - layer: DIE
           extent: [0, 0, 10, 10]
           contains: [{path: /CORE, footprint: [0, 0, 10, 10]}]
       \"\"\");

julia> (; chip, catalog) = compile(description, floorplan);

julia> chip_power = power(chip, align(catalog, PowerModelType, power_models());
                          activities=[:COMPUTE => tiles(catalog, "/CORE")]);

julia> measured, quiet = CMOSActivity(1e-9, 0.0, 0.1), CMOSActivity(0.0, 0.0, 0.0);

julia> trace = TraceData([[0.002 => measured]]; idle=quiet);

julia> doubled = Reroute(trace, CMOSActivity) do x, V, F
           CMOSActivity(2x.ceq, x.coff, x.pact)
       end;

julia> wl = workload(chip_power, [doubled => [:COMPUTE]]);

julia> next_input!(wl, [2e9], [0.8], 100, 1e-3)
2

julia> activity_values(wl)
(CMOSActivity[CMOSActivity(2.0e-9, 0.0, 0.1)],)
```
"""
struct Reroute{W,T<:AbstractActivity,F} <: AbstractWorkloadModel
    "The workload rerouted."
    inner::W
    "What turns a value it writes into a `T`, `(x, V, F) -> y`."
    f::F
end

function Reroute(f, w, ::Type{T}) where {T<:AbstractActivity}
    return Reroute{typeof(w),T,typeof(f)}(w, f)
end

activity_type(r::Reroute) = activity_type(r.inner)
requirement_type(r::Reroute) = requirement_type(r.inner)
idle_activity(r::Reroute) = idle_activity(r.inner)
default_report(r::Reroute) = default_report(r.inner)
rewind!(r::Reroute, e::Int) = (rewind!(r.inner, e); r)
next_quantum!(r::Reroute, e::Int) = next_quantum!(r.inner, e)
barrier_type(r::Reroute) = barrier_type(r.inner)

function instantiate(r::Reroute{W,T}, setup) where {W,T}
    return Reroute(r.f, instantiate(r.inner, setup), T)
end

function _delivery(r::Reroute{W,T}, reads::Type) where {W,T}
    return reads === T ? r.f : _delivery(r.inner, reads)
end
_written_type(r::Reroute) = _written_type(r.inner)

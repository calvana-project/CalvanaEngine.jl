# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0

"""
    AbstractActivity

The supertype of the values an *Activity* gives a dynamic model for one *Channel* at a time:
a struct of the fields the model reads, such as [`CMOSActivity`](@ref). Each dynamic model
names the one it reads with [`activity_type`](@ref), and is given values of that type only.

Give a subtype concretely typed fields, so that a vector of its values is stored inline and
reading one allocates nothing.
"""
abstract type AbstractActivity end

"""
    activity_type(model) -> Type{<:AbstractActivity}

Return the type of the *Activity* values `model` reads for each *Channel*: what
[`dynamic_power!`](@ref) is given, and what a workload must write for the *Channels* of
`model`. A dynamic model adds a method; so does a workload model, naming the type it writes.
"""
function activity_type end

"""
    NoActivity()

The *Activity* values of a dynamic model that reads none, such as [`NoDynamic`](@ref): a
value with no fields.
"""
struct NoActivity <: AbstractActivity end

"""
    combine_activities(values::Tuple, weights::Tuple, F::Real) -> AbstractActivity

Return one *Activity* value standing for `values` held together at the frequency `F`, in Hz,
each for its share of `weights`: the value of a step that holds several, each weighted by the
time it holds in the step, which a workload's step asks for at its *Entry*'s frequency. The
values, one or more, are of one type; the weights are not negative and sum to more than `0`.

- **By default**, a type is combined field by field, whatever `F`: each field of the result is
  the weighted mean of the values' fields, which needs every field to be a real number that is
  not an integer, and the type to be built from its fields in order. A workload whose type is
  not so is refused when it is set up.
- **A type adds a method** where its values do not combine so: one with an integer field, or
  one whose power is not linear in its fields at a given frequency, whose result's power at `F`
  is then the weighted mean of the values' powers at `F`.

Note that a step combines its values two at a time, in the order it holds them, so a result
must combine again with further values as the values it stands for would.

# Examples
```jldoctest
julia> using CalvanaEngine.Power: CMOSActivity, combine_activities

julia> busy, quiet = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> combine_activities((busy, quiet), (0.25, 0.75), 2e9)    # a quarter busy, the rest quiet
CMOSActivity(3.25e-10, 0.0, 0.07500000000000001)
```

A value whose power is `V² · min(F, knee) · ceq`, its switching capped by a knee, combined
for the frequency it runs at. Combined field by field, the two knees would average 12.8 GHz,
above the frequency, and the value would switch at the whole 2 GHz:
```jldoctest
julia> using CalvanaEngine.Power: AbstractActivity

julia> import CalvanaEngine.Power: combine_activities

julia> struct Capped <: AbstractActivity
           ceq::Float64
           knee::Float64
       end

julia> function combine_activities(values::Tuple{Vararg{Capped}}, weights::Tuple, F::Real)
           F > 0 || return first(values)    # no switching at 0 Hz, whatever the value
           busy = sum(w * min(F, x.knee) * x.ceq for (x, w) in zip(values, weights))
           return Capped(busy / sum(weights) / F, F)
       end;

julia> combine_activities((Capped(1e-9, 25e9), Capped(1e-9, 0.625e9)), (1, 1), 2e9)
Capped(6.5625e-10, 2.0e9)
```
"""
function combine_activities(values::Tuple, weights::Tuple, ::Real)
    # Typed loosely, so that a type's own method, written `values::Tuple{Vararg{T}}`, is more
    # specific than this one rather than ambiguous with it.
    return weighted_field_mean(values, weights)
end

"""
    weighted_field_mean(values::Tuple, weights::Tuple) -> S

Return a value of the same type as `values`, each field the weighted mean of that field in
`values`. The default [`combine_activities`](@ref) uses it. Allocates nothing.

# Examples
```jldoctest
julia> a, b = CMOSActivity(1e-9, 0.0, 0.0), CMOSActivity(1e-10, 0.0, 0.1);

julia> weighted_field_mean((a, b), (1, 3))
CMOSActivity(3.25e-10, 0.0, 0.07500000000000001)
```
"""
function weighted_field_mean(
    values::Tuple{S,Vararg{S,N}}, weights::Tuple{Real,Vararg{Real,N}}
) where {N,S<:AbstractActivity}
    # At least one value: the signature says so, and leaves no type parameter unbound.
    fields(x) = ntuple(i -> Float64(getfield(x, i)), Val(fieldcount(S)))
    # The weights are summed in this loop rather than by `sum(weights)`. On Julia 1.12, a Base
    # fold over a tuple here can be matched by the compiler's recursion limit against a fold over
    # a generator in the caller's code, such as `foldl(min, (run() for _ in 1:3))`; the calls in
    # between are then not specialised, and each allocates every time it is made. The form this
    # replaces, which does the same arithmetic:
    #
    #     total = fields(values[1]) .* Float64(weights[1])
    #     for k in 2:(N + 1)
    #         total = total .+ fields(values[k]) .* Float64(weights[k])
    #     end
    #     return S((total .* inv(Float64(sum(weights))))...)
    weight_sum = Float64(weights[1])
    total = fields(values[1]) .* weight_sum
    for k in 2:(N + 1)
        w = Float64(weights[k])
        total = total .+ fields(values[k]) .* w
        weight_sum += w
    end
    return S((total .* inv(weight_sum))...)
end

function combine_activities(
    ::Tuple{NoActivity,Vararg{NoActivity,N}}, ::Tuple{Real,Vararg{Real,N}}, ::Real
) where {N}
    return NoActivity()
end

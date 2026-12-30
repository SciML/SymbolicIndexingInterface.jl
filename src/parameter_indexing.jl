"""
    getp(indp, sym; inbounds = false)

Return a function that takes an value provider, and returns the value of the
parameter `sym`. The value provider has to at least store the values of parameters
in the corresponding index provider. Note that `sym` can be an index, symbolic variable,
or an array/tuple of the aforementioned.

If `sym` is an array/tuple of parameters, then the returned function can also be used
as an in-place getter function. The first argument is the buffer (must be an
`AbstractArray`) to which the parameter values should be written, and the second argument
is the value provider.

Requires that the value provider implement [`parameter_values`](@ref). This function
may not always need to be implemented, and has a default implementation for collections
that implement `getindex`.

If the returned function is used on a timeseries object which saves parameter timeseries,
it can be used to index said timeseries. The timeseries object must implement
[`is_parameter_timeseries`](@ref) and [`get_parameter_timeseries_collection`](@ref).
Additionally, the parameter object must implement
[`with_updated_parameter_timeseries_values`](@ref).

If `sym` is a timeseries parameter, the function will return the timeseries of the
parameter if the value provider is a parameter timeseries object. An additional argument
can be provided to the function indicating the specific indexes in the timeseries at
which to access the values. If `sym` is an array of parameters, the following cases
apply:

- All parameters are non-timeseries parameters: The function returns the value of each
  parameter.
- All parameters are timeseries parameters: All the parameters must belong to the same
  timeseries (otherwise `getp` will error). The function returns the timeseries of all
  parameter values, and can be accessed at specific indices in the timeseries.
- A mix of timeseries and non-timeseries parameters: The function can _only_ be used on
  non-timeseries objects and will return the value of each parameter at in the object.

Set `inbounds = true` to permit eliding an `Int` or `CartesianIndex` bounds check when
the value provider is an `Array` or tuple of built-in machine numbers (`Bool`, fixed-width
integers, `Float16`, `Float32`, `Float64`, or complex values of those floating-point
types). The caller must ensure the resolved index is valid for each buffer passed to the
getter. Custom providers, observed expressions, parameter histories, and collections of
getters retain their usual checks.
"""
function getp(sys, p; inbounds = false)
    symtype = symbolic_type(p)
    elsymtype = symbolic_type(eltype(p))
    getter = _getp(sys, symtype, elsymtype, p)
    return inbounds ? _inbounds_indexer(getter) : getter
end

struct GetParameterIndex{I, Inbounds} <: AbstractParameterGetIndexer
    idx::I
end

GetParameterIndex(idx::I) where {I} = GetParameterIndex{I, false}(idx)
function _inbounds_indexer(gpi::GetParameterIndex{I}) where {I <: ScalarBufferIndex}
    return GetParameterIndex{I, true}(gpi.idx)
end

is_indexer_timeseries(::Type{<:GetParameterIndex}) = IndexerNotTimeseries()
function is_indexer_timeseries(::Type{<:GetParameterIndex{I}}) where {
        I <:
        ParameterTimeseriesIndex,
    }
    return IndexerOnlyTimeseries()
end
function indexer_timeseries_index(gpi::GetParameterIndex{<:ParameterTimeseriesIndex})
    return gpi.idx.timeseries_idx
end
@inline function _read_parameter_index(gpi::GetParameterIndex{I, Inbounds}, prob) where {I, Inbounds}
    if Inbounds
        return _scalar_inbounds(parameter_values, prob, gpi.idx)
    end
    return parameter_values(prob, gpi.idx)
end
function (gpi::GetParameterIndex)(::IsTimeseriesTrait, prob)
    return _read_parameter_index(gpi, prob)
end
function (gpi::GetParameterIndex)(::IsTimeseriesTrait, prob, arg)
    return _read_parameter_index(gpi, prob)
end
function (gpi::GetParameterIndex)(::Timeseries, prob, args)
    return _read_parameter_index(gpi, prob)
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(::Timeseries, prob)
    return get_parameter_timeseries_collection(prob)[gpi.idx]
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        buffer::AbstractArray, ts::Timeseries, prob
    )
    for (buf_idx, ts_idx) in zip(
            eachindex(buffer),
            eachindex(parameter_timeseries(prob, indexer_timeseries_index(gpi)))
        )
        buffer[buf_idx] = gpi(ts, prob, ts_idx)
    end
    return buffer
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        ::Timeseries, prob, i::Union{Int, CartesianIndex}
    )
    return parameter_values(prob, gpi.idx, i)
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(ts::Timeseries, prob, ::Colon)
    return gpi(ts, prob)
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        buffer::AbstractArray, ts::Timeseries, prob, ::Colon
    )
    return gpi(buffer, ts, prob)
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        ts::Timeseries, prob, i::AbstractArray{Bool}
    )
    return map(
        only(
            to_indices(
                parameter_timeseries(prob, indexer_timeseries_index(gpi)), (i,)
            )
        )
    ) do idx
        gpi(ts, prob, idx)
    end
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        buffer::AbstractArray, ts::Timeseries, prob, i::AbstractArray{Bool}
    )
    for (buf_idx, ts_idx) in zip(
            eachindex(buffer),
            only(to_indices(parameter_timeseries(prob, indexer_timeseries_index(gpi)), (i,)))
        )
        buffer[buf_idx] = gpi(ts, prob, ts_idx)
    end
    return buffer
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(ts::Timeseries, prob, i)
    return gpi.((ts,), (prob,), i)
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        buffer::AbstractArray, ts::Timeseries, prob, i
    )
    for (buf_idx, subidx) in zip(eachindex(buffer), i)
        buffer[buf_idx] = gpi(ts, prob, subidx)
    end
    return buffer
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(::NotTimeseries, prob)
    throw(ParameterTimeseriesValueIndexMismatchError{NotTimeseries}(prob, gpi))
end
function (gpi::GetParameterIndex{<:ParameterTimeseriesIndex})(
        ::AbstractArray, ::NotTimeseries, prob
    )
    throw(ParameterTimeseriesValueIndexMismatchError{NotTimeseries}(prob, gpi))
end

function _getp(sys, ::NotSymbolic, ::NotSymbolic, p)
    return GetParameterIndex(p)
end

struct GetParameterTimeseriesIndex{
        I <: GetParameterIndex, J <: GetParameterIndex{<:ParameterTimeseriesIndex},
    } <:
    AbstractParameterGetIndexer
    param_idx::I
    param_timeseries_idx::J
end

is_indexer_timeseries(::Type{G}) where {G <: GetParameterTimeseriesIndex} = IndexerBoth()
function _inbounds_indexer(gpti::GetParameterTimeseriesIndex)
    return GetParameterTimeseriesIndex(_inbounds_indexer(gpti.param_idx), gpti.param_timeseries_idx)
end
function indexer_timeseries_index(gpti::GetParameterTimeseriesIndex)
    return indexer_timeseries_index(gpti.param_timeseries_idx)
end
function as_timeseries_indexer(::IndexerBoth, gpti::GetParameterTimeseriesIndex)
    return gpti.param_timeseries_idx
end
function as_not_timeseries_indexer(::IndexerBoth, gpti::GetParameterTimeseriesIndex)
    return gpti.param_idx
end

function (gpti::GetParameterTimeseriesIndex)(ts::Timeseries, prob, args...)
    return gpti.param_timeseries_idx(ts, prob, args...)
end
function (gpti::GetParameterTimeseriesIndex)(
        buffer::AbstractArray, ts::Timeseries, prob, args...
    )
    return gpti.param_timeseries_idx(buffer, ts, prob, args...)
end
function (gpti::GetParameterTimeseriesIndex)(ts::NotTimeseries, prob)
    return gpti.param_idx(ts, prob)
end

struct GetParameterObserved{I, M, P, F <: Function} <: AbstractParameterGetIndexer
    timeseries_idx::I
    parameter_update_fn::P
    obsfn::F
end

function GetParameterObserved{Multiple}(
        timeseries_idx::I, update_fn::P, obsfn::F
    ) where {Multiple, I, P, F}
    if !isa(Multiple, Bool)
        throw(TypeError(:GetParameterObserved, "{Multiple}", Bool, Multiple))
    end
    return GetParameterObserved{I, Multiple, P, F}(timeseries_idx, update_fn, obsfn)
end

const MultipleGetParameterObserved = GetParameterObserved{I, true} where {I}
const SingleGetParameterObserved = GetParameterObserved{I, false} where {I}

function is_indexer_timeseries(::Type{G}) where {G <: GetParameterObserved{Nothing}}
    return IndexerNotTimeseries()
end
function is_indexer_timeseries(::Type{G}) where {I <: Vector, G <: GetParameterObserved{I}}
    return IndexerMixedTimeseries()
end
is_indexer_timeseries(::Type{G}) where {G <: GetParameterObserved} = IndexerBoth()
indexer_timeseries_index(gpo::GetParameterObserved) = gpo.timeseries_idx
as_timeseries_indexer(::IndexerBoth, gpo::GetParameterObserved) = gpo
as_not_timeseries_indexer(::IndexerBoth, gpo::GetParameterObserved) = gpo
as_not_timeseries_indexer(::IndexerMixedTimeseries, gpo::GetParameterObserved) = gpo

function (gpo::GetParameterObserved{Nothing})(::Timeseries, prob)
    return gpo.obsfn(parameter_values(prob), current_time(prob)[end])
end
function (gpo::GetParameterObserved{Nothing, true})(
        buffer::AbstractArray, ::Timeseries, prob
    )
    gpo.obsfn(buffer, parameter_values(prob), current_time(prob)[end])
    return buffer
end
for argType in [Union{Int, CartesianIndex}, Colon, AbstractArray{Bool}, Any]
    @eval function (gpo::GetParameterObserved{Nothing})(::Timeseries, prob, args::$argType)
        return gpo.obsfn(parameter_values(prob), current_time(prob)[end])
    end
    @eval function (gpo::GetParameterObserved{Nothing, true})(
            buffer::AbstractArray, ::Timeseries, prob, args::$argType
        )
        gpo.obsfn(buffer, parameter_values(prob), current_time(prob)[end])
        return buffer
    end
    @eval function (gpo::GetParameterObserved{<:Vector})(::Timeseries, prob, args::$argType)
        throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(gpo)))
    end
    for multiple in [true, false]
        @eval function (gpo::GetParameterObserved{<:Vector, $multiple})(
                ::AbstractArray, ::Timeseries, prob, args::$argType
            )
            throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(gpo)))
        end
    end
end

function (gpo::GetParameterObserved{<:Vector})(::NotTimeseries, prob)
    # if the method doesn't exist or is an identity function, then `prob` itself
    # is the parameter object, so use that and pass `nothing` for the time expecting
    # it to not be used
    return if hasmethod(parameter_values, Tuple{typeof(prob)}) &&
            (ps = parameter_values(prob)) !== prob
        gpo.obsfn(ps, current_time(prob))
    else
        gpo.obsfn(prob, nothing)
    end
end
function (gpo::GetParameterObserved{<:Vector, true})(
        buffer::AbstractArray, ::NotTimeseries, prob
    )
    return if hasmethod(parameter_values, Tuple{typeof(prob)}) &&
            (ps = parameter_values(prob)) !== prob
        gpo.obsfn(buffer, ps, current_time(prob))
    else
        gpo.obsfn(buffer, prob, nothing)
    end
end
function (gpo::GetParameterObserved{<:Vector})(::Timeseries, prob)
    throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(gpo)))
end
function (gpo::GetParameterObserved{<:Vector, true})(::AbstractArray, ::Timeseries, prob)
    throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(gpo)))
end
function (gpo::GetParameterObserved{<:Vector, false})(::AbstractArray, ::Timeseries, prob)
    throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(gpo)))
end
function (gpo::GetParameterObserved)(::NotTimeseries, prob)
    return if hasmethod(parameter_values, Tuple{typeof(prob)}) &&
            (ps = parameter_values(prob)) !== prob
        gpo.obsfn(ps, current_time(prob))
    else
        gpo.obsfn(prob, nothing)
    end
end
function (gpo::GetParameterObserved)(buffer::AbstractArray, ::NotTimeseries, prob)
    if hasmethod(parameter_values, Tuple{typeof(prob)}) &&
            (ps = parameter_values(prob)) !== prob
        gpo.obsfn(buffer, ps, current_time(prob))
    else
        gpo.obsfn(buffer, prob, nothing)
    end
    return buffer
end
function (gpo::GetParameterObserved)(::Timeseries, prob)
    return map(parameter_timeseries(prob, gpo.timeseries_idx)) do t
        gpo.obsfn(gpo.parameter_update_fn(prob, t), t)
    end
end
function (gpo::MultipleGetParameterObserved)(buffer::AbstractArray, ::Timeseries, prob)
    times = parameter_timeseries(prob, gpo.timeseries_idx)
    for (buf_idx, time) in zip(eachindex(buffer), times)
        gpo.obsfn(buffer[buf_idx], gpo.parameter_update_fn(prob, time), time)
    end
    return buffer
end
function (gpo::SingleGetParameterObserved)(buffer::AbstractArray, ::Timeseries, prob)
    times = parameter_timeseries(prob, gpo.timeseries_idx)
    for (buf_idx, time) in zip(eachindex(buffer), times)
        buffer[buf_idx] = gpo.obsfn(gpo.parameter_update_fn(prob, time), time)
    end
    return buffer
end
function (gpo::GetParameterObserved)(::Timeseries, prob, i::Union{Int, CartesianIndex})
    time = parameter_timeseries(prob, gpo.timeseries_idx)[i]
    return gpo.obsfn(gpo.parameter_update_fn(prob, time), time)
end
function (gpo::MultipleGetParameterObserved)(
        buffer::AbstractArray, ::Timeseries, prob, i::Union{Int, CartesianIndex}
    )
    time = parameter_timeseries(prob, gpo.timeseries_idx)[i]
    return gpo.obsfn(buffer, gpo.parameter_update_fn(prob, time), time)
end
function (gpo::GetParameterObserved)(ts::Timeseries, prob, ::Colon)
    return gpo(ts, prob)
end
for gpoType in [MultipleGetParameterObserved, SingleGetParameterObserved]
    @eval function (gpo::$gpoType)(buffer::AbstractArray, ts::Timeseries, prob, ::Colon)
        return gpo(buffer, ts, prob)
    end
end
function (gpo::GetParameterObserved)(ts::Timeseries, prob, i::AbstractArray{Bool})
    return map(only(to_indices(parameter_timeseries(prob, gpo.timeseries_idx), (i,)))) do idx
        gpo(ts, prob, idx)
    end
end
function (gpo::MultipleGetParameterObserved)(
        buffer::AbstractArray, ts::Timeseries, prob, i::AbstractArray{Bool}
    )
    for (buf_idx, time_idx) in zip(
            eachindex(buffer),
            only(to_indices(parameter_timeseries(prob, gpo.timeseries_idx), (i,)))
        )
        gpo(buffer[buf_idx], ts, prob, time_idx)
    end
    return buffer
end
function (gpo::SingleGetParameterObserved)(
        buffer::AbstractArray, ts::Timeseries, prob, i::AbstractArray{Bool}
    )
    for (buf_idx, time_idx) in zip(
            eachindex(buffer),
            only(to_indices(parameter_timeseries(prob, gpo.timeseries_idx), (i,)))
        )
        buffer[buf_idx] = gpo(ts, prob, time_idx)
    end
    return buffer
end
function (gpo::GetParameterObserved)(ts::Timeseries, prob, i)
    return map(i) do idx
        gpo(ts, prob, idx)
    end
end
function (gpo::MultipleGetParameterObserved)(buffer::AbstractArray, ts::Timeseries, prob, i)
    for (buf_idx, time_idx) in zip(eachindex(buffer), i)
        gpo(buffer[buf_idx], ts, prob, time_idx)
    end
    return buffer
end
function (gpo::SingleGetParameterObserved)(buffer::AbstractArray, ts::Timeseries, prob, i)
    for (buf_idx, time_idx) in zip(eachindex(buffer), i)
        buffer[buf_idx] = gpo(ts, prob, time_idx)
    end
    return buffer
end

struct GetParameterObservedNoTime{F <: Function} <: AbstractParameterGetIndexer
    obsfn::F
end

function is_indexer_timeseries(::Type{G}) where {G <: GetParameterObservedNoTime}
    return IndexerNotTimeseries()
end

function (gpo::GetParameterObservedNoTime)(::NotTimeseries, prob)
    return gpo.obsfn(parameter_values(prob))
end
function (gpo::GetParameterObservedNoTime)(buffer::AbstractArray, ::NotTimeseries, prob)
    return gpo.obsfn(buffer, parameter_values(prob))
end

_shape_array_observed(values, ::Nothing) = values
function _shape_array_observed(values, array_axes::Tuple)
    if isempty(array_axes) && !(values isa AbstractArray)
        return fill(values)
    end
    return axes(values) == array_axes ? values : reshape(values, array_axes)
end

# generated in-place methods index the buffer in the shape of the array
function _fill_array_observed!(buffer, buffer_axes, obsfn, args...)
    if axes(buffer) == buffer_axes && applicable(obsfn, buffer, args...)
        obsfn(buffer, args...)
    else
        copyto!(buffer, obsfn(args...))
    end
    return buffer
end

# `(p, t)` and `(buffer, p)` have the same arity, so time dependence is a type parameter
struct ArrayParameterObservedFunction{IsTimed, F, A, B} <: Function
    obsfn::F
    array_axes::A
    buffer_axes::B
end

function ArrayParameterObservedFunction{IsTimed}(
        obsfn::F, array_axes::A, buffer_axes::B
    ) where {IsTimed, F, A, B}
    return ArrayParameterObservedFunction{IsTimed, F, A, B}(obsfn, array_axes, buffer_axes)
end

function (apo::ArrayParameterObservedFunction{false})(p)
    return _shape_array_observed(apo.obsfn(p), apo.array_axes)
end
function (apo::ArrayParameterObservedFunction{false})(buffer::AbstractArray, p)
    return _fill_array_observed!(buffer, apo.buffer_axes, apo.obsfn, p)
end
function (apo::ArrayParameterObservedFunction{true})(p, t)
    return _shape_array_observed(apo.obsfn(p, t), apo.array_axes)
end
function (apo::ArrayParameterObservedFunction{true})(buffer::AbstractArray, p, t)
    return _fill_array_observed!(buffer, apo.buffer_axes, apo.obsfn, p, t)
end

function _observed_parameter_getter(sys, p, pofn, ::Val{Multiple}) where {Multiple}
    if !is_time_dependent(sys)
        return GetParameterObservedNoTime(pofn)
    end
    ts_idxs = _postprocess_tsidxs(get_all_timeseries_indexes(sys, p))
    update_fn = Fix1Multiple(parameter_values_at_time, sys)
    return GetParameterObserved{Multiple}(ts_idxs, update_fn, pofn)
end

function _getp(sys, ::ScalarSymbolic, ::SymbolicTypeTrait, p)
    if is_parameter(sys, p)
        idx = parameter_index(sys, p)
        if is_timeseries_parameter(sys, p)
            ts_idx = timeseries_parameter_index(sys, p)
            return GetParameterTimeseriesIndex(
                GetParameterIndex(idx), GetParameterIndex(ts_idx)
            )
        else
            return GetParameterIndex(idx)
        end
    elseif is_observed(sys, p)
        pofn = parameter_observed(sys, p)
        if pofn === nothing
            throw(ArgumentError("Index provider does not support `parameter_observed`; cannot use generate function for $p"))
        end
        return _observed_parameter_getter(sys, p, pofn, Val(false))
    end
    error("Invalid symbol $p for `getp`")
end

struct MultipleParametersGetter{T <: IndexerTimeseriesType, G, I} <:
    AbstractParameterGetIndexer
    getters::G
    timeseries_idx::I
end

function MultipleParametersGetter(getters)
    if isempty(getters)
        return MultipleParametersGetter{IndexerNotTimeseries, typeof(getters), Nothing}(
            getters, nothing
        )
    end
    has_only_timeseries_indexers = any(getters) do g
        is_indexer_timeseries(g) == IndexerOnlyTimeseries()
    end
    has_non_timeseries_indexers = any(getters) do g
        is_indexer_timeseries(g) == IndexerNotTimeseries()
    end
    all_non_timeseries_indexers = all(getters) do g
        is_indexer_timeseries(g) == IndexerNotTimeseries()
    end
    if has_only_timeseries_indexers && has_non_timeseries_indexers
        throw(ArgumentError("Cannot mix timeseries indexes with non-timeseries variables in `$MultipleParametersGetter`"))
    end
    # If any getters are only timeseries, all of them should be
    indexer_type = if has_only_timeseries_indexers
        getters = as_timeseries_indexer.(getters)
        IndexerOnlyTimeseries
        # If all indexers are non-timeseries, so should their combination
    elseif all_non_timeseries_indexers
        IndexerNotTimeseries
    else
        IndexerBoth
    end

    timeseries_idx = if indexer_type == IndexerNotTimeseries
        nothing
    else
        timeseries_idxs = Set(
            Iterators.flatten(
                indexer_timeseries_index(g)
                    for g in getters if is_indexer_timeseries(g) != IndexerNotTimeseries()
            )
        )
        if length(timeseries_idxs) > 1
            indexer_type = IndexerMixedTimeseries
            getters = as_not_timeseries_indexer.(getters)
            collect(timeseries_idxs)
        else
            only(timeseries_idxs)
        end
    end

    return MultipleParametersGetter{indexer_type, typeof(getters), typeof(timeseries_idx)}(
        getters, timeseries_idx
    )
end

const OnlyTimeseriesMPG = MultipleParametersGetter{IndexerOnlyTimeseries}
const BothMPG = MultipleParametersGetter{IndexerBoth}
const NonTimeseriesMPG = MultipleParametersGetter{IndexerNotTimeseries}
const MixedTimeseriesMPG = MultipleParametersGetter{IndexerMixedTimeseries}
const AtLeastTimeseriesMPG = Union{OnlyTimeseriesMPG, BothMPG}

is_indexer_timeseries(::Type{<:MultipleParametersGetter{T}}) where {T} = T()
function indexer_timeseries_index(mpg::MultipleParametersGetter)
    return mpg.timeseries_idx
end
function as_timeseries_indexer(::IndexerBoth, mpg::MultipleParametersGetter)
    return MultipleParametersGetter(as_timeseries_indexer.(mpg.getters))
end
function as_not_timeseries_indexer(::IndexerBoth, mpg::MultipleParametersGetter)
    return MultipleParametersGetter(as_not_timeseries_indexer.(mpg.getters))
end
function as_not_timeseries_indexer(::IndexerMixedTimeseries, mpg::MultipleParametersGetter)
    return mpg
end

function (mpg::MixedTimeseriesMPG)(::Timeseries, prob, args...)
    throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(mpg)))
end
function (mpg::MixedTimeseriesMPG)(::AbstractArray, ::Timeseries, prob, args...)
    throw(MixedParameterTimeseriesIndexError(prob, indexer_timeseries_index(mpg)))
end

for (indexerTimeseriesType, timeseriesType) in [
        (IndexerNotTimeseries, IsTimeseriesTrait),
        (IndexerBoth, NotTimeseries),
        (IndexerMixedTimeseries, NotTimeseries),
    ]
    @eval function (mpg::MultipleParametersGetter{$indexerTimeseriesType})(
            ::$timeseriesType, prob
        )
        return _call.(mpg.getters, (prob,))
    end
    @eval function (mpg::MultipleParametersGetter{$indexerTimeseriesType})(
            buffer::AbstractArray, ::$timeseriesType, prob
        )
        for (buf_idx, getter) in zip(eachindex(buffer), mpg.getters)
            buffer[buf_idx] = getter(prob)
        end
        return buffer
    end
end

function (mpg::NonTimeseriesMPG)(::IsTimeseriesTrait, prob, arg)
    return _call.(mpg.getters, (prob,), (arg,))
end
function (mpg::NonTimeseriesMPG)(buffer::AbstractArray, ::IsTimeseriesTrait, prob, arg)
    for (buf_idx, getter) in zip(eachindex(buffer), mpg.getters)
        buffer[buf_idx] = getter(prob)
    end
    return buffer
end

function (mpg::AtLeastTimeseriesMPG)(ts::Timeseries, prob)
    return map(eachindex(parameter_timeseries(prob, indexer_timeseries_index(mpg)))) do i
        mpg(ts, prob, i)
    end
end
function (mpg::AtLeastTimeseriesMPG)(::Timeseries, prob, i::Union{Int, CartesianIndex})
    return CallWith(prob, i).(mpg.getters)
end
function (mpg::AtLeastTimeseriesMPG)(ts::Timeseries, prob, ::Colon)
    return mpg(ts, prob)
end
function (mpg::AtLeastTimeseriesMPG)(ts::Timeseries, prob, i::AbstractArray{Bool})
    return map(
        only(
            to_indices(
                parameter_timeseries(prob, indexer_timeseries_index(mpg)), (i,)
            )
        )
    ) do idx
        mpg(ts, prob, idx)
    end
end
function (mpg::AtLeastTimeseriesMPG)(ts::Timeseries, prob, i)
    return mpg.((ts,), (prob,), i)
end
function (mpg::AtLeastTimeseriesMPG)(buffer::AbstractArray, ts::Timeseries, prob)
    for (buf_idx, ts_idx) in zip(
            eachindex(buffer),
            eachindex(parameter_timeseries(prob, indexer_timeseries_index(mpg)))
        )
        mpg(buffer[buf_idx], ts, prob, ts_idx)
    end
    return buffer
end
function (mpg::AtLeastTimeseriesMPG)(
        buffer::AbstractArray, ::Timeseries, prob, i::Union{Int, CartesianIndex}
    )
    for (buf_idx, getter) in zip(eachindex(buffer), mpg.getters)
        buffer[buf_idx] = getter(prob, i)
    end
    return buffer
end
function (mpg::AtLeastTimeseriesMPG)(buffer::AbstractArray, ts::Timeseries, prob, ::Colon)
    return mpg(buffer, ts, prob)
end
function (mpg::AtLeastTimeseriesMPG)(
        buffer::AbstractArray, ts::Timeseries, prob, i::AbstractArray{Bool}
    )
    return mpg(
        buffer, ts, prob,
        only(to_indices(parameter_timeseries(prob, indexer_timeseries_index(mpg)), (i,)))
    )
end
function (mpg::AtLeastTimeseriesMPG)(buffer::AbstractArray, ts::Timeseries, prob, i)
    for (buf_idx, ts_idx) in zip(eachindex(buffer), i)
        mpg(buffer[buf_idx], ts, prob, ts_idx)
    end
    return buffer
end
function (mpg::OnlyTimeseriesMPG)(::NotTimeseries, prob)
    throw(ParameterTimeseriesValueIndexMismatchError{NotTimeseries}(prob, mpg))
end
function (mpg::OnlyTimeseriesMPG)(
        ::AbstractArray, ::NotTimeseries, prob
    )
    throw(ParameterTimeseriesValueIndexMismatchError{NotTimeseries}(prob, mpg))
end

struct AsParameterTupleWrapper{N, A, G <: AbstractParameterGetIndexer} <:
    AbstractParameterGetIndexer
    getter::G
end

function AsParameterTupleWrapper{N}(getter::G) where {N, G}
    return AsParameterTupleWrapper{N, Nothing, G}(getter)
end
function AsParameterTupleWrapper{N, A}(getter::G) where {N, A, G}
    return AsParameterTupleWrapper{N, A, G}(getter)
end

function is_indexer_timeseries(::Type{AsParameterTupleWrapper{N, A, G}}) where {N, A, G}
    return is_indexer_timeseries(G)
end
function indexer_timeseries_index(atw::AsParameterTupleWrapper)
    return indexer_timeseries_index(atw.getter)
end
function as_timeseries_indexer(
        ::IndexerBoth, atw::AsParameterTupleWrapper{N, A}
    ) where {N, A}
    return AsParameterTupleWrapper{N, A}(as_timeseries_indexer(atw.getter))
end
function as_not_timeseries_indexer(
        ::IndexerBoth, atw::AsParameterTupleWrapper{N, A}
    ) where {N, A}
    return AsParameterTupleWrapper{N, A}(as_not_timeseries_indexer(atw.getter))
end

function wrap_tuple(::AsParameterTupleWrapper{N, Nothing}, val) where {N}
    return ntuple(i -> val[i], Val(N))
end
function wrap_tuple(::AsParameterTupleWrapper{N, A}, val) where {N, A}
    return NamedTuple{A}(ntuple(i -> val[i], Val(N)))
end

function (atw::AsParameterTupleWrapper)(ts::IsTimeseriesTrait, prob, args...)
    return atw(ts, is_indexer_timeseries(atw), prob, args...)
end
function (atw::AsParameterTupleWrapper)(
        ts::IsTimeseriesTrait, ::IndexerMixedTimeseries, prob, args...
    )
    return wrap_tuple(atw, atw.getter(ts, prob, args...))
end
function (atw::AsParameterTupleWrapper)(ts::Timeseries, ::AtLeastTimeseriesIndexer, prob)
    return wrap_tuple.((atw,), atw.getter(ts, prob))
end
function (atw::AsParameterTupleWrapper)(
        ts::Timeseries, ::AtLeastTimeseriesIndexer, prob, i::Union{Int, CartesianIndex}
    )
    return wrap_tuple(atw, atw.getter(ts, prob, i))
end
function (atw::AsParameterTupleWrapper)(ts::Timeseries, ::AtLeastTimeseriesIndexer, prob, i)
    return wrap_tuple.((atw,), atw.getter(ts, prob, i))
end
function (atw::AsParameterTupleWrapper)(
        ts::Timeseries, ::IndexerNotTimeseries, prob, args...
    )
    return wrap_tuple(atw, atw.getter(ts, prob, args...))
end
function (atw::AsParameterTupleWrapper)(
        ts::NotTimeseries, ::AtLeastNotTimeseriesIndexer, prob, args...
    )
    return wrap_tuple(atw, atw.getter(ts, prob, args...))
end
function (atw::AsParameterTupleWrapper)(
        buffer::AbstractArray, ts::IsTimeseriesTrait, prob, args...
    )
    return atw.getter(buffer, ts, prob, args...)
end

is_observed_getter(_) = false
is_observed_getter(::GetParameterObserved) = true
is_observed_getter(::GetParameterObservedNoTime) = true
is_observed_getter(mpg::MultipleParametersGetter) = any(is_observed_getter, mpg.getters)

for (t1, t2) in [
        (ArraySymbolic, Any),
        (ScalarSymbolic, Any),
        (NotSymbolic, Union{<:Tuple, <:NamedTuple, <:AbstractArray}),
    ]
    @eval function _getp(sys, ::NotSymbolic, ::$t1, p::$t2)
        # We need to do it this way because if an `ODESystem` has `p[1], p[2], p[3]` as
        # parameters (all scalarized) then `is_observed(sys, p[2:3]) == true`. Then,
        # `getp` errors on older MTK that doesn't support `parameter_observed`.
        _p = p isa NamedTuple ? Tuple(p) : p
        getters = getp.((sys,), _p)
        num_observed = count(is_observed_getter, getters)
        supports_tuple = supports_tuple_observed(sys)
        p_arr = p isa Union{Tuple, NamedTuple} ? collect(p) : p

        pofn = if num_observed > 0
            supports_tuple ? parameter_observed(sys, _p) : parameter_observed(sys, p_arr)
        end
        if pofn === nothing
            getter = MultipleParametersGetter(getters)
            if p isa NamedTuple
                getter = AsParameterTupleWrapper{length(p), keys(p)}(getter)
            end
            return getter
        end
        getter = _observed_parameter_getter(sys, p_arr, pofn, Val(true))
        if p isa Tuple && !supports_tuple
            getter = AsParameterTupleWrapper{length(p)}(getter)
        elseif p isa NamedTuple
            getter = AsParameterTupleWrapper{length(p), keys(p)}(getter)
        end
        return getter
    end
end

function _getp(sys, ::ArraySymbolic, ::SymbolicTypeTrait, p)
    if is_parameter(sys, p)
        idx = parameter_index(sys, p)
        if is_timeseries_parameter(sys, p)
            ts_idx = timeseries_parameter_index(sys, p)
            if ts_idx isa AbstractArray{<:ParameterTimeseriesIndex}
                isempty(ts_idx) && return GetParameterIndex(idx)
                series = first(ts_idx).timeseries_idx
                if !all(i -> isequal(i.timeseries_idx, series), ts_idx)
                    throw(ArgumentError(lazy"All elements of array parameter `$p` must belong to the same timeseries"))
                end
                ts_idx = ParameterTimeseriesIndex(series, map(i -> i.parameter_idx, ts_idx))
            end
            return GetParameterTimeseriesIndex(
                GetParameterIndex(idx), GetParameterIndex(ts_idx)
            )
        else
            return GetParameterIndex(idx)
        end
    elseif is_observed(sys, p)
        pofn = parameter_observed(sys, p)
        if pofn !== nothing
            declared = observed_array_axes(sys, p)
            array_axes = declared isa Tuple{Vararg{Base.OneTo}} ? declared : nothing
            buffer_axes = array_axes === nothing && applicable(size, p) ?
                map(Base.OneTo, size(p)) : array_axes
            fn = ArrayParameterObservedFunction{is_time_dependent(sys)}(
                pofn, array_axes, buffer_axes
            )
            return _observed_parameter_getter(sys, p, fn, Val(true))
        end
    end
    return getp(sys, collect(p))
end

struct ParameterHookWrapper{S, O} <: AbstractSetIndexer
    setter::S
    original_index::O
end

function _inbounds_indexer(phw::ParameterHookWrapper)
    return ParameterHookWrapper(_inbounds_indexer(phw.setter), phw.original_index)
end

function (phw::ParameterHookWrapper)(prob, args...)
    res = phw.setter(prob, args...)
    finalize_parameters_hook!(prob, phw.original_index)
    return res
end

"""
    setp(indp, sym; run_hook = true, inbounds = false)

Return a function that takes a value provider and a value, and sets the parameter `sym`
to that value. Note that `sym` can be an index, a symbolic variable, or an array/tuple of
the aforementioned.

Requires that the value provider implement [`parameter_values`](@ref) and the returned
collection be a mutable reference to the parameter object. In case `parameter_values`
cannot return such a mutable reference, or additional actions need to be performed when
updating parameters, [`set_parameter!`](@ref) must be implemented.

Set `inbounds = true` to permit eliding an `Int` or `CartesianIndex` bounds check when
writing a built-in machine number into an `Array` of built-in machine numbers. The
caller must ensure the resolved index is valid on every call. Custom providers, the
parameter finalization hook, and grouped setters retain their usual checks.
"""
function setp(sys, p; run_hook = true, inbounds = false)
    symtype = symbolic_type(p)
    elsymtype = symbolic_type(eltype(p))
    setter = _setp(sys, symtype, elsymtype, p)
    setter = inbounds ? _inbounds_indexer(setter) : setter
    return run_hook ? ParameterHookWrapper(setter, p) : setter
end

struct SetParameterIndex{I, Inbounds} <: AbstractSetIndexer
    idx::I
end

SetParameterIndex(idx::I) where {I} = SetParameterIndex{I, false}(idx)
function _inbounds_indexer(spi::SetParameterIndex{I}) where {I <: ScalarBufferIndex}
    return SetParameterIndex{I, true}(spi.idx)
end

function (spi::SetParameterIndex{I, Inbounds})(prob, val) where {I, Inbounds}
    if Inbounds
        return _scalar_inbounds(set_parameter!, prob, val, spi.idx)
    end
    return set_parameter!(prob, val, spi.idx)
end

function _setp(sys, ::NotSymbolic, ::NotSymbolic, p)
    return SetParameterIndex(p)
end

function _setp(sys, ::ScalarSymbolic, ::SymbolicTypeTrait, p)
    if is_parameter(sys, p)
        idx = parameter_index(sys, p)
        return SetParameterIndex(idx)
    end
    error("Invalid symbol $p for `setp`")
end

struct MultipleSetters{S} <: AbstractSetIndexer
    setters::S
end

function (ms::MultipleSetters)(prob, val)
    for (s!, v) in zip(ms.setters, val)
        s!(prob, v)
    end
    return
end

for (t1, t2) in [
        (ArraySymbolic, Any),
        (ScalarSymbolic, Any),
        (NotSymbolic, Union{<:Tuple, <:NamedTuple, <:AbstractArray}),
    ]
    @eval function _setp(sys, ::NotSymbolic, ::$t1, p::$t2)
        if p isa NamedTuple
            setters = NamedTuple{keys(p)}(setp.((sys,), values(p); run_hook = false))
            return NamedTupleSetter(setters)
        end
        setters = setp.((sys,), p; run_hook = false)
        return MultipleSetters(setters)
    end
end

function _setp(sys, ::ArraySymbolic, ::SymbolicTypeTrait, p)
    if is_parameter(sys, p)
        idx = parameter_index(sys, p)
        return setp(sys, idx; run_hook = false)
    end
    return setp(sys, collect(p); run_hook = false)
end

"""
    setp_oop(indp, sym)

Return a function which takes a value provider `valp` and a value `val`, and returns
`parameter_values(valp)` with the parameters at `sym` set to `val`. This allows changing
the types of values stored, and leverages [`remake_buffer`](@ref). Note that `sym` can be
an index, a symbolic variable, or an array/tuple of the aforementioned.

Requires that the value provider implement `parameter_values` and `remake_buffer`.
"""
function setp_oop(indp, sym)
    symtype = symbolic_type(sym)
    elsymtype = symbolic_type(eltype(sym))
    return _setp_oop(indp, symtype, elsymtype, sym)
end

function _setp_oop(indp, ::NotSymbolic, ::NotSymbolic, sym)
    return OOPSetter(_root_indp(indp), sym, false)
end

function _setp_oop(indp, ::ScalarSymbolic, ::SymbolicTypeTrait, sym)
    return OOPSetter(_root_indp(indp), parameter_index(indp, sym), false)
end

for (t1, t2) in [
        (ScalarSymbolic, Any),
        (NotSymbolic, Union{<:Tuple, <:AbstractArray}),
    ]
    @eval function _setp_oop(indp, ::NotSymbolic, ::$t1, sym::$t2)
        return OOPSetter(_root_indp(indp), parameter_index.((indp,), sym), false)
    end
end

function _setp_oop(indp, ::ArraySymbolic, ::SymbolicTypeTrait, sym)
    if is_parameter(indp, sym)
        return OOPSetter(_root_indp(indp), parameter_index(indp, sym), false)
    end
    return setp_oop(indp, collect(sym))
end

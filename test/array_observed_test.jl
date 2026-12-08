using SymbolicIndexingInterface, Test

struct ArrayObservedSymbol end
struct ArrayObservedProvider
    generated::Base.RefValue{Int}
end

SymbolicIndexingInterface.symbolic_type(::Type{ArrayObservedSymbol}) = ArraySymbolic()
SymbolicIndexingInterface.is_variable(::ArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_parameter(::ArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_independent_variable(::ArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_observed(::ArrayObservedProvider, ::ArrayObservedSymbol) = true
SymbolicIndexingInterface.is_time_dependent(::ArrayObservedProvider) = false
SymbolicIndexingInterface.observed_array_axes(::ArrayObservedProvider, ::ArrayObservedSymbol) =
    (Base.OneTo(2), Base.OneTo(2))
function SymbolicIndexingInterface.parameter_observed(sys::ArrayObservedProvider, ::ArrayObservedSymbol)
    sys.generated[] += 1
    return p -> reshape(p, 2, 2)
end
function SymbolicIndexingInterface.observed(sys::ArrayObservedProvider, ::ArrayObservedSymbol)
    sys.generated[] += 1
    return (u, p) -> reshape(u + p, 2, 2)
end

@testset "Array-valued observed getters" begin
    sys = ArrayObservedProvider(Ref(0))
    sym = ArrayObservedSymbol()
    values = [1.0, 2.0, 3.0, 4.0]
    getter = getp(sys, sym)
    @test sys.generated[] == 1
    @test getter(values) == reshape(values, 2, 2)
    stategetter = getsym(sys, sym)
    @test sys.generated[] == 2
    point = ProblemState(; u = values, p = values)
    @test stategetter(point) == reshape(2values, 2, 2)
end

struct TimedArrayObservedProvider end
SymbolicIndexingInterface.is_variable(::TimedArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_parameter(::TimedArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_independent_variable(::TimedArrayObservedProvider, ::ArrayObservedSymbol) = false
SymbolicIndexingInterface.is_observed(::TimedArrayObservedProvider, ::ArrayObservedSymbol) = true
SymbolicIndexingInterface.is_time_dependent(::TimedArrayObservedProvider) = true
SymbolicIndexingInterface.observed_array_axes(::TimedArrayObservedProvider, ::ArrayObservedSymbol) =
    (Base.OneTo(2), Base.OneTo(2))
SymbolicIndexingInterface.get_all_timeseries_indexes(::TimedArrayObservedProvider, ::ArrayObservedSymbol) = Set{Any}()
SymbolicIndexingInterface.parameter_observed(::TimedArrayObservedProvider, ::ArrayObservedSymbol) =
    (p, t) -> reshape(t .* p, 2, 2)

@testset "Time-dependent array-valued parameter observations" begin
    sys = TimedArrayObservedProvider()
    sym = ArrayObservedSymbol()
    values = [1.0, 2.0, 3.0, 4.0]
    point = ProblemState(; p = values, t = 2.0)
    @test getp(sys, sym)(point) == reshape(2values, 2, 2)
    @test getsym(sys, sym)(point) == reshape(2values, 2, 2)
end

struct CollectableSlice end
SymbolicIndexingInterface.symbolic_type(::Type{CollectableSlice}) = ArraySymbolic()
Base.collect(::CollectableSlice) = [:a :c; :b :d]
Base.size(::CollectableSlice) = (2, 2)

# `generator` is what `parameter_observed` returns for the whole slice
struct SliceProvider{S, F, A}
    sc::S
    generator::F
    array_axes::A
    timeseries::Set{Int}
end
SliceProvider(sc, generator; array_axes = nothing, timeseries = Set{Int}()) =
    SliceProvider(sc, generator, array_axes, timeseries)
SymbolicIndexingInterface.symbolic_container(sys::SliceProvider) = sys.sc
SymbolicIndexingInterface.is_observed(::SliceProvider, ::CollectableSlice) = true
SymbolicIndexingInterface.parameter_observed(sys::SliceProvider, ::CollectableSlice) =
    sys.generator
# no combined function for collections containing the slice
SymbolicIndexingInterface.parameter_observed(::SliceProvider, ::Vector{Any}) = nothing
SymbolicIndexingInterface.observed_array_axes(sys::SliceProvider, ::CollectableSlice) =
    sys.array_axes
SymbolicIndexingInterface.get_all_timeseries_indexes(sys::SliceProvider, ::CollectableSlice) =
    copy(sys.timeseries)

struct SavedValues
    t::Vector{Float64}
    u::Vector{Vector{Float64}}
end
SymbolicIndexingInterface.is_timeseries(::Type{SavedValues}) = Timeseries()
SymbolicIndexingInterface.current_time(saved::SavedValues) = saved.t
SymbolicIndexingInterface.state_values(saved::SavedValues) = saved.u

struct SavedParameters{C}
    collection::C
end
SymbolicIndexingInterface.is_timeseries(::Type{<:SavedParameters}) = Timeseries()
SymbolicIndexingInterface.is_parameter_timeseries(::Type{<:SavedParameters}) = Timeseries()
SymbolicIndexingInterface.get_parameter_timeseries_collection(saved::SavedParameters) =
    saved.collection
SymbolicIndexingInterface.with_updated_parameter_timeseries_values(
    ::SliceProvider, ::Vector{Float64}, update::Pair
) = copy(update.second)

const static_cache = SymbolCache([:x], [:a, :b, :c, :d])
const timed_cache = SymbolCache([:x], [:a, :b, :c, :d], :t)
const slice_point = ProblemState(; u = [0.0], p = [2.0, 5.0, 11.0, 17.0], t = 3.0)
const slice_value = [2.0 11.0; 5.0 17.0]
const matrix_axes = (Base.OneTo(2), Base.OneTo(2))

static_generator(p) = reshape(copy(p), 2, 2)
timed_generator(p, t) = t .* reshape(p, 2, 2)

const inplace_calls = Ref(0)
static_inplace_generator(p) = static_generator(p)
# indexes the buffer by row and column, like generated in-place functions
function static_inplace_generator(buffer, p)
    inplace_calls[] += 1
    value = static_generator(p)
    for I in CartesianIndices(value)
        buffer[I] = value[I]
    end
    return nothing
end
timed_inplace_generator(p, t) = timed_generator(p, t)
function timed_inplace_generator(buffer, p, t)
    inplace_calls[] += 1
    value = timed_generator(p, t)
    for I in CartesianIndices(value)
        buffer[I] = value[I]
    end
    return nothing
end

function test_buffered(getter, valp, expected, buffer = fill(-1.0, 2, 2))
    @test getter(buffer, valp) === buffer
    return @test buffer == expected
end

@testset "Array observations without a parameter_observed function" begin
    @testset "time dependent: $(sc === timed_cache), axes: $array_axes" for sc in
            (static_cache, timed_cache), array_axes in (nothing, matrix_axes)

        sys = SliceProvider(sc, nothing; array_axes)
        getter = getp(sys, CollectableSlice())
        @test getter(slice_point) == slice_value
        test_buffered(getter, slice_point, slice_value)
        if is_time_dependent(sys)
            @test getsym(sys, CollectableSlice())(slice_point) == slice_value
        end
    end
end

@testset "Array observations in tuples without a combined function" begin
    slice = CollectableSlice()
    for (sc, generator, expected) in (
            (static_cache, static_generator, slice_value),
            (timed_cache, timed_generator, 3 .* slice_value),
        )
        sys = SliceProvider(sc, generator)
        @test getp(sys, (slice, :d))(slice_point) == (expected, 17.0)
        @test getp(sys, (; slice, tail = :d))(slice_point) == (; slice = expected, tail = 17.0)
    end
end

@testset "Buffered array observations" begin
    for (sc, generator, inplace_generator, expected) in (
            (static_cache, static_generator, static_inplace_generator, slice_value),
            (timed_cache, timed_generator, timed_inplace_generator, 3 .* slice_value),
        )
        getter = getp(SliceProvider(sc, generator), CollectableSlice())
        @test getter(slice_point) == expected
        test_buffered(getter, slice_point, expected)
        test_buffered(getter, slice_point, vec(expected), fill(-1.0, 4))

        inplace_calls[] = 0
        getter = getp(SliceProvider(sc, inplace_generator), CollectableSlice())
        test_buffered(getter, slice_point, expected)
        @test inplace_calls[] == 1
        test_buffered(getter, slice_point, vec(expected), fill(-1.0, 4))
    end
end

@testset "Buffered array observations of saved parameters" begin
    history = SavedValues([1.0, 2.0], [[2.0, 5.0, 11.0, 17.0], [1.0, 2.0, 3.0, 4.0]])
    saved = SavedParameters(ParameterTimeseriesCollection([history], zeros(4)))
    expected = [slice_value, [2.0 6.0; 4.0 8.0]]
    for generator in (timed_generator, timed_inplace_generator)
        sys = SliceProvider(timed_cache, generator; timeseries = Set([1]))
        getter = getp(sys, CollectableSlice())
        @test getter(saved) == expected
        @test getter(saved, 2) == expected[2]

        buffers = [zeros(2, 2), zeros(2, 2)]
        originals = copy(buffers)
        @test getter(buffers, saved) === buffers
        @test all(buffers .=== originals)
        @test buffers == expected

        buffer = zeros(2, 2)
        @test getter(buffer, saved, 2) === buffer
        @test buffer == expected[2]

        foreach(b -> fill!(b, 0.0), buffers)
        @test getter(buffers, saved, [true, true]) === buffers
        @test buffers == expected
    end
end

@testset "Parameter getters preserve declared array axes" begin
    for (sc, generator, expected) in (
            (static_cache, copy, slice_value),
            (timed_cache, (p, t) -> t .* p, 3 .* slice_value),
        )
        sys = SliceProvider(sc, generator; array_axes = matrix_axes)
        getter = getp(sys, CollectableSlice())
        @test getter(slice_point) == expected
        test_buffered(getter, slice_point, expected)
        if is_time_dependent(sys)
            @test getsym(sys, CollectableSlice())(slice_point) == expected
        end
    end
end

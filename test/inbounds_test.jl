using Test
using SymbolicIndexingInterface

struct BoundsCountedArray{T, N} <: AbstractArray{T, N}
    data::Array{T, N}
    checks::Base.RefValue{Int}
end

BoundsCountedArray(data::Array) = BoundsCountedArray(data, Ref(0))
Base.size(v::BoundsCountedArray) = size(v.data)
Base.IndexStyle(::Type{<:BoundsCountedArray}) = IndexLinear()

@inline function Base.getindex(v::BoundsCountedArray, i::Union{Int, CartesianIndex})
    @boundscheck begin
        v.checks[] += 1
        checkbounds(v, i)
    end
    return @inbounds v.data[i]
end

@inline function Base.setindex!(v::BoundsCountedArray, value, i::Union{Int, CartesianIndex})
    @boundscheck begin
        v.checks[] += 1
        checkbounds(v, i)
    end
    return @inbounds v.data[i] = value
end

struct BoundsCountingProvider{U, P}
    u::U
    p::P
    finalized::Vector{Symbol}
    state_lookups::Base.RefValue{Int}
    parameter_lookups::Base.RefValue{Int}
end

function BoundsCountingProvider(u, p, finalized)
    return BoundsCountingProvider(u, p, finalized, Ref(0), Ref(0))
end

@inline function SymbolicIndexingInterface.state_values(provider::BoundsCountingProvider)
    @boundscheck provider.state_lookups[] += 1
    return provider.u
end

@inline function SymbolicIndexingInterface.parameter_values(provider::BoundsCountingProvider)
    @boundscheck provider.parameter_lookups[] += 1
    return provider.p
end
function SymbolicIndexingInterface.finalize_parameters_hook!(provider::BoundsCountingProvider, sym)
    push!(provider.finalized, sym)
    return nothing
end

struct BoundsCountingSolution{U, P}
    u::U
    p::P
end

SymbolicIndexingInterface.is_timeseries(::Type{<:BoundsCountingSolution}) = Timeseries()
SymbolicIndexingInterface.state_values(sol::BoundsCountingSolution) = sol.u
SymbolicIndexingInterface.parameter_values(sol::BoundsCountingSolution) = sol.p

struct CountedParameterHistory{P}
    timeseries::P
end

SymbolicIndexingInterface.is_parameter_timeseries(::Type{<:CountedParameterHistory}) = Timeseries()
function SymbolicIndexingInterface.get_parameter_timeseries_collection(provider::CountedParameterHistory)
    return provider.timeseries
end

struct IndexedBoundsProvider
    values::Vector{Int}
end

SymbolicIndexingInterface.state_values(provider::IndexedBoundsProvider, i) = provider.values[i]
SymbolicIndexingInterface.parameter_values(provider::IndexedBoundsProvider, i) = provider.values[i + 1]
function SymbolicIndexingInterface.set_state!(provider::IndexedBoundsProvider, value, i)
    return provider.values[i] = value
end
function SymbolicIndexingInterface.set_parameter!(provider::IndexedBoundsProvider, value, i)
    return provider.values[i + 1] = value
end

function inbounds_control!(v)
    value = @inbounds v[2]
    @inbounds v[2] = 4
    return value
end

@testset "Bounds counter controls" begin
    v = BoundsCountedArray([1, 2])
    checks_mode = Base.JLOptions().check_bounds
    @test v[2] == 2
    v[2] = 3
    @test v.checks[] == (checks_mode == 2 ? 0 : 2)
    v.checks[] = 0
    @test inbounds_control!(v) == 3
    @test v.data == [1, 4]
    @test v.checks[] == (checks_mode == 1 ? 2 : 0)
end

@testset "Scalar accessor bounds checks" begin
    sys = SymbolCache([:x, :y], [:a, :b], :t)
    checks_mode = Base.JLOptions().check_bounds
    @testset "inbounds = $inbounds" for inbounds in (false, true)
        expected = Int(checks_mode == 1 || (checks_mode == 0 && !inbounds))
        lookup_checks = Int(checks_mode != 2)
        @testset "$accessor, $sym" for (accessor, sym, value, which) in (
                (getp, :b, 4, :p), (getsym, :y, 2, :u), (getsym, :b, 4, :p),
            )
            provider = BoundsCountingProvider(BoundsCountedArray([1, 2]), BoundsCountedArray([3, 4]), Symbol[])
            @test accessor(sys, sym; inbounds)(provider) == value
            @test getproperty(provider, which).checks[] == expected
            @test getproperty(provider, which === :p ? :u : :p).checks[] == 0
            @test provider.state_lookups[] == (which === :u ? lookup_checks : 0)
            @test provider.parameter_lookups[] == (which === :p ? lookup_checks : 0)
        end
        @testset "$accessor, $sym" for (accessor, sym, u, p, finalized) in (
                (setp, :b, [1, 2], [3, 9], [:b]), (setsym, :y, [1, 9], [3, 4], Symbol[]),
                (setsym, :b, [1, 2], [3, 9], [:b]),
            )
            provider = BoundsCountingProvider(BoundsCountedArray([1, 2]), BoundsCountedArray([3, 4]), Symbol[])
            accessor(sys, sym; inbounds)(provider, 9)
            @test provider.u.data == u
            @test provider.p.data == p
            @test provider.u.checks[] == (sym === :y ? expected : 0)
            @test provider.p.checks[] == (sym === :b ? expected : 0)
            @test provider.state_lookups[] == (sym === :y ? lookup_checks : 0)
            @test provider.parameter_lookups[] == (sym === :b ? lookup_checks : 0)
            @test provider.finalized == finalized
        end
        p = BoundsCountedArray([3, 4])
        @test getp(sys, 2; inbounds)(p) == 4
        @test p.checks[] == expected

        provider = BoundsCountingProvider(BoundsCountedArray([1, 2]), p, Symbol[])
        p.checks[] = 0
        setp(sys, :a; inbounds, run_hook = false)(provider, 8)
        @test p.data == [8, 4]
        @test p.checks[] == expected
        @test isempty(provider.finalized)
    end

    if checks_mode != 2
        u = BoundsCountedArray([1, 2])
        p = BoundsCountedArray([3, 4])
        provider = BoundsCountingProvider(u, p, Symbol[])
        @test_throws BoundsError getsym(sys, 3; inbounds = false)(provider)
        @test_throws BoundsError getp(sys, 3; inbounds = false)(provider)
        @test_throws BoundsError setsym(sys, 3; inbounds = false)(provider, 9)
        @test_throws BoundsError setp(sys, 3; inbounds = false)(provider, 9)
        @test u.data == [1, 2]
        @test p.data == [3, 4]
        @test u.checks[] == p.checks[] == 2
        @test isempty(provider.finalized)
    end
end

@testset "Solution accessor bounds checks" begin
    sys = SymbolCache([:x, :y], [:a, :b], :t)
    checks_mode = Base.JLOptions().check_bounds
    @testset "inbounds = $inbounds" for inbounds in (false, true)
        expected = Int(checks_mode == 1 || (checks_mode == 0 && !inbounds))
        @testset "$selector" for (selector, value, accessed) in (
                (2, 20, [2]), (CartesianIndex(3), 30, [3]),
                (BitVector([true, false, true]), [10, 30], [1, 3]),
                (2:3, [20, 30], [2, 3]), (:, [10, 20, 30], [1, 2, 3]),
            )
            samples = BoundsCountedArray.([[1, 10], [2, 20], [3, 30]])
            sol = BoundsCountingSolution(samples, BoundsCountedArray([4, 5]))
            @test getsym(sys, :y; inbounds)(sol, selector) == value
            @test [u.checks[] for u in sol.u] == [i in accessed ? expected : 0 for i in 1:3]
            @test sol.p.checks[] == 0
        end
        samples = BoundsCountedArray.([[1, 10], [2, 20], [3, 30]])
        sol = BoundsCountingSolution(samples, [4, 5])
        @test getsym(sys, :y; inbounds)(sol) == [10, 20, 30]
        @test [u.checks[] for u in sol.u] == fill(expected, 3)

        sol = BoundsCountingSolution([[1, 10], [2, 20]], BoundsCountedArray([4, 5]))
        @test getp(sys, :b; inbounds)(sol, 2) == 5
        @test sol.p.checks[] == expected
    end

    if checks_mode != 2
        sol = BoundsCountingSolution([[1, 10], [2, 20]], [4, 5])
        getter = getsym(sys, :y; inbounds = true)
        for invalid in (3, CartesianIndex(3), 2:3, [1, 3], trues(3))
            @test_throws BoundsError getter(sol, invalid)
        end
        short = BoundsCountingSolution([BoundsCountedArray([1])], [4, 5])
        @test_throws BoundsError getsym(sys, :y)(short, 1)
        @test only(short.u).checks[] == 1
    end
end

@testset "Parameter history bounds checks" begin
    sys = SymbolCache(
        [:x], [:a], :t; timeseries_parameters = Dict(:a => ParameterTimeseriesIndex(1, 1)),
    )
    checks_mode = Base.JLOptions().check_bounds
    @testset "inbounds = $inbounds" for inbounds in (false, true)
        getter = getp(sys, :a; inbounds)
        p = BoundsCountedArray([9])
        @test getter(p) == 9
        @test p.checks[] == Int(checks_mode == 1 || (checks_mode == 0 && !inbounds))

        samples = BoundsCountedArray.([[7], [8]])
        timeseries = BoundsCountingSolution(samples, nothing)
        history = CountedParameterHistory(ParameterTimeseriesCollection((timeseries,), [9]))
        @test getter(history, 2) == 8
        @test samples[1].checks[] == 0
        @test samples[2].checks[] == Int(checks_mode != 2)
        if checks_mode != 2
            @test_throws BoundsError getter(history, 3)
        end
    end
end

@testset "Custom indexed provider dispatch" begin
    sys = SymbolCache([:x], [:a], :t)
    @testset "inbounds = $inbounds" for inbounds in (false, true)
        provider = IndexedBoundsProvider([1, 2])
        @test getsym(sys, :x; inbounds)(provider) == 1
        @test getp(sys, :a; inbounds)(provider) == 2
        setsym(sys, :x; inbounds)(provider, 7)
        setp(sys, :a; inbounds)(provider, 8)
        @test provider.values == [7, 8]
    end
end

@testset "Cartesian buffer bounds checks" begin
    sys = SymbolCache([:x, :y], [:a, :b], :t)
    checks_mode = Base.JLOptions().check_bounds
    idx = CartesianIndex(2, 1)
    @testset "keywords = $keywords" for keywords in (NamedTuple(), (; inbounds = false), (; inbounds = true))
        inbounds = get(keywords, :inbounds, false)
        expected = Int(checks_mode == 1 || (checks_mode == 0 && !inbounds))
        u = BoundsCountedArray([1 3; 2 4])
        p = BoundsCountedArray([5 7; 6 8])
        provider = BoundsCountingProvider(u, p, Symbol[])
        @test getsym(sys, idx; keywords...)(provider) == 2
        @test getp(sys, idx; keywords...)(provider) == 6
        @test u.checks[] == p.checks[] == expected
        setsym(sys, idx; keywords...)(provider, 9)
        setp(sys, idx; run_hook = false, keywords...)(provider, 10)
        @test u.data == [1 3; 9 4]
        @test p.data == [5 7; 10 8]
        @test u.checks[] == p.checks[] == 2 * expected
    end

    if checks_mode != 2
        invalid = CartesianIndex(1, 3)
        u = BoundsCountedArray([1 3; 2 4])
        p = BoundsCountedArray([5 7; 6 8])
        provider = BoundsCountingProvider(u, p, Symbol[])
        @test_throws BoundsError getsym(sys, invalid)(provider)
        @test_throws BoundsError getp(sys, invalid)(provider)
        @test_throws BoundsError setsym(sys, invalid)(provider, 9)
        @test_throws BoundsError setp(sys, invalid; run_hook = false)(provider, 10)
        @test u.data == [1 3; 2 4]
        @test p.data == [5 7; 6 8]
        @test u.checks[] == p.checks[] == 2
    end
end

using Test
using SymbolicIndexingInterface

struct BoundsCountedVector{T} <: AbstractVector{T}
    data::Vector{T}
    checks::Base.RefValue{Int}
end

BoundsCountedVector(data::Vector) = BoundsCountedVector(data, Ref(0))
Base.size(v::BoundsCountedVector) = size(v.data)
Base.IndexStyle(::Type{<:BoundsCountedVector}) = IndexLinear()

@inline function Base.getindex(v::BoundsCountedVector, i::Int)
    @boundscheck begin
        v.checks[] += 1
        checkbounds(v, i)
    end
    return @inbounds v.data[i]
end

@inline function Base.setindex!(v::BoundsCountedVector, value, i::Int)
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
end

SymbolicIndexingInterface.state_values(provider::BoundsCountingProvider) = provider.u
SymbolicIndexingInterface.parameter_values(provider::BoundsCountingProvider) = provider.p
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

function inbounds_control!(v)
    value = @inbounds v[2]
    @inbounds v[2] = 4
    return value
end

@testset "Bounds counter controls" begin
    v = BoundsCountedVector([1, 2])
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
        @testset "$accessor, $sym" for (accessor, sym, value, which) in (
                (getp, :b, 4, :p), (getsym, :y, 2, :u), (getsym, :b, 4, :p),
            )
            provider = BoundsCountingProvider(BoundsCountedVector([1, 2]), BoundsCountedVector([3, 4]), Symbol[])
            @test accessor(sys, sym; inbounds)(provider) == value
            @test getproperty(provider, which).checks[] == expected
            @test getproperty(provider, which === :p ? :u : :p).checks[] == 0
        end
        @testset "$accessor, $sym" for (accessor, sym, u, p, finalized) in (
                (setp, :b, [1, 2], [3, 9], [:b]), (setsym, :y, [1, 9], [3, 4], Symbol[]),
                (setsym, :b, [1, 2], [3, 9], [:b]),
            )
            provider = BoundsCountingProvider(BoundsCountedVector([1, 2]), BoundsCountedVector([3, 4]), Symbol[])
            accessor(sys, sym; inbounds)(provider, 9)
            @test provider.u.data == u
            @test provider.p.data == p
            @test provider.u.checks[] == (sym === :y ? expected : 0)
            @test provider.p.checks[] == (sym === :b ? expected : 0)
            @test provider.finalized == finalized
        end
        p = BoundsCountedVector([3, 4])
        @test getp(sys, 2; inbounds)(p) == 4
        @test p.checks[] == expected

        provider = BoundsCountingProvider(BoundsCountedVector([1, 2]), p, Symbol[])
        p.checks[] = 0
        setp(sys, :a; inbounds, run_hook = false)(provider, 8)
        @test p.data == [8, 4]
        @test p.checks[] == expected
        @test isempty(provider.finalized)
    end

    if checks_mode != 2
        u = BoundsCountedVector([1, 2])
        p = BoundsCountedVector([3, 4])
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
            samples = BoundsCountedVector.([[1, 10], [2, 20], [3, 30]])
            sol = BoundsCountingSolution(samples, BoundsCountedVector([4, 5]))
            @test getsym(sys, :y; inbounds)(sol, selector) == value
            @test [u.checks[] for u in sol.u] == [i in accessed ? expected : 0 for i in 1:3]
            @test sol.p.checks[] == 0
        end
        sol = BoundsCountingSolution([[1, 10], [2, 20]], BoundsCountedVector([4, 5]))
        @test getp(sys, :b; inbounds)(sol, 2) == 5
        @test sol.p.checks[] == expected
    end

    if checks_mode != 2
        sol = BoundsCountingSolution([[1, 10], [2, 20]], [4, 5])
        @test_throws BoundsError getsym(sys, :y; inbounds = true)(sol, 3)
    end
end

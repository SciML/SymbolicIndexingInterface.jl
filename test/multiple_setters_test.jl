using SymbolicIndexingInterface
using Test

struct SetterRecorder{S}
    sys::S
    p::Vector{Int}
    u::Vector{Int}
    writes::Vector{Int}
    state_writes::Vector{Int}
    hooks::Vector{Any}
end

SymbolicIndexingInterface.symbolic_container(prob::SetterRecorder) = prob.sys
SymbolicIndexingInterface.parameter_values(prob::SetterRecorder) = prob.p
SymbolicIndexingInterface.state_values(prob::SetterRecorder) = prob.u

function SymbolicIndexingInterface.set_parameter!(prob::SetterRecorder, val, idx)
    push!(prob.writes, idx)
    return prob.p[idx] = val
end

function SymbolicIndexingInterface.set_state!(prob::SetterRecorder, val, idx)
    push!(prob.state_writes, idx)
    return prob.u[idx] = val
end

function SymbolicIndexingInterface.finalize_parameters_hook!(prob::SetterRecorder, sym)
    return push!(prob.hooks, sym)
end

function new_recorder()
    return SetterRecorder(SymbolCache([:x], [:a, :b, :c]), [1, 2, 3], [4], Int[], Int[], Any[])
end

@testset "Nested parameter setter shapes" begin
    syms = (:a, [:b, :c])

    for invalid in ([-2], [-2, -3, -4], reshape([-2, -3], 1, 2))
        prob = new_recorder()
        setter = setp(prob, syms)
        @test_throws DimensionMismatch setter(prob, (-1, invalid))
        @test prob.p == [1, 2, 3]
        @test isempty(prob.writes)
        @test isempty(prob.hooks)
    end

    prob = new_recorder()
    proxy = ParameterIndexingProxy(prob)
    @test_throws DimensionMismatch proxy[[:a]] = [-1, -2]
    @test prob.p == [1, 2, 3]
    @test isempty(prob.writes)
    @test isempty(prob.hooks)

    prob = new_recorder()
    setp(prob, syms)(prob, (-1, [-2, -3]))
    @test prob.p == [-1, -2, -3]
    @test prob.writes == [1, 2, 3]
    @test prob.hooks == [syms]
end

@testset "Mixed state and parameter setter shapes" begin
    prob = new_recorder()
    syms = (:x, :a, [:b, :c])
    setter = setu(prob, syms)

    @test_throws DimensionMismatch setter(prob, (-4, -1, [-2, -3, -4]))
    @test prob.p == [1, 2, 3]
    @test prob.u == [4]
    @test isempty(prob.writes)
    @test isempty(prob.state_writes)
    @test isempty(prob.hooks)

    prob = new_recorder()
    setter(prob, (-4, -1, [-2, -3]))
    @test prob.p == [-1, -2, -3]
    @test prob.u == [-4]
    @test prob.writes == [1, 2, 3]
    @test prob.state_writes == [1]
    @test prob.hooks == [:a, :b, :c]
end

@testset "Multiple setter values" begin
    prob = new_recorder()
    setp(prob, [:a :b])(prob, [-1 -2])
    @test prob.p == [-1, -2, 3]
    @test prob.writes == [1, 2]

    empty!(prob.writes)
    setp(prob, [:a, :b])(prob, 42)
    @test getp(prob, [:a, :b])(prob) == [42, 42]
    @test prob.writes == [1, 2]
end

@testset "Named groups inside multiple setters" begin
    prob = new_recorder()
    setter = setu(prob, (:a, (state = :x, params = [:b, :c])))
    @test_throws DimensionMismatch setter(prob, (-1, (state = -4, params = [-2 -3])))
    @test_throws ArgumentError setter(prob, 42)
    @test_throws ArgumentError setp(prob, (param = :a,))(prob, 42)
    @test prob.p == [1, 2, 3]
    @test prob.u == [4]
    @test isempty(prob.writes)
    @test isempty(prob.hooks)

    setter(prob, (-1, (params = [-2, -3],)))
    @test prob.p == [-1, -2, -3]
    @test prob.u == [4]
    @test prob.writes == [1, 2, 3]
    @test prob.hooks == [:a, :b, :c]
end

@testset "Iterable multiple setter values" begin
    for n in (1, 3)
        prob = new_recorder()
        syms = (:a, [:b, :c])
        @test_throws DimensionMismatch setp(prob, syms)(prob, (-1, (-i for i in 2:(n + 1))))
        @test prob.p == [1, 2, 3]
        @test isempty(prob.writes)
        @test isempty(prob.hooks)
    end

    prob = new_recorder()
    syms = [:a, [:b, :c]]
    evaluated = Int[]
    values = Iterators.Stateful((push!(evaluated, i); -i) for i in 2:3)
    setp(prob, syms)(prob, [-1, values])
    @test prob.p == [-1, -2, -3]
    @test prob.writes == [1, 2, 3]
    @test prob.hooks == [syms]
    @test evaluated == [2, 3]

    prob = new_recorder()
    setp(prob, [:a, :b])(prob, (-i for i in 1:2))
    @test prob.p == [-1, -2, 3]
    @test prob.writes == [1, 2]
end

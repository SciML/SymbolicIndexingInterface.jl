using ModelingToolkit, SymbolicIndexingInterface, Test
using ModelingToolkit: t_nounits as t, D_nounits as D
using Symbolics: unwrap

@testset "Flat ModelingToolkit names" begin
    @variables x(t)[1:2] y(t)
    @named sys = System(Equation[], t, [x, y], [])
    sys = complete(sys)

    @test isequal(name_to_symbolic(sys, :x), unwrap(x))
    @test isequal(name_to_symbolic(sys, :y), unwrap(y))
end

@testset "Qualified ModelingToolkit names" begin
    @variables x(t)
    @named dynamics = System([D(x) ~ -x], t, [x], [])

    @parameters x
    @named constants = System(Equation[], t, [], [x])
    @named composed = System(Equation[], t; systems = [dynamics, constants])
    sys = complete(composed)

    @test isequal(name_to_symbolic(sys, :dynamics₊x), unwrap(dynamics.x))
    @test isequal(name_to_symbolic(sys, :constants₊x), unwrap(constants.x))
    @test name_to_symbolic(sys, :x) === nothing
    @test name_to_symbolic(sys, :dynamics₊missing) === nothing
end

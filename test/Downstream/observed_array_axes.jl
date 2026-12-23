using ModelingToolkit, SymbolicIndexingInterface
using ModelingToolkit: t_nounits as t, D_nounits as D
using ModelingToolkit.SciMLBase: build_solution

@testset "ModelingToolkit matrix observations at saved samples" begin
    @variables a(t) b(t) c(t) d(t) y(t)[1:2, 1:2]
    @parameters pa pb pc pd
    states = [a, b, c, d]
    @mtkbuild sys = ODESystem(
        [D(s) ~ s for s in states], t, states, [pa, pb, pc, pd];
        observed = vec(collect(y) .~ [a - 2pa + t c - 2pc + t; b - 2pb + t d - 2pd + t])
    )
    prob = ODEProblem(
        sys, [a => 1.0, b => 4.0, c => 3.0, d => 10.0], (0.0, 1.0),
        [pa => 2.0, pb => 3.0, pc => 2.0, pd => 4.0]
    )
    second = copy(prob.u0)
    second[variable_index(sys, a)] = 2.0
    second[variable_index(sys, b)] = 8.0
    second[variable_index(sys, c)] = 6.0
    second[variable_index(sys, d)] = 9.0
    sol = build_solution(prob, nothing, [0.0, 1.0], [prob.u0, second])

    getter = getu(sys, y)
    @test getter(sol) == [[-3 -1; -2 2], [-1 3; 3 2]]
    @test getter(sol, 2) == [-1 3; 3 2]
end

using SymbolicIndexingInterface, Enzyme, Test

struct SavedSolution
    u::Vector{Vector{Float64}}
    p::Vector{Float64}
end
const saved_times = [0.0, 1.0, 2.0]
const model = SymbolCache([:x, :y], [:a, :b], :t)
SymbolicIndexingInterface.symbolic_container(::SavedSolution) = model
SymbolicIndexingInterface.is_timeseries(::Type{SavedSolution}) = Timeseries()
SymbolicIndexingInterface.state_values(s::SavedSolution) = s.u
SymbolicIndexingInterface.parameter_values(s::SavedSolution) = s.p
SymbolicIndexingInterface.current_time(::SavedSolution) = saved_times

# `sol[sym]` makes its getter where it is called, so Enzyme sees `getsym` too.
function read_states(u, p)
    sol = SavedSolution(u, p)
    return sum(state -> sum(abs2, state), getsym(sol, [:x, :y])(sol))
end
function read_observed(u, p)
    sol = SavedSolution(u, p)
    return sum(abs2, getsym(sol, :(a * x))(sol))
end

@testset "gradient through a getter made in the loss" begin
    u = [[1.0, 2.0], [3.0, 4.0], [5.0, 6.0]]
    p = [7.0, 8.0]
    mode = set_runtime_activity(Reverse)
    @test Enzyme.gradient(mode, read_states, u, p) == (2 .* u, [0.0, 0.0])
    # The loss is `a^2 * sum(abs2, x)` with `a = 7` and `x = [1, 3, 5]`.
    @test Enzyme.gradient(mode, read_observed, u, p) ==
        ([[98.0, 0.0], [294.0, 0.0], [490.0, 0.0]], [490.0, 0.0])
end

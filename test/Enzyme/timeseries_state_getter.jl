using SymbolicIndexingInterface, Enzyme, Test

struct SavedStates
    u::Vector{Vector{Float64}}
    t::Vector{Float64}
end
SymbolicIndexingInterface.is_timeseries(::Type{SavedStates}) = Timeseries()
SymbolicIndexingInterface.state_values(s::SavedStates) = s.u
SymbolicIndexingInterface.current_time(s::SavedStates) = s.t

const times = [0.0, 1.0, 2.0]
const get_y = getsym(SymbolCache([:x, :y], [], :t), :y)

# `@noinline` keeps the getter in a function of its own. Enzyme compiles the broadcast
# form of the getter when it is inlined into the loss.
@noinline saved_y(u) = get_y(SavedStates(u, times))
@noinline saved_y(u, i) = get_y(SavedStates(u, times), i)

@testset "gradient through a state read at saved times" begin
    u = [[1.0, 2.0], [3.0, 4.0], [5.0, 6.0]]
    mode = set_runtime_activity(Reverse)
    @test Enzyme.gradient(mode, u -> sum(abs2, saved_y(u)), u)[1] ==
        [[0.0, 4.0], [0.0, 8.0], [0.0, 12.0]]
    @test Enzyme.gradient(mode, u -> sum(abs2, saved_y(u, 2:3)), u)[1] ==
        [[0.0, 0.0], [0.0, 8.0], [0.0, 12.0]]
end

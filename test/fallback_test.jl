using SymbolicIndexingInterface
using Test

struct Wrapper{W}
    wrapped::W
end

SymbolicIndexingInterface.symbolic_container(w::Wrapper) = w.wrapped

sc = SymbolCache([:x, :y, :z], [:a, :b], [:t])
sys = Wrapper(sc)

all_syms = [:x, :y, :z, :a, :b, :t]
@test is_variable.((sys,), all_syms) == is_variable.((sc,), all_syms)
@test variable_index.((sys,), all_syms) == variable_index.((sc,), all_syms)
@test is_parameter.((sys,), all_syms) == is_parameter.((sc,), all_syms)
@test parameter_index.((sys,), all_syms) == parameter_index.((sc,), all_syms)
@test is_independent_variable.((sys,), all_syms) ==
    is_independent_variable.((sc,), all_syms)
@test is_observed.((sys,), all_syms) == is_observed.((sc,), all_syms)
@test is_time_dependent(sys) == is_time_dependent(sc)
@test constant_structure(sys) == constant_structure(sc)
@test variable_symbols(sys) == variable_symbols(sc)
@test parameter_symbols(sys) == parameter_symbols(sc)
@test independent_variable_symbols(sys) == independent_variable_symbols(sc)
@test all_variable_symbols(sys) == variable_symbols(sc)
@test all_symbols(sys) == all_symbols(sc)

struct LookupAliasProvider end

SymbolicIndexingInterface.all_symbols(::LookupAliasProvider) = [:x]
function SymbolicIndexingInterface.name_to_symbolic(::LookupAliasProvider, name::Symbol)
    return name === :alias ? :x : nothing
end

mutable struct LookupSymbol
    const name::Symbol
    const role::Symbol
end

function Base.isequal(left::LookupSymbol, right::LookupSymbol)
    return left.name === right.name && left.role === right.role
end
Base.hash(value::LookupSymbol, h::UInt) = hash((value.name, value.role), h)

SymbolicIndexingInterface.symbolic_type(::Type{LookupSymbol}) = ScalarSymbolic()
SymbolicIndexingInterface.hasname(::LookupSymbol) = true
SymbolicIndexingInterface.getname(sym::LookupSymbol) = sym.name

struct LookupProvider{S}
    symbols::S
end

SymbolicIndexingInterface.symbolic_container(provider::LookupProvider) = provider
SymbolicIndexingInterface.all_symbols(provider::LookupProvider) = provider.symbols

@testset "Name lookup fallback" begin
    provider = LookupAliasProvider()
    @test name_to_symbolic(provider, :alias) === :x
    @test name_to_symbolic(Wrapper(provider), :alias) === :x
    @test name_to_symbolic(Wrapper(provider), :x) === nothing
    @test name_to_symbolic(sys, :a) === :a

    unknown = LookupSymbol(:x, :unknown)
    parameter = LookupSymbol(:x, :parameter)
    @test name_to_symbolic(LookupProvider([:(x + 1), unknown, unknown]), :x) === unknown

    duplicate = LookupSymbol(:x, :unknown)
    @test duplicate !== unknown
    @test isequal(duplicate, unknown)
    @test name_to_symbolic(LookupProvider([unknown, duplicate]), :x) === unknown

    message = ArgumentError("Multiple symbolic values have the name :x.")
    @test_throws message name_to_symbolic(LookupProvider([unknown, parameter]), :x)
    @test_throws message name_to_symbolic(LookupProvider([parameter, unknown]), :x)
end

using SymbolicIndexingInterface
using StaticArrays
using SparseArrays

sys = SymbolCache([:x, :y, :z], [:a, :b, :c], :t)

for (buf, newbuf, idxs, vals) in [
        # standard operation
        ([1.0, 2.0, 3.0], [2.0, 3.0, 4.0], [:x, :y, :z], [2.0, 3.0, 4.0]),
        # buffer type "demotion"
        ([1.0, 2.0, 3.0], [2, 2, 3], [:x], [2]),
        # buffer type promotion
        ([1, 2, 3], [2.0, 2.0, 3.0], [:x], [2.0]),
        # value type promotion
        ([1, 2, 3], [2.0, 3.0, 4.0], [:x, :y, :z], Real[2, 3.0, 4.0]),
        # standard operation
        ([1.0, 2.0, 3.0], [2.0, 3.0, 4.0], [:a, :b, :c], [2.0, 3.0, 4.0]),
        # buffer type "demotion"
        ([1.0, 2.0, 3.0], [2, 2, 3], [:a], [2]),
        # buffer type promotion
        ([1, 2, 3], [2.0, 2.0, 3.0], [:a], [2.0]),
        # value type promotion
        ([1, 2, 3], [2, 3.0, 4.0], [:a, :b, :c], Real[2, 3.0, 4.0]),
        # skip non-parameters
        ([1, 2, 3], [2.0, 3.0, 3.0], [:a, :b, :(a + b)], [2.0, 3.0, 5.0]),
    ]
    @test_deprecated remake_buffer(sys, buf, Dict(idxs .=> vals))
    for varmap in [Dict(idxs .=> vals), Dict{Any, Any}(idxs .=> vals)]
        _newbuf = remake_buffer(sys, buf, keys(varmap), values(varmap))
        @test _newbuf != buf
        @test newbuf == _newbuf
        @test typeof(newbuf) == typeof(_newbuf)
    end
    for arrType in [Vector, SVector{3}, MVector{3}, SizedVector{3}]
        buf = arrType(buf)
        newbuf = arrType(newbuf)
        _newbuf = remake_buffer(sys, buf, idxs, vals)

        @test _newbuf != buf # should not alias
        @test newbuf == _newbuf # test values
        @test typeof(newbuf) == typeof(_newbuf) # ensure appropriate type
    end
end

for (buf, newbuf, idxs, vals) in [
        # standard operation
        ((1.0, 2.0, 3.0), (2.0, 3.0, 4.0), [:a, :b, :c], [2.0, 3.0, 4.0]),
        # buffer type "demotion"
        ((1.0, 2.0, 3.0), (2, 3, 4), [:a, :b, :c], [2, 3, 4]),
        # buffer type promotion
        ((1, 2, 3), (2.0, 3.0, 4.0), [:a, :b, :c], [2.0, 3.0, 4.0]),
        # value type promotion
        ((1, 2, 3), (2, 3.0, 4.0), [:a, :b, :c], Real[2, 3.0, 4.0]),
        # standard operation
        ((1.0, 2.0, 3.0), (2.0, 3.0, 4.0), [:x, :y, :z], [2.0, 3.0, 4.0]),
        # buffer type "demotion"
        ((1.0, 2.0, 3.0), (2, 3, 4), [:x, :y, :z], [2, 3, 4]),
        # buffer type promotion
        ((1, 2, 3), (2.0, 3.0, 4.0), [:x, :y, :z], [2.0, 3.0, 4.0]),
        # value type promotion
        ((1, 2, 3), (2, 3.0, 4.0), [:x, :y, :z], Real[2, 3.0, 4.0]),
        # skip non-variables
        ([1, 2, 3], [2.0, 3.0, 3.0], [:x, :y, :(x + y)], [2.0, 3.0, 5.0]),
    ]
    @test_deprecated remake_buffer(sys, buf, Dict(idxs .=> vals))
    for varmap in [Dict(idxs .=> vals), Dict{Any, Any}(idxs .=> vals)]
        _newbuf = remake_buffer(sys, buf, keys(varmap), values(varmap))
        @test newbuf == _newbuf
        @test typeof(newbuf) == typeof(_newbuf)
    end
    _newbuf = remake_buffer(sys, buf, idxs, vals)
    @test newbuf == _newbuf # test values
    @test typeof(newbuf) == typeof(_newbuf) # ensure appropriate type
end

@test isnothing(remake_buffer(sys, nothing, [], []))

@testset "`remake_buffer` without replacements: $arrType" for arrType in
    [Vector, SVector{3}, MVector{3}, SizedVector{3}]

    buf = arrType([1.0, 2.0, 3.0])
    newbuf = remake_buffer(sys, buf, [], [])
    @test newbuf == buf
    @test typeof(newbuf) == typeof(buf)
    @test arrType <: SVector || newbuf !== buf # should not alias
end

@testset "`remake_buffer` with `Dict`" begin
    sys = nothing
    buf = Dict("a" => 1, "b" => 2)
    buf2 = remake_buffer(sys, buf, collect(keys(buf)), collect(values(buf)))
    @test isequal(buf, buf2)
    buf2 = remake_buffer(sys, buf, keys(buf), values(buf))
    @test isequal(buf, buf2)
end

struct UnsupportedRemakeBuffer
    v::Vector{Float64}
end

struct DictOnlyRemakeBuffer
    v::Vector{Float64}
end

struct NarrowDictOnlyRemakeBuffer
    v::Vector{Float64}
end

function _dict_only_remake(sys, oldbuffer, vals::Dict)
    newv = copy(oldbuffer.v)
    for (k, val) in vals
        i = variable_index(sys, k)
        i === nothing || (newv[i] = val)
    end
    return typeof(oldbuffer)(newv)
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::DictOnlyRemakeBuffer, vals::Dict
    )
    return _dict_only_remake(sys, oldbuffer, vals)
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::NarrowDictOnlyRemakeBuffer, vals::Dict{Symbol, Float64}
    )
    return _dict_only_remake(sys, oldbuffer, vals)
end

@testset "`remake_buffer` unsupported buffer types" begin
    sys = SymbolCache([:x, :y, :z], [:a, :b, :c], :t)
    nt_err = @test_throws ArgumentError remake_buffer(
        sys, (x = 1.0, y = 2.0, z = 3.0), [:x], [9.0]
    )
    @test occursin("NamedTuple", sprint(showerror, nt_err.value))
    @test occursin("remake_buffer", sprint(showerror, nt_err.value))

    custom_err = @test_throws ArgumentError remake_buffer(
        sys, UnsupportedRemakeBuffer([1.0, 2.0, 3.0]), [:x], [9.0]
    )
    @test occursin("UnsupportedRemakeBuffer", sprint(showerror, custom_err.value))
    @test occursin("remake_buffer", sprint(showerror, custom_err.value))
end

struct NestedInnerRemakeBuffer
    v::Vector{Float64}
end

struct NestedOuterRemakeBuffer
    a::NestedInnerRemakeBuffer
    v::Vector{Float64}
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::NestedInnerRemakeBuffer, vals::Dict
    )
    return _dict_only_remake(sys, oldbuffer, vals)
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::NestedOuterRemakeBuffer, vals::Dict
    )
    inner = remake_buffer(sys, oldbuffer.a, collect(keys(vals)), collect(values(vals)))
    newv = copy(oldbuffer.v)
    for (k, val) in vals
        i = variable_index(sys, k)
        i === nothing || (newv[i] = val)
    end
    return NestedOuterRemakeBuffer(inner, newv)
end

struct OneAtATimeRemakeBuffer
    v::Vector{Float64}
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::OneAtATimeRemakeBuffer, vals::Dict
    )
    if length(vals) == 1
        return _dict_only_remake(sys, oldbuffer, vals)
    end
    k1 = first(keys(vals))
    buf = remake_buffer(sys, oldbuffer, [k1], [vals[k1]])
    rest_ks = [k for k in keys(vals) if k !== k1]
    rest_vs = [vals[k] for k in rest_ks]
    return remake_buffer(sys, buf, rest_ks, rest_vs)
end

struct IsbitsRemakeBuffer
    x::Float64
    y::Float64
    z::Float64
end

function SymbolicIndexingInterface.remake_buffer(
        sys, oldbuffer::IsbitsRemakeBuffer, vals::Dict
    )
    if length(vals) == 1
        k, v = only(pairs(vals))
        x, y, z = oldbuffer.x, oldbuffer.y, oldbuffer.z
        if k === :x || k === 1
            x = v
        elseif k === :y || k === 2
            y = v
        elseif k === :z || k === 3
            z = v
        end
        return IsbitsRemakeBuffer(x, y, z)
    end
    k1 = first(keys(vals))
    buf = remake_buffer(sys, oldbuffer, [k1], [vals[k1]])
    rest_ks = [k for k in keys(vals) if k !== k1]
    rest_vs = [vals[k] for k in rest_ks]
    return remake_buffer(sys, buf, rest_ks, rest_vs)
end

@testset "`remake_buffer` Dict-only implementer" begin
    sys = SymbolCache([:x, :y, :z], [:a, :b, :c], :t)
    buf = DictOnlyRemakeBuffer([1.0, 2.0, 3.0])
    newbuf = remake_buffer(sys, buf, [:y], [7.0])
    @test newbuf isa DictOnlyRemakeBuffer
    @test newbuf.v == [1.0, 7.0, 3.0]

    narrow = NarrowDictOnlyRemakeBuffer([1.0, 2.0, 3.0])
    newnarrow = remake_buffer(sys, narrow, [:y], [7.0])
    @test newnarrow isa NarrowDictOnlyRemakeBuffer
    @test newnarrow.v == [1.0, 7.0, 3.0]

    nested = NestedOuterRemakeBuffer(
        NestedInnerRemakeBuffer([1.0, 2.0, 3.0]), [1.0, 2.0, 3.0]
    )
    newnested = remake_buffer(sys, nested, [:y], [7.0])
    @test newnested isa NestedOuterRemakeBuffer
    @test newnested.a.v == [1.0, 7.0, 3.0]
    @test newnested.v == [1.0, 7.0, 3.0]

    one = remake_buffer(
        sys, OneAtATimeRemakeBuffer([1.0, 2.0, 3.0]), [:x, :y], [9.0, 8.0]
    )
    @test one isa OneAtATimeRemakeBuffer
    @test one.v == [9.0, 8.0, 3.0]

    isbits_changed = remake_buffer(
        sys, IsbitsRemakeBuffer(1.0, 2.0, 3.0), [:x, :y], [9.0, 8.0]
    )
    @test isbits_changed == IsbitsRemakeBuffer(9.0, 8.0, 3.0)
    isbits_equal_peel = remake_buffer(
        sys, IsbitsRemakeBuffer(1.0, 2.0, 3.0), [:x, :y], [1.0, 8.0]
    )
    @test isbits_equal_peel == IsbitsRemakeBuffer(1.0, 8.0, 3.0)
end

@testset "`remake_buffer` replaces a non-integer value with an integer" begin
    sys = SymbolCache([:x], [:a], :t)
    for idx in [:x, :a]
        newbuf = remake_buffer(sys, [7.1], [idx], [6])
        @test newbuf == [6]
        @test newbuf isa Vector{Float64}
    end
end

@testset "`remake_buffer` inserts into sparse buffers" begin
    sys = SymbolCache([:x], [:a])
    for (buf, val) in [
            (sparsevec([2], [2.0], 3), 5.0),
            (sparse([2], [1], [2.0], 2, 2), 5.0),
            (sparse([2], [1], [2], 2, 2), 5.0f0),
        ]
        original = copy(buf)
        newbuf = remake_buffer(sys, buf, (:x,), (val,))
        @test newbuf isa Union{SparseVector, SparseMatrixCSC}
        @test eltype(newbuf) == typeof(val)
        @test newbuf[1] == 5
        @test newbuf[2] == 2
        @test nnz(newbuf) == 2
        @test buf == original
    end
end

mutable struct CountingBuffer{T} <: AbstractVector{T}
    data::Vector{T}
    updates::Int
end
Base.size(b::CountingBuffer) = size(b.data)
Base.getindex(b::CountingBuffer, i::Int) = b.data[i]
Base.setindex!(b::CountingBuffer, v, i::Int) = setindex!(b.data, v, i)
Base.similar(b::CountingBuffer, ::Type{T}) where {T} = CountingBuffer(Vector{T}(undef, length(b)), 0)
function SymbolicIndexingInterface.set_parameter!(b::CountingBuffer, val, idx)
    b.data[idx] = val
    return b.updates += 1
end

@testset "`remake_buffer` calls custom setters on the result" begin
    sys = SymbolCache([:x], [:a])
    buf = CountingBuffer([1.0, 2.0], 0)
    newbuf = remake_buffer(sys, buf, (:a,), (3.0,))
    @test newbuf isa CountingBuffer{Float64}
    @test newbuf == [3.0, 2.0]
    @test newbuf.updates == 1
    @test buf.updates == 0
end

@testset "`remake_buffer` widening with single-pass indices" begin
    sys = SymbolCache([:x])
    buf = sparsevec([7.1, 2.0])
    newbuf = remake_buffer(sys, buf, Iterators.Stateful([:x]), (6,))
    @test newbuf isa SparseVector{Float64}
    @test newbuf == [6, 2]
    @test buf == [7.1, 2.0]
end

@testset "`remake_buffer` widening with a mask index" begin
    sys = SymbolCache(Dict(:x => BitVector([true, false, true])))
    newbuf = remake_buffer(sys, [7.1, 2.0, 9.1], (:x,), ([6, 8],))
    @test newbuf isa Vector{Float64}
    @test newbuf == [6, 2, 8]
end

mutable struct ChangeCountingBuffer{T} <: AbstractVector{T}
    data::Vector{T}
    changes::Int
end
Base.size(b::ChangeCountingBuffer) = size(b.data)
Base.getindex(b::ChangeCountingBuffer, i::Int) = b.data[i]
Base.setindex!(b::ChangeCountingBuffer, v, i::Int) = setindex!(b.data, v, i)
Base.similar(b::ChangeCountingBuffer, ::Type{T}) where {T} = ChangeCountingBuffer(zeros(T, length(b)), 0)
function SymbolicIndexingInterface.set_parameter!(b::ChangeCountingBuffer, val, idx)
    if idx == 1 && b.data[idx] != val
        b.changes += 1
    end
    return b.data[idx] = val
end

@testset "`remake_buffer` widening keeps old values" begin
    sys = SymbolCache([:x], [:a, :b])
    buf = ChangeCountingBuffer([7.0, 2.1], 0)
    newbuf = remake_buffer(sys, buf, (:a, :b), (7, 6))
    @test newbuf == [7, 6]
    @test newbuf.changes == 0
end

@testset "`remake_buffer` with single-pass values" begin
    sys = SymbolCache([:x, :y])
    for idxs in ((:x,), Iterators.Stateful([:x]))
        buf = [7.1, 2.0]
        newbuf = remake_buffer(sys, buf, idxs, Iterators.Stateful(BigInt[6]))
        @test isassigned(newbuf, 1)
        @test newbuf == BigInt[6, 2]
        @test buf == [7.1, 2.0]
    end
end

@testset "`remake_buffer` widening with `missing`" begin
    sys = SymbolCache([:x, :y])
    buf = Union{Missing, Int}[missing, 2]
    newbuf = remake_buffer(sys, buf, (:x,), (6,))
    @test newbuf == [6, 2]
    @test eltype(newbuf) == Union{Missing, Int}
    @test isequal(buf, [missing, 2])
    newbuf = remake_buffer(sys, Union{Missing, Int}[2, missing], (:x,), (6,))
    @test isequal(newbuf, [6, missing])
end

@testset "`remake_buffer` widening keeps sparsity" begin
    sys = SymbolCache([:x])
    for (buf, val) in [
            (sparsevec([1, 3], [7.1, 2.0], 100), BigInt(6)),
            (sparsevec([1, 3], Union{Missing, Float64}[missing, 2.0], 100), BigFloat(6)),
        ]
        newbuf = remake_buffer(sys, buf, (:x,), (val,))
        @test nnz(newbuf) == 2
        @test newbuf[1] == 6
        @test newbuf[3] == 2
    end
end

@testset "`remake_buffer` widening abstract buffers" begin
    sys = SymbolCache([:x, :y])
    newbuf = remake_buffer(sys, Real[2, pi], (:x,), (6,))
    @test newbuf == Real[6, pi]
end

@testset "`remake_buffer` with integer selectors and sparse mappings" begin
    for dict in (Dict, IdDict)
        vars = dict(Symbol(:x, i) => i for i in 1:2:255)
        params = dict(:p => 2)
        sys = SymbolCache(vars, params)
        buf = zeros(256)
        idxs = [1, 2, 3, 4, 5, 6, 7, 7, 0, 257, typemax(Int), 258:262...]
        vals = collect(1.0:length(idxs))
        expected = copy(buf)
        expected[[1, 2, 3, 5, 7]] .= [1, 2, 3, 5, 8]
        @test remake_buffer(sys, buf, idxs, vals) == expected
        @test iszero(buf)

        vars[:x1] = 4
        params[:p] = 6
        expected[[1, 2, 4, 6]] .= [0, 0, 4, 6]
        @test remake_buffer(sys, buf, idxs, vals) == expected
        @test remake_buffer(sys, buf, Int[], vals) == buf

        vars[:x1] = typemax(Int)
        @test_throws BoundsError remake_buffer(sys, buf, idxs, vals)
    end
end

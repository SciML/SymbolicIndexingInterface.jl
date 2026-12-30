"""
    remake_buffer(indp, oldbuffer, idxs, vals)

Return a copy of the buffer `oldbuffer` with at (optionally symbolic) indexes `idxs`
replaced by corresponding values from `vals`. Both `idxs` and `vals` must be iterables of
the same length. `idxs` may contain symbolic variables whose index in the buffer is
determined using `indp`. The types of values in `vals` may not match the types of values
stored at the corresponding indexes in the buffer, in which case the type of the buffer
should be promoted accordingly. In general, this method should attempt to preserve the
types of values stored in `vals` as much as possible. Types can be promoted for
type-stability, to maintain performance. The returned buffer should be of the same type
(ignoring type-parameters) as `oldbuffer`.

This method is already implemented for `oldbuffer::AbstractArray` and `oldbuffer::Tuple`,
and supports static arrays as well.

The deprecated version of this method which takes a `Dict` mapping symbols to values
instead of `idxs` and `vals` will dispatch to the new method. In addition, if no
4-arg `remake_buffer` method exists for the buffer type, the generic 4-arg fallback
calls `remake_buffer(sys, oldbuffer, Dict(idxs .=> vals))` so packages that only
implemented the deprecated 3-arg `Dict` API still work. If that call reaches SII's
own deprecated `Dict` catch-all with the same buffer and `Dict` object the fallback
just built (no applicable 3-arg method for the buffer), an `ArgumentError` is thrown
naming the buffer type instead of recursing.

Note that the new method signature allows `idxs` to be indexes, instead of requiring
that they be symbolic variables. Thus, any type which implements the new method must
also support indexes in `idxs`.
"""
function remake_buffer(sys, oldbuffer::AbstractArray, idxs, vals)
    # `similar` can change an `MArray` into a `SizedArray` for nonconcrete element types.
    if ArrayInterface.ismutable(oldbuffer) && !isa(oldbuffer, MArray)
        # `vals` is read more than once, and may be a single-pass iterator
        if !(vals isa Union{Tuple, AbstractArray})
            vals = collect(vals)
        end
        elT = isempty(vals) ? eltype(oldbuffer) : Union{}
        for val in vals
            if val isa AbstractArray
                valT = eltype(val)
            else
                valT = typeof(val)
            end
            elT = promote_type(elT, valT)
        end

        newbuffer = _copy_for_remake(oldbuffer, elT)
        newT = eltype(newbuffer)
        if _remake_integer_indices!(sys, newbuffer, idxs, vals)
            return newbuffer
        end
        for (k, v) in zip(idxs, vals)
            is_variable(sys, k) || is_parameter(sys, k) || continue
            if v isa AbstractArray
                v = convert.(newT, v)
            else
                v = convert(newT, v)
            end
            setsym(sys, k)(newbuffer, v)
        end
    else
        mutbuffer = remake_buffer(sys, collect(oldbuffer), idxs, vals)
        newbuffer = similar_type(oldbuffer, eltype(mutbuffer))(mutbuffer)
    end
    return newbuffer
end

_remake_integer_indices!(sys, buffer, idxs, vals) = false

# Only snapshot ordinary integer mappings and inputs without custom iteration,
# conversion, or setter callbacks. The snapshot is rebuilt for every remake.
@inline function _remake_integer_indices!(
        sys::SymbolCache{<:Union{Nothing, Dict{<:Any, Int}}, <:Union{Nothing, Dict{<:Any, Int}}},
        buffer::Array{<:MachineNumber},
        idxs::Union{Array{Int}, Tuple{Vararg{Int}}, UnitRange{Int}, StepRange{Int, Int}},
        vals::Union{Array{<:MachineNumber}, Tuple{Vararg{MachineNumber}}}
    )
    min(length(idxs), length(vals)) >= 16 || return false
    vars = sys.variables
    params = sys.parameters
    n = (vars === nothing ? 0 : length(vars)) + (params === nothing ? 0 : length(params))
    n >= 128 || return false

    _remake_integer_indices!(buffer, idxs, vals, vars, params, n)
    return true
end

@noinline function _remake_integer_indices!(buffer, idxs, vals, vars, params, n)
    indices = Set{Int}()
    sizehint!(indices, n)
    vars === nothing || union!(indices, values(vars))
    params === nothing || union!(indices, values(params))
    for (k, v) in zip(idxs, vals)
        k in indices || continue
        buffer[k] = v
    end
    return nothing
end

# Copy `oldbuffer` into a buffer of element type `T`. If an old value does not fit,
# even one which is about to be replaced, widen the element type to hold it.
function _copy_for_remake(oldbuffer, ::Type{T}) where {T}
    newbuffer = similar(oldbuffer, T)
    if eltype(oldbuffer) === T
        copyto!(newbuffer, oldbuffer)
        return newbuffer
    end
    try
        copyto!(newbuffer, oldbuffer)
        return newbuffer
    catch err
        err isa Union{InexactError, MethodError} || rethrow()
    end
    widebuffer = similar(oldbuffer, promote_type(T, eltype(oldbuffer)))
    copyto!(widebuffer, oldbuffer)
    return widebuffer
end

# We don't support `Dict`s as value providers. If we get a `Dict`,
# assume it is non-symbolic.
function remake_buffer(sys, oldbuffer::Dict, idxs, vals)
    return Dict(idxs .=> vals)
end

remake_buffer(sys, ::Nothing, idxs, vals) = nothing

const _REMAKE_BUFFER_DICT_FALLBACK = :__SII_remake_buffer_dict_fallback__

function remake_buffer(sys, oldbuffer, idxs, vals)
    # Forward to the deprecated 3-arg Dict method for implementers that only define it.
    # Mark the exact (buffer, Dict) pair so SII's catch-all can detect self-recursion.
    d = Dict(idxs .=> vals)
    return task_local_storage(_REMAKE_BUFFER_DICT_FALLBACK, (oldbuffer, d)) do
        remake_buffer(sys, oldbuffer, d)
    end
end

mutable struct TupleRemakeWrapper
    t::Tuple
end

function set_parameter!(sys::TupleRemakeWrapper, val, idx)
    tp = sys.t
    @reset tp[idx] = val
    return sys.t = tp
end

function set_state!(sys::TupleRemakeWrapper, val, idx)
    tp = sys.t
    @reset tp[idx] = val
    return sys.t = tp
end

function remake_buffer(sys, oldbuffer::Tuple, idxs, vals)
    wrap = TupleRemakeWrapper(oldbuffer)
    for (idx, val) in zip(idxs, vals)
        setsym(sys, idx)(wrap, val)
    end
    return wrap.t
end

function remake_buffer(sys, oldbuffer, vals::Dict)
    marker = get(task_local_storage(), _REMAKE_BUFFER_DICT_FALLBACK, nothing)
    if marker !== nothing && marker[1] === oldbuffer && marker[2] === vals
        throw(
            ArgumentError(
                "no applicable `remake_buffer` method for buffer type $(typeof(oldbuffer)); define a method `remake_buffer(::Any, ::$(typeof(oldbuffer)), idxs, vals)`"
            )
        )
    end
    Base.depwarn(
        "`remake_buffer(sys, oldbuffer, vals::Dict)` is deprecated, use `remake_buffer(sys, oldbuffer, keys(vals), values(vals))` instead.",
        :remake_buffer,
    )
    return remake_buffer(sys, oldbuffer, keys(vals), values(vals))
end

@deprecate remake_buffer(sys, oldbuffer::Tuple, vals::Dict) remake_buffer(
    sys, oldbuffer, keys(vals), values(vals)
)

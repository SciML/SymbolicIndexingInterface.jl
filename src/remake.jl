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
        elT = Union{}
        for val in vals
            if val isa AbstractArray
                valT = eltype(val)
            else
                valT = typeof(val)
            end
            elT = promote_type(elT, valT)
        end

        newbuffer = similar(oldbuffer, elT)
        if eltype(oldbuffer) === elT
            copyto!(newbuffer, oldbuffer)
        else
            newbuffer, idxs = _copy_for_remake!(newbuffer, oldbuffer, sys, idxs, vals)
        end
        for (k, v) in zip(idxs, vals)
            is_variable(sys, k) || is_parameter(sys, k) || continue
            if v isa AbstractArray
                v = elT.(v)
            else
                v = elT(v)
            end
            setsym(sys, k)(newbuffer, v)
        end
    else
        mutbuffer = remake_buffer(sys, collect(oldbuffer), idxs, vals)
        newbuffer = similar_type(oldbuffer, eltype(mutbuffer))(mutbuffer)
    end
    return newbuffer
end

# Copy into a buffer with a different element type. Also returns the indices to apply,
# since recovering from a conversion error reads them twice.
function _copy_for_remake!(newbuffer, oldbuffer, sys, idxs, vals)
    try
        copyto!(newbuffer, oldbuffer)
        return newbuffer, idxs
    catch err
        _is_conversion_error(err, eltype(newbuffer)) || rethrow()
    end
    # `idxs` may be a single-pass iterator
    indices = collect(idxs)
    newbuffer = similar(oldbuffer, eltype(newbuffer))
    _copy_convertible!(newbuffer, oldbuffer, sys, indices, vals)
    return newbuffer, indices
end

# Whether `err` means that a value cannot be converted to `T`
function _is_conversion_error(err, T)
    err isa InexactError && return true
    return err isa MethodError && err.f === convert && first(err.args) === T
end

# Copy every element which converts. Only replaced elements may fail to.
function _copy_convertible!(newbuffer, oldbuffer, sys, idxs, vals)
    T = eltype(newbuffer)
    linear = LinearIndices(oldbuffer)
    replaced = Set{Int}()
    # only indices which are paired with a value get replaced
    for (k, _) in zip(idxs, vals)
        i = if is_variable(sys, k)
            variable_index(sys, k)
        elseif is_parameter(sys, k)
            parameter_index(sys, k)
        else
            continue
        end
        # `i` may be a scalar index, a collection of indices or a mask
        union!(replaced, linear[i])
    end
    for j in eachindex(IndexLinear(), oldbuffer)
        x = oldbuffer[j]
        converted = try
            convert(T, x)
        catch err
            _is_conversion_error(err, T) && j in replaced || rethrow()
            continue
        end
        newbuffer[j] = converted
    end
    return newbuffer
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

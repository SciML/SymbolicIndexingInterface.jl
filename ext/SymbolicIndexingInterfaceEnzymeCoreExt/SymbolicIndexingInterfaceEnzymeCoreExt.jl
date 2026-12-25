module SymbolicIndexingInterfaceEnzymeCoreExt

using EnzymeCore: EnzymeRules
using SymbolicIndexingInterface: getp, getsym, is_parameter, is_timeseries_parameter

# These work with the names in a model, not with its numbers. `sol[sym]` calls them where
# it is read, so Enzyme would compile the lookup of a name with the loss, which can fail.
EnzymeRules.inactive(::typeof(getsym), args...) = nothing
EnzymeRules.inactive(::typeof(getp), args...) = nothing
EnzymeRules.inactive(::typeof(is_parameter), args...) = nothing
EnzymeRules.inactive(::typeof(is_timeseries_parameter), args...) = nothing

end

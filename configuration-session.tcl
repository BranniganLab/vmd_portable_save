# Single active configuration registry; sourcing definitions preserves existing state.
namespace eval ::portable_session {}

# Register a successful load's catalog, normalized views, VMD mapping, policy, and directory.
# Replace only the cached configuration; never delete or alter any molecules.
proc ::portable_session::register {catalog views mapping policy directory} {
    variable active
    set active [dict create catalog $catalog views $views mapping $mapping policy $policy directory $directory]
}

# Return the active configuration record, or the existing no-configuration argument error.
# No molecule-liveness or schema checks are added at this boundary.
proc ::portable_session::current {} {
    variable active
    if {![info exists active]} {
        ::portable_common::fail ARGUMENT "No full configuration has been loaded."
    }
    return $active
}

# Return the active configuration's catalog in its original order without querying VMD.
proc ::portable_session::catalog {} {
    return [dict get [current] catalog]
}

# Apply a cached view by ID using the registered mapping and compatibility policy.
# Return the existing structured switch result; propagate errors without rolling back
# appearance or replacing the registry. Stale mappings retain their existing behavior.
proc ::portable_session::show {id} {
    set active [current]
    if {[dict exists $active views $id]} {
        set diagnostics {}
        ::portable_load::apply_view [dict get $active views $id] [dict get $active mapping] \
            [dict get $active policy] diagnostics
        return [dict create directory [dict get $active directory] view $id \
            views [dict keys [dict get $active views]] molecules [dict get $active mapping] diagnostics $diagnostics]
    }
    ::portable_common::fail ARGUMENT "Unknown view '$id'. Available views: [dict keys [dict get $active views]]."
}

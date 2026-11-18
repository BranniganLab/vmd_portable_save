# Repository bootstrap; generated loaders embed these definitions instead.
namespace eval ::portable_startup {
    variable scriptDir [file dirname [file normalize [info script]]]
}
source $::portable_startup::scriptDir/lib/load.tcl

# Standalone startup begins here.
# Standalone startup wrapper; uses already registered load commands.
# Preserve legacy source controls here; reusable libraries do not inspect them.
if {[info exists portable_load_preflight_only] && $portable_load_preflight_only} {
    return [::portable_load::validate_configuration_records $portable_load_validation_root]
}

# Honor the legacy registration-only control; repository setup uses lib/load.tcl.
if {[info exists portable_load_library_only] && $portable_load_library_only} {
    return
}

return [portable_load $::portable_startup::scriptDir \
    -compatibility [expr {[info exists portable_load_policy] ? $portable_load_policy : "strict"}] \
    -result [expr {[info exists portable_load_result] ? $portable_load_result : "message"}]]

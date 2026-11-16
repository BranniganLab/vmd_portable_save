# Reusable load library entrypoint; registration never reconstructs a scene.
namespace eval ::portable_load {}

# Return trusted library source paths in dependency order for registration and generation.
# root is the repository directory; the startup wrapper is intentionally excluded.
proc ::portable_load::library_sources {root} {
    set paths {}
    foreach module {
        portable_common.tcl portable_format.tcl configuration-session.tcl
        vmd-load.tcl load-workflow.tcl load-commands.tcl
    } {
        lappend paths [file join $root $module]
    }
    return $paths
}

# Register reusable procedure definitions from root without inspecting source-time flags.
# Existing session state is preserved; file-read errors propagate to the caller.
proc ::portable_load::register_library {root} {
    foreach sourcePath [library_sources $root] {
        source $sourcePath
    }
}

::portable_load::register_library [file dirname [file normalize [info script]]]

# Load entrypoint; shared command utilities are embedded when saved.
namespace eval ::portable_load {}
# Saved entrypoints embed these definitions; repository use loads the shared module.
if {![llength [info commands ::portable_common::parse_options]]} {
    source [file join [file dirname [file normalize [info script]]] portable_common.tcl]
}

if {![llength [info commands ::portable_format::preflight]]} {
    source [file join [file dirname [file normalize [info script]]] portable_format.tcl]
}

# Saved entrypoints embed these procedure groups before this entrypoint.
if {![llength [info commands ::portable_load::require_reader]]} {
    source [file join [file dirname [file normalize [info script]]] vmd-load.tcl]
}
if {![llength [info commands ::portable_load::load]]} {
    source [file join [file dirname [file normalize [info script]]] load-workflow.tcl]
}

# Raise a load error with a portable snapshot error code.
proc ::portable_load::fail {code message} {
    tailcall ::portable_common::fail $code $message
}

# Check a record's dictionary shape and required keys.
proc ::portable_load::require_keys {value keys subject} {
    tailcall ::portable_format::require_keys $value $keys $subject
}

# Resolve an exact layout reference and reject missing files and symlinks.
proc ::portable_load::bundle_file {root path expected} {
    tailcall ::portable_format::bundle_file $root $path $expected
}

# Read a UTF-8 record without evaluating it.
proc ::portable_load::read_data {path} {
    tailcall ::portable_format::read_data $path
}

# Require a fixed-width list of finite numbers.
proc ::portable_load::numbers {values width subject} {
    tailcall ::portable_format::numbers $values $width $subject
}

# Check the PSF atom table against the captured atom order before VMD loads it.
proc ::portable_load::check_psf {path atoms count} {
    tailcall ::portable_format::check_psf $path $atoms $count
}

# Validate topology and file metadata for the given configuration version.
# Return resolved paths without reading trajectories.
proc ::portable_load::read_molecule {root id entry {version 2}} {
    tailcall ::portable_format::read_molecule $root $id $entry $version [list ::portable_load::require_reader]
}

# List real entries including dotfiles, excluding the directory navigation entries.
proc ::portable_load::directory_entries {path} {
    tailcall ::portable_format::directory_entries $path
}

# Check a directory against the exact layout declared by validated manifest data.
proc ::portable_load::check_inventory {directory manifest} {
    tailcall ::portable_format::check_inventory $directory $manifest
}

# Preflight the ordered view catalog, molecule files, and all frame references.
proc ::portable_load::preflight {root} {
    tailcall ::portable_format::preflight $root [list ::portable_load::require_reader]
}

# Validate a view's molecule references, frames, transforms, and rep records.
proc ::portable_load::validate_view {view molecules} {
    tailcall ::portable_format::validate_view $view $molecules
}

# Evaluate body in the caller and optionally accumulate elapsed microseconds.
# timingVar names the caller's timing dictionary, or is empty to disable clocks.
# Preserve results/errors and record elapsed time even when the body fails.
proc ::portable_load::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# Return preflight data when called by the saver, without reconstructing anything.
if {[info exists portable_load_preflight_only] && $portable_load_preflight_only} {
    return [::portable_load::preflight $portable_load_validation_root]
}

# List loaded views in catalog order or apply the requested view by ID.
proc ::portable_view {command args} {
    if {![info exists ::portable_load::active]} {
        ::portable_load::fail ARGUMENT "No full configuration has been loaded."
    }
    set active $::portable_load::active
    if {$command eq "list" && [llength $args] == 0} {
        return [dict get $active catalog]
    }
    if {$command eq "show" && [llength $args] == 1} {
        set id [lindex $args 0]
        if {[dict exists $active views $id]} {
            set diagnostics {}
            ::portable_load::apply_view [dict get $active views $id] [dict get $active mapping] \
                [dict get $active policy] diagnostics
            return [dict create directory [dict get $active directory] view $id \
                views [dict keys [dict get $active views]] molecules [dict get $active mapping] diagnostics $diagnostics]
        }
        ::portable_load::fail ARGUMENT "Unknown view '$id'. Available views: [dict keys [dict get $active views]]."
    }
    ::portable_load::fail ARGUMENT "Use portable_view list or portable_view show id."
}

# Parse a directory and named options, rejecting missing values and repeated flags.
# Treat -list and, when supplied in defaults, -all as switches without values.
proc ::portable_load::parse_options {arguments defaults} {
    tailcall ::portable_common::parse_options $arguments $defaults
}

# Format a view catalog for the console, or return its records for scripts.
proc ::portable_load::format_catalog {catalog format} {
    tailcall ::portable_common::format_catalog $catalog $format
}

# Format a successful load or switch, including diagnostics not already printed.
# Append requested stage timings in milliseconds; retain structured results for dict mode.
proc ::portable_load::format_result {result format message} {
    if {$format eq "dict"} {
        return $result
    }
    foreach diagnostic [dict get $result diagnostics] {
        if {[dict get $diagnostic code] ne "OCCUPIED_WORKSPACE"} {
            append message "\n[dict get $diagnostic message]"
        }
    }
    if {[dict exists $result timings]} {
        append message "\nLoad timings (milliseconds):"
        foreach key {preflight trajectory metadata userChannels cells appearance total} label {
            {Preflight checks} {Trajectory reading} {Molecular metadata} {User channels}
            {Periodic cells} {Appearance restoration} {Total load}
        } {
            append message [format "\n  %s: %.3f" $label [dict get $result timings $key]]
        }
    }
    return $message
}

# Load a snapshot directory, inspect its catalog, or operate on the active snapshot.
# Listing creates no molecules. Switching reuses the active snapshot's molecules.
# Return a readable confirmation by default, or structured data with -result dict.
# -timing on adds load stages in milliseconds; timing is unavailable for view-only operations.
proc ::portable_load {args} {
    lassign [::portable_common::parse_options $args \
        [dict create -list 0 -view {} -compatibility strict -timing 0 -result message]] directory options seen
    if {$directory ne ""} {
        set directory [file normalize $directory]
    }
    if {[dict get $options -compatibility] ni {strict best-effort}} {
        ::portable_load::fail ARGUMENT "Use -compatibility strict or best-effort."
    }
    set timing [dict get $options -timing]
    set timing [::portable_common::boolean_option -timing $timing]
    if {[dict get $options -list]} {
        if {$directory eq ""} {
            set catalog [portable_view list]
        } else {
            set catalog [dict get [::portable_load::preflight $directory] catalog]
        }
        return [::portable_common::format_catalog $catalog [dict get $options -result]]
    }
    if {$directory eq ""} {
        if {"-timing" in $seen} {
            ::portable_load::fail ARGUMENT "Use -timing only when loading a configuration directory."
        }
        if {"-view" ni $seen || "-compatibility" in $seen || [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Provide inputdir, or use -list or -view with an active full configuration."
        }
        set result [portable_view show [dict get $options -view]]
        set message "Switched to [dict get $result view]"
    } else {
        if {"-view" in $seen && [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Option -view requires a view ID."
        }
        set timingTarget {}
        if {$timing} {
            set started [clock clicks -microseconds]
            set timings [dict create preflight 0 trajectory 0 metadata 0 userChannels 0 cells 0 appearance 0]
            set timingTarget timings
        }
        set result [::portable_load::load $directory [dict get $options -compatibility] [dict get $options -view] $timingTarget]
        if {$timing} {
            dict set timings total [expr {[clock clicks -microseconds] - $started}]
            dict for {key microseconds} $timings {
                dict set timings $key [expr {$microseconds / 1000.0}]
            }
            dict set result timings $timings
        }
        set message "Loaded full configuration from [dict get $result directory]"
    }
    return [::portable_load::format_result $result [dict get $options -result] $message]
}

# Register commands without loading when sourced by portable_save.tcl.
if {[info exists portable_load_library_only] && $portable_load_library_only} {
    return
}

return [portable_load [file dirname [file normalize [info script]]] \
    -compatibility [expr {[info exists portable_load_policy] ? $portable_load_policy : "strict"}] \
    -result [expr {[info exists portable_load_result] ? $portable_load_result : "message"}]]

# User entrypoint: define runtime procedures and install the existing ViewMaster hooks.
namespace eval ::portable_snapshot {
    variable loadSource [file join [file dirname [file normalize [info script]]] load.tcl]
    variable validatorSource [file join [file dirname $loadSource] lib validation.tcl]
}
source [file join [file dirname $::portable_snapshot::loadSource] lib common.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] lib format.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] lib load.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] lib save.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] lib viewmaster.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] lib validation.tcl]

::portable_snapshot::watch_viewmaster

# Parse save options with the shared command parser; reject conflicting frame selectors.
# Return directory/options/seen. -all is a switch; other frame options take values.
# Normalize Tcl booleans for -overwrite, -validate, and -timing to 0 or 1.
proc ::portable_snapshot::parse_save_options {arguments} {
    set parsed [::portable_common::parse_options $arguments \
        [dict create -list 0 -views current -overwrite 0 -validate 0 -timing 0 -all 0 -frame now -beg 0 -end last -skip 1 -psf {} -topology {} -result message]]
    lassign $parsed directory options seen
    if {("-all" in $seen && ("-frame" in $seen || "-beg" in $seen || "-end" in $seen)) ||
        ("-frame" in $seen && ("-beg" in $seen || "-end" in $seen))} {
        ::portable_common::fail ARGUMENT "Use -all, -frame now|index, or -beg first -end last."
    }
    foreach option {-overwrite -validate -timing} {
        set value [dict get $options $option]
        dict set options $option [::portable_common::boolean_option $option $value]
    }
    return [list $directory $options $seen]
}

# Capture and publish a full configuration, returning a readable confirmation.
# Default to each molecule's displayed frame (-frame now).
# Use -all for all frames, -frame index for one frame, or -beg/-end for a range.
# Use -skip with a positive stride (default 1) to subsample the selected range.
# Use -validate on to verify the staged trajectory before publication.
# Use -timing on to append stage timings in milliseconds; -result dict returns them
# under timings, alongside directory, views, and diagnostics.
proc ::portable_save {args} {
    lassign [::portable_snapshot::parse_save_options $args] directory options seen
    if {[dict get $options -list]} {
        if {$directory ne ""} {
            ::portable_common::fail ARGUMENT "Use portable_save -list without an output directory."
        }
        return [::portable_common::format_catalog [::portable_snapshot::list_views] [dict get $options -result]]
    }
    if {$directory eq ""} {
        ::portable_common::fail ARGUMENT "Provide outputdir, or use portable_save -list."
    }
    set result [::portable_snapshot::save_configuration $directory $options $seen]
    set destination [dict get $result directory]
    set views [dict get $result views]
    set diagnostics [dict get $result diagnostics]
    set timing [dict get $options -timing]
    if {$timing} { set timings [dict get $result timings] }
    if {[dict get $options -result] eq "dict"} { return $result }
    if {$views eq "current"} {
        set message "Saved current view to $destination"
    } else {
        set message "Saved views [join $views {, }] to $destination"
    }
    foreach diagnostic $diagnostics {
        append message "\n[dict get $diagnostic message]"
    }
    if {$timing} {
        append message "\nSave timings (milliseconds):"
        foreach key {trajectory userChannels cells validationReference validation total} label {
            {Trajectory writing} {User channels} {Periodic cells}
            {Validation reference capture} {Validation process} {Total save}
        } {
            append message [format "\n  %s: %.3f" $label [dict get $timings $key]]
        }
    }
    return $message
}

# Register reusable load commands without running the standalone startup wrapper.
proc ::portable_snapshot::register_loader {} {
    variable loadSource
    source [file join [file dirname $loadSource] lib load.tcl]
}

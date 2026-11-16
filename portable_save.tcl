source [file join [file dirname [file normalize [info script]]] portable_common.tcl]
# Scene capture and molecular record export for portable snapshots.
namespace eval ::portable_snapshot {
    variable loadSource [file join [file dirname [file normalize [info script]]] load.tcl]
    variable validatorSource [file join [file dirname $loadSource] validate-trajectory.tcl]
}

# Load procedure groups without capturing or writing a configuration.
source [file join [file dirname $::portable_snapshot::loadSource] vmd-capture.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] vmd-export.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] configuration-files.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] validator-process.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] save-workflow.tcl]
source [file join [file dirname $::portable_snapshot::loadSource] viewmaster-adapter.tcl]

# Evaluate body in the caller; optionally accumulate elapsed microseconds under key.
# timingVar names the caller's timing dictionary, or is empty to disable measurement.
# Preserve the body's result and errors, recording elapsed time even on failure.
proc ::portable_snapshot::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# Remember the exact VMD IDs for a view saved while this adapter is watching.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::remember_view_slots {command code result operation} {
    tailcall ::portable_viewmaster::remember_view_slots $command $code $result $operation
}

# Drop identity evidence when positional records are replaced or removed.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::invalidate_view_slots {arrayName key operation} {
    tailcall ::portable_viewmaster::invalidate_view_slots $arrayName $key $operation
}

# Align complete views to the live molecule order before ViewMaster processes a change.
# Incomplete entries cannot supply slots. Colors, notes and thumbnails are global to a view.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::update_viewmaster_slots {command operation} {
    tailcall ::portable_viewmaster::update_viewmaster_slots $command $operation
}

# Observe saves and keep ViewMaster 2.6 positional records aligned on molecule changes.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::watch_viewmaster {} {
    tailcall ::portable_viewmaster::install
}

# Return the live view followed by ViewMaster views with all required fields, in display order.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::list_views {} {
    tailcall ::portable_viewmaster::catalog
}

# Preserve the original listing command for existing callers.
proc ::portable_save_views {} {
    return [::portable_snapshot::list_views]
}

# Decode ViewMaster 2.6's list of key/value pairs into a dictionary.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::viewmaster_dict {pairs} {
    tailcall ::portable_viewmaster::viewmaster_dict $pairs
}

# Convert saved colors, molecule state and reps using verified or confirmed molecule IDs.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::capture_saved {id} {
    tailcall ::portable_viewmaster::capture_saved $id
}

# Resolve unverified slots interactively, then verify the accepted mapping against live data.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::resolve_mapping {id reps frames live} {
    tailcall ::portable_viewmaster::resolve_mapping $id $reps $frames $live
}

# Check one-to-one molecule assignments, saved frames, and every saved selection.
# Empty atom selections are valid. Selection checks do not establish identity.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::validate_mapping {id reps frames live slots} {
    tailcall ::portable_viewmaster::validate_mapping $id $reps $frames $live $slots
}

# Show one slot's saved style and selection details, and load its current choice.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::show_mapping_slot {window reps frames} {
    tailcall ::portable_viewmaster::show_mapping_slot $window $reps $frames
}

# Store the user's choice for the selected slot and show its assignment in the list.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::choose_mapping_slot {window} {
    tailcall ::portable_viewmaster::choose_mapping_slot $window
}

# Validate the proposed assignments. Keep the dialog open on error.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::confirm_mapping {window id reps frames live labels} {
    tailcall ::portable_viewmaster::confirm_mapping $window $id $reps $frames $live $labels
}

# Prompt for explicit mappings and return the accepted IDs, or an empty list on cancel.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::mapping_dialog {id reps frames live} {
    tailcall ::portable_viewmaster::mapping_dialog $id $reps $frames $live
}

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
    source [file join [file dirname $loadSource] load-library.tcl]
}

::portable_snapshot::register_loader

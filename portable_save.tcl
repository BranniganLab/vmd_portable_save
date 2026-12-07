# User entrypoint: define runtime procedures and install the existing ViewMaster hooks.
namespace eval ::portable_snapshot {
    variable scriptDir [file dirname [file normalize [info script]]]
    variable loadSource $scriptDir/load.tcl
    variable validatorSource $scriptDir/lib/validation.tcl
}
source $::portable_snapshot::scriptDir/lib/common.tcl
source $::portable_snapshot::scriptDir/lib/format.tcl
source $::portable_snapshot::scriptDir/lib/load.tcl
source $::portable_snapshot::scriptDir/lib/save.tcl
source $::portable_snapshot::scriptDir/lib/frames.tcl
source $::portable_snapshot::scriptDir/lib/session.tcl
::portable_snapshot::watch_frame_deletions
source $::portable_snapshot::scriptDir/lib/incremental.tcl
source $::portable_snapshot::scriptDir/lib/estimate.tcl
source $::portable_snapshot::scriptDir/lib/viewmaster.tcl
source $::portable_snapshot::scriptDir/lib/validation.tcl

source $::portable_snapshot::scriptDir/lib/ui.tcl
::portable_snapshot::watch_viewmaster

# Parse save options with the shared command parser; reject conflicting frame selectors.
# Return directory/options/seen. -all is a switch; other frame options take values.
# Normalize Tcl booleans for -overwrite, -validate, and -timing to 0 or 1.
proc ::portable_snapshot::parse_save_options {arguments} {
    set parsed [::portable_common::parse_options $arguments \
        [dict create -list 0 -views current -estimate 0 -fresh 0 -from {} -reuse {} -retain {} -remove {} -molecules 0 -autotopology 1 -frames {} -title {} -description {} -overwrite 0 -validate 0 -timing 0 -all 0 -frame now -beg 0 -end last -skip 1 -psf {} -topology {} -result message] {-title -description}]
    lassign $parsed directory options seen
    if {("-all" in $seen && ("-frame" in $seen || "-beg" in $seen || "-end" in $seen)) ||
        ("-frame" in $seen && ("-beg" in $seen || "-end" in $seen))} {
        ::portable_common::fail ARGUMENT "Use -all, -frame now|index, or -beg first -end last."
    }
    if {[dict get $options -fresh]} {
        foreach option {-from -reuse -retain -remove -molecules} {
            if {$option in $seen && [dict get $options $option] ne ""} {::portable_common::fail ARGUMENT "Cannot combine -fresh with $option."}
        }
    }
    foreach option {-autotopology -overwrite -validate -timing} {
        set value [dict get $options $option]
        dict set options $option [::portable_common::boolean_option $option $value]
    }
    return [list $directory $options $seen]
}

# Return Tk Console usage or save/list according to args.
proc ::portable_save {args} {
    tailcall ::portable_common::run_command portable_save {Save a VMD scene with its molecular data and visualization settings.

Usage in the VMD Tk Console
  portable_save output_path ?options?
  portable_save -list ?-result message|dict?
  portable_save ?-help?

output_path is the bundle directory to create, including its name.
For example, portable_save /path/to/results/figure_4 writes the files to
the figure_4 directory.

Options
  -estimate                   Estimate sizes without writing a bundle. Destination optional.
  -fresh                      Save from the live session without using an associated bundle.
                              Replacing an existing bundle still requires -overwrite on.
  -from directory             Associated source for an independent copy.
  -molecules                  List associated bundle IDs and live molecule IDs.
  -reuse ids                  Keep molecular data for listed live IDs.
  -retain ids                 Keep listed bundle-only IDs (default).
  -remove ids                 Drop listed bundle-only IDs.
  -list                       List available view IDs and notes.
  -views current|all|viewIDs   Select views (default current). all includes the
                              current view first. Supply viewIDs as a Tcl list.
  -frames mapping             Per-molecule selectors. Required view frames are always included.
  -all                        Export all loaded frames.
  -frame now|index|all        Export the displayed frame , one
                              zero-based frame, or all loaded frames.
  -beg index                  First frame of an inclusive range (default 0).
  -end index|last             Last frame of an inclusive range (default last).
                              Either or both bounds can define a range.
  -skip stride                Frame interval, a positive integer (default 1).
                              With no frame or range specified, start at frame 0.
  -autotopology on|off         Include unique detected topologies (default on). Use -topology {0 none} to exclude molecule 0.
  -psf mapping                Dictionary of VMD molecule IDs to auto or
                              absolute PSF paths (default empty).
  -topology mapping           Dictionary of VMD molecule IDs to auto or absolute
                              PSF, AMBER prmtop/parm7, or GROMACS tpr paths
                              (default empty). Use either -psf or -topology
                              for each molecule.
  -overwrite on|off           Allow replacing a recognized saved scene
                              directory (default off). All on/off options
                              accept Tcl booleans.
  -title text                 Optional scene title.
  -description text           Optional scene description.
  -validate on|off            Read back newly exported trajectories before publication.
                              Report reused trajectories skipped by readback (default off).
  -timing on|off              Report save stage timings (default off).
  -result message|dict        Return readable text or structured data (default message).
  -help                       Show this help. Use alone.

Examples
  portable_save results/figure_4 -all
  portable_save results/figure_4 -frame 10
  portable_save results/figure_4 -beg 10 -end 100 -skip 5
  portable_save -list} ::portable_snapshot::run_save $args
}

# Capture and publish a scene or list views from the supplied arguments.
# Default to the exact frames referenced by included views.
# Use -all for all frames, -frame index for one frame, or -beg/-end for a range.
# Use -skip with a positive stride (default 1) to subsample the selected range.
# Use -validate on to verify the staged trajectory before publication.
# Use -timing on to append stage timings in seconds; -result dict returns milliseconds
# under timings, alongside directory, views, and diagnostics.
proc ::portable_snapshot::run_save {args} {
    tailcall run_save_with_approval $args {}
}

# Forward confirmed GUI saves with literal metadata through the console command guard.
proc ::portable_snapshot::run_approved_save {approval metadata args} {
    tailcall run_save_with_approval $args $approval $metadata
}

# Run a save with optional GUI-approved destination signature and literal metadata.
proc ::portable_snapshot::run_save_with_approval {argsList approval {metadata {}}} {
    set args $argsList
    lassign [::portable_snapshot::parse_save_options $args] directory options seen
    set options [dict merge $options $metadata]
    lappend seen {*}[dict keys $metadata]
    if {[dict get $options -estimate]} {
        set sizes [estimate $directory $options $seen]
        if {[dict get $options -result] eq "dict"} {return $sizes}
        set lines {}
        dict for {id row} [dict get $sizes molecules] {
            lappend lines "$id    [dict get $row frames] frames    [human [dict get $row write]] to write"
        }
        return [join $lines \n]\n[size_summary $sizes]
    }
    if {[dict get $options -molecules]} {
        set a [association $directory [expr {$directory eq ""}]]
        if {$a eq ""} {error "No associated bundle. Save or load it first."}
        set rows [dict get $a rows]
        if {[dict get $options -result] eq "dict"} {return $rows}
        set lines {}
        dict for {id row} $rows {
            set m [dict get $row live]
            lappend lines "$id — [expr {$m eq {} ? {bundle only} : "VMD molecule $m"}]"
        }
        return [join $lines \n]
    }
    if {[dict get $options -list]} {
        if {$directory ne ""} {
            ::portable_common::fail ARGUMENT "Use portable_save -list without an output directory."
        }
        return [::portable_common::format_catalog [::portable_snapshot::list_views] [dict get $options -result]]
    }
    if {$directory eq ""} {
        ::portable_common::fail ARGUMENT "Provide the path of the bundle directory to create, including its name, or use portable_save -list."
    }
    set result [::portable_snapshot::save_configuration $directory $options $seen $approval]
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
        append message "\n"
        if {[dict get $diagnostic action] eq "omit"} {
            append message "Warning: "
        }
        append message [dict get $diagnostic message]
    }
    if {$timing} {
        append message "\nSave timings (seconds):"
        set overhead [dict get $timings total]
        foreach key {trajectory userChannels cells validationReference validation} label {
            {Trajectory writing} {User channels} {Periodic cells}
            {Validation reference capture} {Validation process}
        } {
            set elapsed [dict get $timings $key]
            set overhead [expr {$overhead - $elapsed}]
            if {$elapsed > 0} {
                append message [format "\n  %s: %.1f" $label [expr {$elapsed / 1000.0}]]
            }
        }
        append message [format "\n  Save overhead: %.1f\n  Total save: %.1f" \
            [expr {max(0.0, $overhead) / 1000.0}] [expr {[dict get $timings total] / 1000.0}]]
    }
    return $message
}

# Register reusable load commands without running the standalone startup wrapper.
proc ::portable_snapshot::register_loader {} {
    variable scriptDir
    source $scriptDir/lib/load.tcl
}

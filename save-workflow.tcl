# Save application workflow: frame selection, staging, and capture-to-publication orchestration.
namespace eval ::portable_snapshot {}

# Stage a current-only capture using the same writer as multi-view exports.
proc ::portable_snapshot::stage_current {stage snapshot {topologyPaths {}}} {
    dict set snapshot catalog {{id current note {}}}
    dict set snapshot views current [dict get $snapshot view]
    stage_views $stage $snapshot $topologyPaths
}

# Write a private stage and return diagnostics. Run trajectory readback when validate is 1.
# Remove scratch coordinates and logs even on failure. The caller owns the stage.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::stage_views {stage snapshot {topologyPaths {}} {validate 0} {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    if {!$validate} {
        return [write_stage $stage $snapshot $topologyPaths {} $timingTarget]
    }
    set channel [file tempfile scratch [file join [file dirname $stage] .portable-validation.XXXXXX]]
    try {
        close $channel
        file delete -- $scratch
        file mkdir $scratch
        set diagnostics [write_stage $stage $snapshot $topologyPaths $scratch $timingTarget]
        timed $timingTarget validation { validate_trajectories $stage $scratch }
        return $diagnostics
    } finally {
        file delete -force -- $scratch
    }
}

# Write a complete configuration in an empty private stage. Capture validation
# references if scratch names a directory. Optional topology paths are keyed by configuration molecule ID.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::write_stage {stage snapshot topologyPaths scratch {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    if {![file isdirectory $stage] || [llength [lsearch -all -inline -not -regexp \
        [glob -nocomplain -tails -directory $stage * .*] {^\.\.?$}]]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} \
            "Expected an empty private staging directory: $stage"
    }
    set included [dict get $snapshot molecules]
    set topologyTypes {}
    dict for {id path} $topologyPaths {
        switch -nocase -- [file extension $path] {
            .psf {set type psf}
            .prmtop - .parm7 {set type parm7}
            .tpr {set type tpr}
            default {
                return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                    "Unsupported topology file extension for $id: $path"
            }
        }
        dict set topologyTypes $id $type
        if {![dict exists $included $id] || ![file isfile $path] || ![file readable $path]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DATA} "Invalid topology file for $id: $path"
        }
    }
    set molecules [export_molecules $stage $included $scratch 1 $timingTarget]
    dict for {id path} $topologyPaths {
        set type [dict get $topologyTypes $id]
        set relative molecules/$id/structure.$type
        file copy -- $path [file join $stage $relative]
        dict set molecules $id topology [dict create type $type file $relative]
    }
    file mkdir [file join $stage views]
    set catalog {}
    set index 0
    foreach entry [dict get $snapshot catalog] {
        set id [dict get $entry id]
        set relative views/v$index.tcldata
        with_record_file [file join $stage $relative] channel {
            puts $channel [dict get $snapshot views $id]
        }
        dict set entry file $relative
        lappend catalog $entry
        incr index
    }
    with_record_file [file join $stage shared.tcldata] channel {
        puts $channel [dict get $snapshot shared]
    }
    set diagnostics [dict get $snapshot diagnostics]
    dict for {id entry} $molecules {
        set trajectory [dict get $entry trajectory]
        set fallback [dict get $trajectory fallback]
        if {$fallback ne "" && [dict get $trajectory file] ne ""} {
            lappend diagnostics [dict create code TRAJECTORY_FORMAT subject $id action fallback \
                message "Molecule $id ([dict get $entry name]). $fallback"]
        }
    }
    with_record_file [file join $stage manifest.tcldata] channel {
        puts $channel [dict create owner portable-vmd-snapshot version 3 initialView [dict get [lindex $catalog 0] id] \
            molecules $molecules views $catalog \
            shared shared.tcldata diagnostics $diagnostics]
    }
    write_loader [file join $stage load.tcl]
    return $diagnostics
}

# Select an inclusive export range per molecule and remap saved view frames.
# -frame now uses each molecule's displayed frame; explicit indices must be in range.
# Views select the nearest retained frame (ties go to the later frame). Do not change VMD.
proc ::portable_snapshot::select_export_frames {configuration options seen} {
    set mode [dict get $options -frame]
    if {"-frame" ni $seen && ("-all" in $seen || "-beg" in $seen || "-end" in $seen || "-skip" in $seen)} {
        set mode all
    }
    set first [dict get $options -beg]
    set last [dict get $options -end]
    set skip [dict get $options -skip]
    if {![string is integer -strict $skip] || $skip < 1} {
        ::portable_common::fail ARGUMENT "Use -skip with a positive integer stride."
    }
    if {$mode ni {all now} && (![string is integer -strict $mode] || $mode < 0)} {
        ::portable_common::fail ARGUMENT "Use -frame now or -frame with a nonnegative index."
    }
    if {![string is integer -strict $first] || $first < 0 ||
        ($last ne "last" && (![string is integer -strict $last] || $last < $first))} {
        ::portable_common::fail ARGUMENT "Use -beg first -end last with nonnegative inclusive indices (or -end last)."
    }
    if {"-frame" in $seen && ("-beg" in $seen || "-end" in $seen) && $mode ne "all"} {
        ::portable_common::fail ARGUMENT "Use -all, -frame now|index, or -beg first -end last."
    }
    dict for {id entry} [dict get $configuration molecules] {
        set count [dict get $entry frameCount]
        set start $first
        set stop [expr {$last eq "last" ? $count - 1 : $last}]
        if {$mode ne "all"} {
            set start [expr {$mode eq "now" ? [molinfo [dict get $entry sourceMolid] get frame] : $mode}]
            set stop $start
        }
        if {$count == 0} {
            set start 0
            set stop -1
        } elseif {$start < 0 || $start >= $count || $stop >= $count || $stop < $start} {
            ::portable_common::fail ARGUMENT "Frame selection is outside molecule [dict get $entry sourceMolid]'s $count frames."
        }
        dict set configuration molecules $id exportRange [list $start $stop]
        dict set configuration molecules $id exportSkip $skip
        dict for {view state} [dict get $configuration views] {
            if {[dict exists $state molecules $id]} {
                set frame [dict get $state molecules $id frame]
                dict set configuration views $view molecules $id frame \
                    [expr {$count == 0 ? -1 : max(0, min(($stop - $start) / $skip, ($frame - $start + $skip / 2) / $skip))}]
            }
        }
    }
    return $configuration
}

# Capture, stage, optionally validate, and publish using parsed save options and seen flags.
# Return structured results; preserve existing timing, cleanup, and publication behavior.
proc ::portable_snapshot::save_configuration {directory options seen} {
    set overwrite [dict get $options -overwrite]
    set validate [dict get $options -validate]
    set timing [dict get $options -timing]
    set timingTarget {}
    if {$timing} {
        set started [clock clicks -microseconds]
        set timings [dict create trajectory 0 userChannels 0 cells 0 validationReference 0 validation 0]
        set timingTarget timings
    }
    # Normalize the parent without following a final destination symlink.
    set parent [file normalize [file dirname $directory]]
    set tail [file tail $directory]
    if {$tail in {. .. {}} || ![file isdirectory $parent]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Expected a configuration directory name in an existing parent directory."
    }
    set destination [file join $parent $tail]
    ::portable_snapshot::check_destination $destination $overwrite
    set snapshot [::portable_snapshot::capture_views [dict get $options -views]]
    set snapshot [::portable_snapshot::select_export_frames $snapshot $options $seen]
    set topology [::portable_snapshot::resolve_topology_paths $snapshot \
        [dict get $options -psf] [dict get $options -topology]]
    set lock [file join $parent .$tail.portable-save.lock]
    if {[catch {open $lock {WRONLY CREAT EXCL}} channel]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot acquire destination lock $lock: $channel"
    }
    try {
        close $channel
        set channel [file tempfile stage [file join $parent .$tail.stage.XXXXXX]]
        close $channel
        file delete -- $stage
        file mkdir $stage
        set diagnostics [::portable_snapshot::stage_views $stage $snapshot $topology $validate $timingTarget]
        set exists [::portable_snapshot::check_destination $destination $overwrite]
        set diagnostics [concat $diagnostics \
            [::portable_snapshot::publish $stage $destination $exists]]
    } on error {message options} {
        if {[lindex [dict get $options -errorcode] 0] eq "PORTABLE_SNAPSHOT"} {
            return -options $options $message
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT IO} "Cannot save $destination: $message"
    } finally {
        if {[info exists stage]} {
            file delete -force -- $stage
        }
        file delete -- $lock
    }
    set views [dict keys [dict get $snapshot views]]
    set result [dict create directory $destination views $views diagnostics $diagnostics]
    if {$timing} {
        dict set timings total [expr {[clock clicks -microseconds] - $started}]
        dict for {key microseconds} $timings {
            dict set timings $key [expr {$microseconds / 1000.0}]
        }
        dict set result timings $timings
    }
    return $result
}

# Capture requested views in request order and assign configuration-local IDs to their union.
proc ::portable_snapshot::capture_views {{request current}} {
    set available {}
    if {$request eq "current"} {
        set catalog {{id current note {}}}
    } else {
        set catalog [::portable_viewmaster::catalog]
    }
    foreach entry $catalog {
        dict set available [dict get $entry id] $entry
    }
    if {$request eq "all"} {
        set request [dict keys $available]
    } elseif {![llength $request] || ($request ne "current" && "current" in $request)} {
        return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} "Use current, all, or a list of saved view IDs."
    }
    set selected {}
    foreach id $request {
        if {![dict exists $available $id]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                "Unknown view '$id'. Available views: [dict keys $available]."
        }
        dict set selected $id [dict get $available $id]
    }

    set molecules {}
    set localIDs {}
    set rawViews {}
    set diagnostics {}
    foreach id [dict keys $selected] {
        if {$id eq "current"} {
            set raw [capture_live]
        } else {
            set raw [::portable_viewmaster::capture_saved $id]
        }
        dict set rawViews $id $raw
        lappend diagnostics {*}[dict get $raw diagnostics]
        dict for {molid state} [dict get $raw molecules] {
            if {![dict get $state displayed] || [dict exists $localIDs $molid]} {
                continue
            }
            foreach rep [dict get $state reps] {
                if {[dict get $rep enabled]} {
                    lassign [molinfo $molid get {name numatoms numframes}] name atomCount frameCount
                    if {$atomCount > 0} {
                        set localID m[dict size $molecules]
                        dict set localIDs $molid $localID
                        dict set molecules $localID [dict create sourceMolid $molid name $name \
                            atomCount $atomCount frameCount $frameCount]
                    } else {
                        check_rep_dependency $molid 0 [dict get $rep style] [dict get $rep color]
                    }
                    break
                }
            }
        }
    }

    set views {}
    dict for {id raw} $rawViews {
        set states {}
        dict for {molid state} [dict get $raw molecules] {
            if {![dict exists $localIDs $molid]} {
                continue
            }
            set localID [dict get $localIDs $molid]
            set count [dict get $molecules $localID frameCount]
            set frame [dict get $state frame]
            if {($count == 0 && $frame != -1) || ($count > 0 && ($frame < 0 || $frame >= $count))} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                    "Unavailable frame $frame for molecule $molid in $id."
            }
            set index 0
            foreach rep [dict get $state reps] {
                check_rep_dependency $molid $index [dict get $rep style] [dict get $rep color]
                incr index
            }
            dict set states $localID $state
        }
        dict set views $id [dict create molecules $states colors [dict get $raw colors]]
    }
    return [dict create molecules $molecules views $views catalog [dict values $selected] \
        shared [capture_shared] diagnostics $diagnostics]
}

# Return ordered live frame indices, including legacy range-only export entries.
proc ::portable_snapshot::frame_indices {entry} {
    if {[dict exists $entry sourceFrames]} {return [dict get $entry sourceFrames]}
    lassign [export_frame_range $entry] first last
    set skip [export_frame_skip $entry]
    set frames {}
    for {set i [expr {$first + 0}]} {$i <= $last} {incr i $skip} {lappend frames $i}
    return $frames
}

# Validate a selector and return explicitly requested frames for one molecule.
proc ::portable_snapshot::requested_frames {entry options seen} {
    set count [dict get $entry frameCount]
    set mode [dict get $options -frame]
    set first [dict get $options -beg]
    set last [dict get $options -end]
    set skip [dict get $options -skip]
    if {![string is integer -strict $skip] || $skip < 1} {
        ::portable_common::fail ARGUMENT "Use -skip with a positive integer stride."
    }
    if {$mode ni {all now required} && (![string is integer -strict $mode] || $mode < 0)} {
        ::portable_common::fail ARGUMENT "Use -frame now or -frame with a nonnegative index."
    }
    if {![string is integer -strict $first] || $first < 0 ||
        ($last ne "last" && (![string is integer -strict $last] || $last < $first))} {
        ::portable_common::fail ARGUMENT "Invalid frame range for molecule [dict get $entry sourceMolid]. Use -beg first -end last with nonnegative inclusive indices (or -end last)."
    }
    if {!$count} {return {}}
    if {"-frame" ni $seen} {
        set mode required
        foreach k {-all -beg -end -skip} {if {$k in $seen} {set mode all}}
    }
    if {$mode eq "required"} {return {}}
    if {$mode eq "now"} {set mode [molinfo [dict get $entry sourceMolid] get frame]}
    if {$mode ne "all"} {set first $mode; set last $mode}
    if {$last eq "last"} {set last [expr {$count-1}]}
    if {$last >= $count || $first > $last} {
        ::portable_common::fail ARGUMENT "Frame selection is outside molecule [dict get $entry sourceMolid]'s $count frames."
    }
    return [frame_indices [dict replace $entry exportRange [list $first $last] exportSkip $skip]]
}

# Expand VMD drawframes indices and inclusive first[:stride]:last ranges.
# An omitted endpoint means the last loaded frame. Ignore out-of-range indices.
proc ::portable_snapshot::drawing_frames {selection count} {
    set result {}
    foreach token [regexp -all -inline {\S+} $selection] {
        set fields [split $token :]
        set first [lindex $fields 0]
        set last [lindex $fields end]
        set step 1
        if {[llength $fields] == 3} {set step [lindex $fields 1]}
        if {$last eq "" || $last eq "last"} {set last [expr {$count-1}]}
        if {[llength $fields] > 3 || ![string is integer -strict $first] ||
            ![string is integer -strict $last] || ![string is integer -strict $step] || $step < 1} {
            error "Unsupported representation frame selection '$token'."
        }
        if {$first < 0} {
            if {[llength $fields] == 1} continue
            # Advance a range to its first nonnegative index without changing its stride.
            set first [expr {$first % $step}]
        }
        for {set f [expr {$first+0}]} {$f <= $last && $f < $count} {incr f $step} {
            lappend result $f
        }
    }
    return $result
}

# Resolve a required frame or tell the dialog which molecule needs a fresh export.
proc ::portable_snapshot::mapped_frame {indices frame view molecule} {
    if {![dict exists $indices $frame]} {
        return -code error -errorcode [list PORTABLE_SNAPSHOT MISSING_FRAME $molecule] \
            "View $view needs frame $frame of molecule $molecule. Export its data again."
    }
    return [dict get $indices $frame]
}

# Rewrite views in the caller's scene variable named by sceneVar. For bundle
# molecule id, translate current and explicit drawing frames to export indices.
# Raise PORTABLE_SNAPSHOT MISSING_FRAME through mapped_frame when data must be exported again.
proc ::portable_snapshot::map_view_frames {sceneVar id frames} {
    upvar 1 $sceneVar scene
    set entry [dict get $scene molecules $id]
    set m [dict get $entry sourceMolid]
    set count [dict get $entry frameCount]
    set indices [dict create -1 -1]
    set index 0
    foreach f $frames {dict set indices $f $index; incr index}
    dict for {view record} [dict get $scene views] {
        if {![dict exists $record molecules $id]} continue
        set state [dict get $record molecules $id]
        set current [dict get $state frame]
        dict set state frame [mapped_frame $indices $current $view $m]
        set reps {}
        foreach rep [dict get $state reps] {
            set selection [dict get $rep drawFrames]
            if {$selection ne "now"} {
                set mapped {}
                foreach f [drawing_frames $selection $count] {
                    lappend mapped [mapped_frame $indices $f $view $m]
                }
                dict set rep drawFrames $mapped
            }
            lappend reps $rep
        }
        dict set state reps $reps
        dict set scene views $view molecules $id $state
    }
}

# Return the scene with selected and required frames mapped to output indices.
# Report invalid per-molecule selectors as ARGUMENT errors.
proc ::portable_snapshot::select_export_frames {scene options seen} {
    set overrides [dict get $options -frames]
    if {[catch {dict size $overrides}]} {
        ::portable_common::fail ARGUMENT "Use -frames with a dictionary of molecule IDs and frame options."
    }
    dict for {id entry} [dict get $scene molecules] {
        set m [dict get $entry sourceMolid]
        set opts $options
        set keys $seen
        if {[dict exists $overrides $m]} {
            set selection [dict get $overrides $m]
            if {[catch {llength $selection}]} {
                ::portable_common::fail ARGUMENT "Use a list of frame options for molecule $m."
            }
            lassign [parse_save_options [linsert $selection 0 target]] ignored opts keys
            foreach k $keys {
                if {$k ni {-frame -all -beg -end -skip}} {
                    ::portable_common::fail ARGUMENT "Invalid frame option $k for molecule $m."
                }
            }
            dict unset overrides $m
        }
        set frames [requested_frames $entry $opts $keys]
        set requested $frames
        set extra {}
        set included {}
        foreach f $frames {dict set included $f 1}
        dict for {view state} [dict get $scene views] {
            if {![dict exists $state molecules $id]} continue
            set molecule [dict get $state molecules $id]
            set needed [list [dict get $molecule frame]]
            foreach rep [dict get $molecule reps] {
                set selection [dict get $rep drawFrames]
                if {$selection ne "now"} {
                    lappend needed {*}[drawing_frames $selection [dict get $entry frameCount]]
                }
            }
            foreach f $needed {
                if {$f < 0 || [dict exists $included $f]} continue
                dict set included $f 1
                lappend frames $f
                lappend extra $f
            }
        }
        if {$extra ne {} && $requested ne {}} {
            dict lappend scene diagnostics [dict create code EXTRA_FRAMES action include message "Molecule $m also includes required frames [join $extra {, }]."]
        }
        set frames [lsort -integer -unique $frames]
        dict set scene molecules $id sourceFrames $frames
        map_view_frames scene $id $frames
    }
    if {[dict size $overrides]} {
        ::portable_common::fail ARGUMENT "Unknown frame selection molecules [dict keys $overrides]."
    }
    return $scene
}

# Group adjacent equally spaced indices for VMD's inclusive trajectory writer.
proc ::portable_snapshot::frame_runs {frames} {
    set runs {}
    for {set i 0} {$i < [llength $frames]} {incr i} {
        set first [set last [lindex $frames $i]]
        set skip 1
        if {$i+1 < [llength $frames]} {set skip [expr {[lindex $frames $i+1]-$first}]}
        while {$i+1 < [llength $frames] && [lindex $frames $i+1]-$last == $skip} {
            set last [lindex $frames [incr i]]
        }
        lappend runs [list $first $last $skip]
    }
    return $runs
}

# Return a zero-frame record without a file for an empty selection.
# Join native VMD DCD runs, preserving one checked header and streaming frame records.
# Only native-endian, unfixed-atom DCDs emitted here are accepted. On failure,
# remove partial output and report a TRAJECTORY error.
proc ::portable_snapshot::write_selected_trajectory {folder entry} {
    set m [dict get $entry sourceMolid]
    set frames [frame_indices $entry]
    set runs [frame_runs $frames]
    if {![llength $runs]} {
        return [dict merge [select_trajectory_export_format $m] {frameCount 0 file {}}]
    }
    if {[llength $runs] == 1} {return [export_trajectory $folder $m {*}[lindex $runs 0]]}
    set path $folder/trajectory.dcd
    set part $folder/run.dcd
    foreach output [list $path $part] {
        if {![file isdirectory $folder] || ![catch {file lstat $output existing}]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} \
                "Cannot create the dcd trajectory for molecule $m at $output."
        }
    }
    try {
        set out [open $path wb]
        try {
            foreach run $runs {
                lassign $run first last skip
                set n [animate write dcd $part beg $first end $last skip $skip waitfor all $m]
                if {$n != ($last-$first)/$skip+1} {error "Incomplete DCD run for molecule $m"}
                set in [open $part rb]
                try {
                    set header [read $in 92]
                    binary scan $header na4 size magic
                    if {$size != 84 || $magic ne "CORD"} {error "Unexpected DCD header"}
                    set length [read $in 4]
                    binary scan $length n bytes
                    append header $length [read $in [expr {$bytes+16}]]
                    if {![tell $out]} {
                        set count [llength $frames]
                        puts -nonewline $out [string replace $header 8 23 [binary format nnnn $count 0 1 $count]]
                    }
                    fcopy $in $out
                } finally {close $in}
                file delete $part
            }
        } finally {close $out}
    } on error {message} {
        foreach output [list $part $path] {catch {file delete -- $output}}
        return -code error -errorcode {PORTABLE_SNAPSHOT TRAJECTORY} \
            "Could not export molecule $m as dcd. $message"
    }
    return [dict create format dcd file trajectory.dcd frameCount [llength $frames] fallback "Used DCD for nonuniform frames."]
}

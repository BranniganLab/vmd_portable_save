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

# Evaluate body in the caller; optionally accumulate elapsed microseconds under key.
# timingVar names the caller's timing dictionary, or is empty to disable measurement.
# Preserve the body's result and errors, recording elapsed time even on failure.
proc ::portable_snapshot::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# Remember the exact VMD IDs for a view saved while this adapter is watching.
proc ::portable_snapshot::remember_view_slots {command code result operation} {
    variable viewSlots
    if {$code == 0 && [info exists ::ViewMaster::current_view]} {
        set id $::ViewMaster::current_view
        if {[info exists ::ViewMaster::states($id,frames)]} {
            dict set viewSlots $id [molinfo list]
        }
    }
}

# Drop identity evidence when positional records are replaced or removed.
proc ::portable_snapshot::invalidate_view_slots {arrayName key operation} {
    variable viewSlots
    if {$key eq ""} {
        set viewSlots {}
    } elseif {[regexp {^([^,]+),(mols|reps|frames)$} $key -> id]} {
        dict unset viewSlots $id
    }
}

# Align complete views to the live molecule order before ViewMaster processes a change.
# Incomplete entries cannot supply slots. Colors, notes and thumbnails are global to a view.
proc ::portable_snapshot::update_viewmaster_slots {command operation} {
    set live [molinfo list]
    set previous $::ViewMaster::oldlist
    if {$live eq $previous} {
        return
    }
    if {![llength $::ViewMaster::viewlist]} {
        set ::ViewMaster::oldlist $live
        return
    }
    upvar #0 ::ViewMaster::states states
    set additions {}
    foreach molid $live {
        if {$molid in $previous} {
            continue
        }
        foreach field {mols reps frames graphics} reader {save_molecules save_reps save_frames save_graphics} {
            dict set additions $field [::ViewMaster::$reader]
        }
        break
    }
    foreach id $::ViewMaster::viewlist {
        if {![info exists states($id,mols)] || ![info exists states($id,reps)] ||
            ![info exists states($id,frames)] ||
            [llength $states($id,mols)] != [llength $previous] ||
            [llength $states($id,reps)] != [llength $previous] ||
            [llength $states($id,frames)] != [llength $previous]} {
            continue
        }
        foreach field {mols reps frames graphics} {
            if {![info exists states($id,$field)]} {
                continue
            }
            set slots {}
            set index 0
            foreach molid $live {
                set oldIndex [lsearch -exact $previous $molid]
                if {$oldIndex >= 0} {
                    lappend slots [lindex $states($id,$field) $oldIndex]
                } else {
                    lappend slots [lindex [dict get $additions $field] $index]
                }
                incr index
            }
            set states($id,$field) $slots
        }
    }
    # The native callback now sees the reconciled order and has no slots to edit.
    set ::ViewMaster::oldlist $live
}

# Observe saves and keep ViewMaster 2.6 positional records aligned on molecule changes.
proc ::portable_snapshot::watch_viewmaster {} {
    variable viewSlots
    if {![info exists viewSlots]} {
        set viewSlots {}
    }
    if {[package provide ViewMaster] ne "2.6" ||
        ![llength [info commands ::ViewMaster::do_save]]} {
        return
    }
    set saveHook ::portable_snapshot::remember_view_slots
    if {[list leave $saveHook] ni [trace info execution ::ViewMaster::do_save]} {
        trace add execution ::ViewMaster::do_save leave $saveHook
    }
    set invalidationHook ::portable_snapshot::invalidate_view_slots
    if {[list {write unset} $invalidationHook] ni [trace info variable ::ViewMaster::states]} {
        trace add variable ::ViewMaster::states {write unset} $invalidationHook
    }
    set updateHook ::portable_snapshot::update_viewmaster_slots
    if {[list enter $updateHook] ni [trace info execution ::ViewMaster::update_molecules]} {
        trace add execution ::ViewMaster::update_molecules enter $updateHook
    }
}

# Return the live view followed by ViewMaster views with all required fields, in display order.
proc ::portable_snapshot::list_views {} {
    ::portable_snapshot::watch_viewmaster
    set catalog {{id current note {}}}
    if {![info exists ::ViewMaster::viewlist]} {
        return $catalog
    }
    if {[package provide ViewMaster] ne "2.6"} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} "Unsupported ViewMaster catalog version."
    }
    foreach id $::ViewMaster::viewlist {
        # ViewMaster can add an ID before a failed save leaves its data incomplete.
        if {![info exists ::ViewMaster::states($id,mols)] ||
            ![info exists ::ViewMaster::states($id,reps)] ||
            ![info exists ::ViewMaster::states($id,frames)] ||
            ![info exists ::ViewMaster::states($id,colors)] ||
            ![info exists ::ViewMaster::states($id,colordefs)] ||
            ![info exists ::ViewMaster::states($id,colorscale)]} {
            continue
        }
        set note {}
        if {[info exists ::ViewMaster::states($id,note)]} {
            set note $::ViewMaster::states($id,note)
        }
        lappend catalog [dict create id viewmaster:$id note $note]
    }
    return $catalog
}

# Preserve the original listing command for existing callers.
proc ::portable_save_views {} {
    return [::portable_snapshot::list_views]
}

# Decode ViewMaster 2.6's list of key/value pairs into a dictionary.
proc ::portable_snapshot::viewmaster_dict {pairs} {
    set result {}
    foreach pair $pairs {
        lassign $pair key value
        if {[llength $pair] != 2 || [dict exists $result $key]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DATA} "Malformed ViewMaster record."
        }
        dict set result $key $value
    }
    return $result
}

# Convert saved colors, molecule state and reps using verified or confirmed molecule IDs.
proc ::portable_snapshot::capture_saved {id} {
    variable viewSlots
    set saved [string range $id [string length viewmaster:] end]
    upvar #0 ::ViewMaster::states states
    foreach field {mols reps frames} {
        if {![info exists states($saved,$field)]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Missing $field slots in $id."
        }
        set records($field) $states($saved,$field)
    }
    set count [llength $records(mols)]
    if {[llength $records(reps)] != $count || [llength $records(frames)] != $count} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Inconsistent molecule slots in $id."
    }
    set live [molinfo list]
    if {[dict exists $viewSlots $saved] && [dict get $viewSlots $saved] eq $live && [llength $live] == $count} {
        set slots $live
    } elseif {$count > 0} {
        set slots [resolve_mapping $id $records(reps) $records(frames) $live]
        foreach field {mols reps frames} {
            if {![info exists states($saved,$field)] || $states($saved,$field) ne $records($field)} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Saved slots changed while mapping $id. Retry the capture."
            }
        }
    } else {
        set slots {}
    }
    set diagnostics {}
    set molecules {}
    foreach molid $slots mol $records(mols) reps $records(reps) frame $records(frames) {
        set state [viewmaster_dict $mol]
        set outputReps {}
        foreach rep $reps {
            set rep [viewmaster_dict $rep]
            set item [dict create clipPlanes unavailable]
            foreach {key field} {
                style rep selection selection color color material material enabled showrep
                periodicDirections showperiodic periodicImages numperiodic selectionUpdate selupdate
                colorUpdate colupdate scaleRange scaleminmax smoothing smoothrep drawFrames drawframes
            } {
                dict set item $key [dict get $rep $field]
            }
            lappend outputReps $item
        }
        if {[molinfo $molid get numframes] == 0 && $frame == 0} {
            # ViewMaster represents a structure-only molecule's frame as zero.
            set frame -1
        }
        dict set molecules $molid [dict create displayed [dict get $state displayed] fixed [dict get $state fixed] \
            active [dict get $state active] transforms [dict get $state views] frame $frame reps $outputReps]
    }

    set assignments {}
    foreach {category item color} $states($saved,colors) {
        dict set assignments $category $item $color
    }
    set colors [dict create assignments $assignments rgb $states($saved,colordefs) scale $states($saved,colorscale)]
    if {[dict size $molecules]} {
        lappend diagnostics [omission CLIPPING_UNAVAILABLE $id "Historical clipping for $id"]
    }
    if {[info exists states($saved,graphics)] && [string trim [join $states($saved,graphics)]] ne ""} {
        lappend diagnostics [omission GRAPHICS $id "Historical graphics for $id"]
    }
    return [dict create molecules $molecules colors $colors diagnostics $diagnostics]
}

# Capture requested views in request order and assign bundle-local IDs to their union.
proc ::portable_snapshot::capture_views {{request current}} {
    set available {}
    if {$request eq "current"} {
        set catalog {{id current note {}}}
    } else {
        set catalog [list_views]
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
            set raw [capture_saved $id]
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

# Resolve unverified slots interactively, then verify the accepted mapping against live data.
proc ::portable_snapshot::resolve_mapping {id reps frames live} {
    foreach command {toplevel ttk::combobox grab tkwait} {
        if {![llength [info commands ::$command]]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                "Molecule associations for $id are unverified. The mapping dialog requires graphical VMD with Tk."
        }
    }
    set slots [mapping_dialog $id $reps $frames $live]
    if {$slots eq ""} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CANCELLED} "Molecule mapping cancelled for $id."
    }
    validate_mapping $id $reps $frames $live $slots
    return $slots
}

# Check one-to-one molecule assignments, saved frames, and every saved selection.
# Empty atom selections are valid. Selection checks do not establish identity.
proc ::portable_snapshot::validate_mapping {id reps frames live slots} {
    if {$live ne [molinfo list]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
            "The loaded molecule list changed while mapping $id. Cancel and retry."
    }
    if {[llength $slots] != [llength $frames]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Choose a molecule for every slot in $id."
    }
    set seen {}
    set index 0
    foreach molid $slots frame $frames slotReps $reps {
        incr index
        if {$molid eq "" || $molid ni $live} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Choose a loaded molecule for slot $index in $id."
        }
        if {$molid in $seen} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Molecule $molid is assigned more than once in $id."
        }
        lappend seen $molid
        set count [molinfo $molid get numframes]
        if {![string is integer -strict $frame] ||
            ($count == 0 && $frame ni {-1 0}) || ($count > 0 && ($frame < 0 || $frame >= $count))} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                "Slot $index in $id requires frame $frame, which molecule $molid does not have."
        }
        foreach rep $slotReps {
            set expression [dict get [viewmaster_dict $rep] selection]
            if {[catch {atomselect $molid $expression frame [expr {max(0, $frame)}]} selection]} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                    "Slot $index in $id has an invalid selection for molecule $molid: $expression ($selection)"
            }
            $selection delete
        }
    }
}

# Show one slot's saved style and selection details, and load its current choice.
proc ::portable_snapshot::show_mapping_slot {window reps frames} {
    variable mappingChoices
    set index [lindex [$window.slots curselection] 0]
    if {$index eq ""} {
        return
    }
    set details "Slot [expr {$index + 1}], saved frame [lindex $frames $index]"
    foreach record [lindex $reps $index] {
        set rep [viewmaster_dict $record]
        append details "\n[dict get $rep rep]\nSelection: [dict get $rep selection]"
    }
    $window.details configure -state normal
    $window.details delete 1.0 end
    $window.details insert end $details
    $window.details configure -state disabled
    set choice [lindex $mappingChoices $index]
    if {$choice eq ""} {
        set choice "Select a loaded molecule…"
    }
    $window.choice set $choice
}

# Store the user's choice for the selected slot and show its assignment in the list.
proc ::portable_snapshot::choose_mapping_slot {window} {
    variable mappingChoices
    set index [lindex [$window.slots curselection] 0]
    if {$index eq ""} {
        return
    }
    set choice [$window.choice get]
    lset mappingChoices $index $choice
    $window.slots delete $index
    $window.slots insert $index "Slot [expr {$index + 1}] → $choice"
    $window.slots selection set $index
    $window.error configure -text {}
}

# Validate the proposed assignments. Keep the dialog open on error.
proc ::portable_snapshot::confirm_mapping {window id reps frames live labels} {
    variable mappingChoices
    variable mappingResult
    set slots {}
    foreach choice $mappingChoices {
        lappend slots [lindex $live [lsearch -exact $labels $choice]]
    }
    if {[catch {validate_mapping $id $reps $frames $live $slots} message]} {
        $window.error configure -text $message
        return
    }
    set mappingResult $slots
    destroy $window
}

# Prompt for explicit mappings and return the accepted IDs, or an empty list on cancel.
proc ::portable_snapshot::mapping_dialog {id reps frames live} {
    variable mappingChoices
    variable mappingResult
    set window .portableSnapshotMapping
    if {[info exists mappingResult] || [winfo exists $window]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "A molecule mapping dialog is already open."
    }
    set mappingChoices [lrepeat [llength $frames] {}]
    set mappingResult {}
    set labels {}
    foreach molid $live {
        lappend labels "$molid: [lindex [molinfo $molid get name] 0]"
    }
    try {
        toplevel $window
        wm title $window "Match molecules for saved view"
        ttk::label $window.help -wraplength 420 -justify left -text \
            "To export $id, match each saved molecule to the corresponding molecule loaded in VMD. The original matches could not be verified."
        ttk::label $window.savedLabel -text "Saved molecules"
        ttk::label $window.detailsLabel -text "Selected molecule in the saved view"
        ttk::label $window.choiceLabel -text "Match to a loaded molecule (ID and name)"
        listbox $window.slots -height [expr {min(6, [llength $frames])}] -width 20 -exportselection 0 \
            -yscrollcommand [list $window.scroll set]
        ttk::scrollbar $window.scroll -orient vertical -command [list $window.slots yview]
        text $window.details -height 3 -width 34 -wrap word -state disabled \
            -yscrollcommand [list $window.detailScroll set]
        ttk::scrollbar $window.detailScroll -orient vertical -command [list $window.details yview]
        ttk::combobox $window.choice -state readonly -width 30 -values $labels
        ttk::label $window.error -wraplength 560
        ttk::button $window.confirm -text Confirm -command \
            [list [namespace current]::confirm_mapping $window $id $reps $frames $live $labels]
        ttk::button $window.cancel -text Cancel -command [list destroy $window]
        grid $window.help -row 0 -column 0 -columnspan 4 -sticky w -padx 8 -pady 8
        grid $window.savedLabel -row 1 -column 0 -sticky w -padx 8
        grid $window.detailsLabel -row 1 -column 2 -columnspan 2 -sticky w -padx 8
        grid $window.slots -row 2 -column 0 -rowspan 3 -sticky nsew -padx {8 0}
        grid $window.scroll -row 2 -column 1 -rowspan 3 -sticky ns
        grid $window.details -row 2 -column 2 -sticky nsew -padx {8 0}
        grid $window.detailScroll -row 2 -column 3 -sticky ns
        grid $window.choiceLabel -row 3 -column 2 -columnspan 2 -sticky w -padx 8 -pady {6 0}
        grid $window.choice -row 4 -column 2 -columnspan 2 -sticky ew -padx 8
        grid $window.error -row 5 -column 0 -columnspan 4 -sticky w -padx 8
        grid $window.cancel -row 6 -column 0 -sticky w -padx 8 -pady 8
        grid $window.confirm -row 6 -column 2 -columnspan 2 -sticky e -padx 8 -pady 8
        grid columnconfigure $window 2 -weight 1
        grid rowconfigure $window 2 -weight 1
        for {set index 1} {$index <= [llength $frames]} {incr index} {
            $window.slots insert end "Slot $index (unmatched)"
        }
        bind $window.slots <<ListboxSelect>> [list [namespace current]::show_mapping_slot $window $reps $frames]
        bind $window.choice <<ComboboxSelected>> [list [namespace current]::choose_mapping_slot $window]
        bind $window <Escape> [list destroy $window]
        $window.slots selection set 0
        show_mapping_slot $window $reps $frames
        set previousGrab [grab current $window]
        if {$previousGrab ne ""} {
            set grabStatus [grab status $previousGrab]
        }
        update idletasks
        grab $window
        focus $window.slots
        tkwait window $window
        return $mappingResult
    } finally {
        if {[winfo exists $window]} {
            destroy $window
        }
        if {[info exists grabStatus] && [winfo exists $previousGrab]} {
            if {$grabStatus eq "global"} {
                grab -global $previousGrab
            } else {
                grab $previousGrab
            }
        }
        unset mappingChoices mappingResult
    }
}

::portable_snapshot::watch_viewmaster

# Parse save options with the shared loader parser; reject conflicting frame selectors.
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

# Register the snapshot loader without loading a snapshot during tool setup.
proc ::portable_snapshot::register_loader {} {
    variable loadSource
    set portable_load_library_only 1
    source $loadSource
}

::portable_snapshot::register_loader

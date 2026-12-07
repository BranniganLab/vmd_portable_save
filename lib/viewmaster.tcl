# ViewMaster 2.6 adapter: normalized records, identity evidence, traces, and mapping UI.
# Definitions have no installation side effects; entrypoint setup/discovery calls install.
namespace eval ::portable_viewmaster {}

# Observe ViewMaster state writes and deletions. Only native saves establish
# new slot identities and replace bundle links. Reconciliation also writes
# these fields, but must preserve links to unloaded molecules.
proc ::portable_viewmaster::invalidate_view_slots {arrayName key operation} {
    variable thumbnailMolecules
    if {$key eq ""} {
        set thumbnailMolecules {}
    } elseif {[regexp {^([0-9]+),thumb$} $key -> id]} {
        dict unset thumbnailMolecules $id
    }
    variable viewSlots
    if {$operation eq "unset" && [llength [info commands ::portable_snapshot::forget_view]]} {::portable_snapshot::forget_view $key}
    if {$key eq ""} {
        set viewSlots {}
    } elseif {[regexp {^([^,]+),(mols|reps|frames)$} $key -> id field]} {
        dict unset viewSlots $id
        if {$operation ne "write"} return
        # ViewMaster 2.6 writes mols, reps and frames in order. By the time
        # it tries to autosave the session file, those changes have taken effect.
        # Check the writer so automatic slot updates keep their bundle links.
        set writer [info frame -1]
        if {![dict exists $writer proc] || [dict get $writer proc] ne "::ViewMaster::do_save"} return
        if {$field eq "mols" && [llength [info commands ::portable_snapshot::forget_view]]} {
            ::portable_snapshot::forget_view $key
        } elseif {$field eq "frames"} {
            dict set viewSlots $id [molinfo list]
        }
    }
}

# Align complete views to the live molecule order before ViewMaster processes a change.
# Prefer confirmed per-view slot order and refresh it after reconciliation.
# Incomplete entries cannot supply slots. Colors, notes and thumbnails are global to a view.
proc ::portable_viewmaster::update_viewmaster_slots {command operation} {
    set live [molinfo list]
    variable viewSlots
    variable thumbnailMolecules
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
        set oldOrder $previous
        set verified 0
        if {[dict exists $viewSlots $id]} {
            set known [dict get $viewSlots $id]
            if {[lsort -integer $known] eq [lsort -integer $previous]} {
                set oldOrder $known
                set verified 1
            }
        }
        # Remember the photo's displayed molecules before the first slot edit.
        # A later export may restore deleted molecules from an associated bundle.
        if {![dict exists $thumbnailMolecules $id]} {
            set displayed {}
            foreach m $oldOrder record $states($id,mols) {
                if {[catch {dict get [decode_record_pairs $record] displayed} visible] ||
                    ![string is boolean -strict $visible]} {
                    set displayed unknown
                    break
                }
                if {$visible} {lappend displayed $m}
            }
            dict set thumbnailMolecules $id $displayed
        }
        foreach field {mols reps frames graphics} {
            if {![info exists states($id,$field)]} {
                continue
            }
            set slots {}
            set index 0
            foreach molid $live {
                set oldIndex [lsearch -exact $oldOrder $molid]
                if {$oldIndex >= 0} {
                    lappend slots [lindex $states($id,$field) $oldIndex]
                } else {
                    lappend slots [lindex [dict get $additions $field] $index]
                }
                incr index
            }
            set states($id,$field) $slots
        }
        if {$verified} {dict set viewSlots $id $live}
    }
    # The native callback now sees the reconciled order and has no slots to edit.
    set ::ViewMaster::oldlist $live
}

# Observe saves and keep ViewMaster 2.6 positional records aligned on molecule changes.
proc ::portable_viewmaster::install {} {
    variable thumbnailMolecules
    if {![info exists thumbnailMolecules]} {set thumbnailMolecules {}}
    variable viewSlots
    if {![info exists viewSlots]} {
        set viewSlots {}
    }
    if {[package provide ViewMaster] ne "2.6" ||
        ![llength [info commands ::ViewMaster::do_save]]} {
        return
    }
    # Retire the previous completion hook when re-sourcing in a live session.
    set saveHook ::portable_snapshot::remember_view_slots
    if {[list leave $saveHook] in [trace info execution ::ViewMaster::do_save]} {
        trace remove execution ::ViewMaster::do_save leave $saveHook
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
proc ::portable_viewmaster::catalog {} {
    ::portable_viewmaster::install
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

# Decode ViewMaster 2.6's list of key/value pairs into a dictionary.
proc ::portable_viewmaster::decode_record_pairs {pairs} {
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

# Convert saved scene state using verified or confirmed IDs, allowing newly added molecules.
proc ::portable_viewmaster::capture_saved {id} {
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
    set known {}
    if {[dict exists $viewSlots $saved]} {
        set known [dict get $viewSlots $saved]
    }
    set knownLive [lmap molid $known {
        if {$molid ni $live} { continue }
        set molid
    }]
    if {[llength $knownLive] == $count && $knownLive eq $known} {
        set slots $known
    } elseif {$count > 0} {
        set slots [resolve_mapping $id $records(reps) $records(frames) $live]
        foreach field {mols reps frames} {
            if {![info exists states($saved,$field)] || $states($saved,$field) ne $records($field)} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Saved slots changed while mapping $id. Retry the capture."
            }
        }
        dict set viewSlots $saved $slots
    } else {
        set slots {}
    }
    set diagnostics {}
    set molecules {}
    foreach molid $slots mol $records(mols) reps $records(reps) frame $records(frames) {
        set state [decode_record_pairs $mol]
        set outputReps {}
        foreach rep $reps {
            set rep [decode_record_pairs $rep]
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
    if {[info exists states($saved,graphics)] && [string trim [join $states($saved,graphics)]] ne ""} {
        lappend diagnostics [::portable_snapshot::omission GRAPHICS $id "Historical graphics for $id"]
    }
    return [dict create molecules $molecules colors $colors diagnostics $diagnostics]
}

# Resolve unverified slots interactively, then verify the accepted mapping against live data.
proc ::portable_viewmaster::resolve_mapping {id reps frames live} {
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
proc ::portable_viewmaster::validate_mapping {id reps frames live slots} {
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
            set expression [dict get [decode_record_pairs $rep] selection]
            if {[catch {atomselect $molid $expression frame [expr {max(0, $frame)}]} selection]} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                    "Slot $index in $id has an invalid selection for molecule $molid: $expression ($selection)"
            }
            $selection delete
        }
    }
}

# Show one slot's saved style and selection details, and load its current choice.
proc ::portable_viewmaster::show_mapping_slot {window reps frames} {
    variable mappingChoices
    set index [lindex [$window.slots curselection] 0]
    if {$index eq ""} {
        return
    }
    set details "Slot [expr {$index + 1}], saved frame [lindex $frames $index]"
    foreach record [lindex $reps $index] {
        set rep [decode_record_pairs $record]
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
proc ::portable_viewmaster::choose_mapping_slot {window} {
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
proc ::portable_viewmaster::confirm_mapping {window id reps frames live labels} {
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
proc ::portable_viewmaster::mapping_dialog {id reps frames live} {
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

# Remove only this adapter's traces and discard identity evidence missed while detached.
# Safe when ViewMaster commands/state have been removed; never invokes plugin callbacks.
proc ::portable_viewmaster::uninstall {} {
    foreach {command operation callback} {
        ::ViewMaster::do_save leave ::portable_snapshot::remember_view_slots
        ::ViewMaster::update_molecules enter ::portable_snapshot::update_viewmaster_slots
    } {
        if {[llength [info commands $command]] &&
            [list $operation $callback] in [trace info execution $command]} {
            trace remove execution $command $operation $callback
        }
    }
    set callback ::portable_snapshot::invalidate_view_slots
    if {[list {write unset} $callback] in [trace info variable ::ViewMaster::states]} {
        trace remove variable ::ViewMaster::states {write unset} $callback
    }
    variable viewSlots
    set viewSlots {}
}

# Forward state changes without adding a frame between the writer and the trace.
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

# Decode ViewMaster 2.6's list of key/value pairs into a dictionary.
# Compatibility forwarding entrypoint; implementation and state belong to the adapter.
proc ::portable_snapshot::decode_record_pairs {pairs} {
    tailcall ::portable_viewmaster::decode_record_pairs $pairs
}

# Convert saved scene state using verified or confirmed IDs, allowing newly added molecules.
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

# Preserve the original listing command for existing callers.
proc ::portable_save_views {} {
    return [::portable_snapshot::list_views]
}

# Decode a validated optional thumbnail. The caller owns the Tk image.
proc ::portable_viewmaster::read_thumbnail {root entry} {
    if {![dict exists $entry thumbnail]} {return {}}
    return [decode_thumbnail $root/[dict get $entry thumbnail]]
}

# Load a PNG from a validated path. Return an empty result if Tk cannot decode it.
proc ::portable_viewmaster::decode_thumbnail {path} {
    if {[catch {image create photo -format png -file $path} img]} {return {}}
    return $img
}

# Compare the original photo membership with the final exported view, including
# retained molecules. Unknown identities cannot establish a matching photo.
proc ::portable_viewmaster::thumbnail_matches {snapshot view} {
    variable thumbnailMolecules
    if {![regexp {^viewmaster:([0-9]+)$} $view -> n] ||
        ![info exists thumbnailMolecules] || ![dict exists $thumbnailMolecules $n]} {return 1}
    set original [dict get $thumbnailMolecules $n]
    if {$original eq "unknown"} {return 0}
    set displayed {}
    dict for {id state} [dict get $snapshot views $view molecules] {
        if {![dict get $state displayed]} continue
        if {[dict exists $snapshot molecules $id]} {
            set m [dict get $snapshot molecules $id sourceMolid]
        } else {
            set row [dict get $snapshot inherited $id]
            set m [dict get $row live]
            if {$m eq ""} {
                if {![dict exists $row formerLive]} {return 0}
                set m [dict get $row formerLive]
            }
        }
        lappend displayed $m
    }
    return [expr {[lsort -integer $original] eq [lsort -integer $displayed]}]
}

# Return a live screenshot owned by the caller, or empty if capture is unavailable.
proc ::portable_viewmaster::capture_live_thumbnail {} {
    if {![llength [info commands image]] ||
        ![llength [info commands ::ViewMaster::save_screenshot]]} {return {}}
    if {[catch {display update; ::ViewMaster::save_screenshot} photo]} {return {}}
    return $photo
}

# Write an available photo and return the updated catalog entry. openingPhoto
# belongs to the caller. Native saved photos remain owned by ViewMaster.
proc ::portable_viewmaster::store_thumbnail {root index entry {openingPhoto {}}} {
    set id [dict get $entry id]
    if {$id eq "current"} {
        set img $openingPhoto
    } elseif {[regexp {^viewmaster:([0-9]+)$} $id -> n]} {
        if {![info exists ::ViewMaster::states($n,thumb)]} {return $entry}
        set img $::ViewMaster::states($n,thumb)
    } else {
        return $entry
    }
    set path views/v$index.png
    if {![llength [info commands image]] || $img ni [image names]} {return $entry}
    if {[catch {$img write $root/$path -format png}]} {file delete $root/$path; return $entry}
    dict set entry thumbnail $path
    return $entry
}

# Check GUI import prerequisites before creating any molecules.
proc ::portable_viewmaster::prepare {} {
    if {![llength [info commands wm]] || [catch {package require ViewMaster 2.6}] || [package provide ViewMaster] ne "2.6"} {
        error "ViewMaster 2.6 and Tk are required. Load with -viewmaster off instead."
    }
    if {[llength [molinfo list]] || [llength $::ViewMaster::viewlist]} {
        error "Open an empty VMD session to restore ViewMaster views."
    }
    ::ViewMaster::init
    install
}

# Disable native selected-view actions while the separate live view is displayed.
proc ::portable_viewmaster::selection_changed {args} {
    if {![winfo exists .viewmaster.top2]} return
    set state [expr {$::ViewMaster::current_view in $::ViewMaster::viewlist ? "normal" : "disabled"}]
    foreach button {save dup del} {.viewmaster.top2.$button configure -state $state}
}

# Rebuild native editable records from the restored scene. Return native-to-bundle IDs.
# Older embedded loaders omit the final verification command. Roll back partial widgets,
# slot mappings and photos on failure and always restore native autosave.
# Report only new diagnostics when reapplying the initial view. If supplied,
# accept receives the view links and can reject the load before rollback ends.
proc ::portable_viewmaster::restore {root bundle mapping initial policy diagnosticsVar {verify {}} {accept {}}} {
    upvar 1 $diagnosticsVar diagnostics
    variable viewSlots
    upvar #0 ::ViewMaster::states states ::ViewMaster::viewlist ids ::ViewMaster::imageid next
    set first $next
    set selected -1
    set savedAuto $::ViewMaster::autosave
    set ::ViewMaster::autosave 0
    set links {}
    set repeatedDiagnostics {}
    try {
        foreach entry [dict get $bundle catalog] {
            ::portable_common::progress "Restoring ViewMaster views" [llength $ids] [llength [dict get $bundle catalog]]
            set v [dict get $entry id]
            if {$v eq "current"} continue
            set reports [expr {$v eq $initial ? "repeatedDiagnostics" : "diagnostics"}]
            ::portable_load::apply_view [dict get $bundle views $v] $mapping $policy $reports
            set n $next
            incr next
            lappend ids $n
            set img [read_thumbnail $root $entry]
            if {$img eq ""} {
                if {[catch {display update; ::ViewMaster::save_screenshot} img]} {
                    lappend diagnostics [dict create code THUMBNAIL action warn subject $v message "Could not render $v. Using a placeholder."]
                    set img [image create photo -width 50 -height 50]
                    $img put gray -to 0 0 50 50
                }
            }
            set states($n,thumb) $img
            foreach field {mols reps frames colors colordefs colorscale graphics} reader {
                save_molecules save_reps save_frames save_colors save_colordefs save_colorscale save_graphics
            } {set states($n,$field) [::ViewMaster::$reader]}
            set states($n,note) [dict get $entry note]
            ::ViewMaster::add_widgets $n $img
            dict set viewSlots $n [molinfo list]
            dict set links viewmaster:$n $v
            if {$v eq $initial} {set selected $n}
        }
        ::portable_load::apply_view [dict get $bundle views $initial] $mapping $policy repeatedDiagnostics
        foreach diagnostic $repeatedDiagnostics {
            if {$diagnostic ni $diagnostics} {lappend diagnostics $diagnostic}
        }
        set hook ::portable_viewmaster::selection_changed
        if {[list write $hook] ni [trace info variable ::ViewMaster::current_view]} {
            trace add variable ::ViewMaster::current_view write $hook
        }
        set ::ViewMaster::current_view $selected
        if {$verify ne ""} {{*}$verify}
        if {$accept ne ""} {{*}$accept $links}
        return $links
    } on error {message opts} {
        foreach n $ids {
            catch {destroy .viewmaster.views.$n}
            catch {image delete $states($n,thumb)}
            dict unset viewSlots $n
            array unset states $n,*
        }
        set ids {}
        set next $first
        set ::ViewMaster::current_view -1
        return -options $opts $message
    } finally {set ::ViewMaster::autosave $savedAuto}
}

# Run in a fresh VMD text-mode process with startup preferences disabled.

namespace eval ::viewmaster_probe {}

# Print a checkpoint that survives a VMD crash.
proc ::viewmaster_probe::report {message} {
    puts $message
    flush stdout
}

# Substitute a thumbnail in text mode or simulate a failed capture.
proc ::viewmaster_probe::thumbnail {} {
    variable failThumbnail
    if {[info exists failThumbnail]} {
        error "Simulated ViewMaster thumbnail failure."
    }
    return probe-thumbnail
}

# Stand in for Tk widget and button updates in text mode.
proc ::viewmaster_probe::skip_widgets {args} {}

# Report failures from the native molecule callback even if VMD suppresses them.
proc ::viewmaster_probe::molecule_update_result {command code result operation} {
    if {$code != 0} {
        report "ViewMaster molecule update failed. $result"
    }
}

# Install the same molecule notification that ViewMaster registers in its window.
proc ::viewmaster_probe::watch_molecules {} {
    ::ViewMaster::update_molecules
    trace add execution ::ViewMaster::update_molecules leave ::viewmaster_probe::molecule_update_result
    trace add variable ::vmd_initialize_structure write ::ViewMaster::update_molecules
}

# Log each view's positional record lengths, representation counts, and saved frames.
proc ::viewmaster_probe::report_slots {phase} {
    report "$phase. Live molecules [molinfo list]. ViewMaster tracked molecules $::ViewMaster::oldlist."
    foreach id $::ViewMaster::viewlist {
        set summary {}
        foreach field {mols reps frames} {
            if {[info exists ::ViewMaster::states($id,$field)]} {
                set value $::ViewMaster::states($id,$field)
                lappend summary "$field [llength $value]"
                if {$field eq "reps"} {
                    lappend summary "representations per slot {[lmap slot $value {llength $slot}]}"
                } elseif {$field eq "frames"} {
                    lappend summary "saved frames {$value}"
                }
            } else {
                lappend summary "$field missing"
            }
        }
        report "  viewmaster:$id has [join $summary {, }]."
    }
}

# Restore each native entry and verify its live frames and representation settings.
proc ::viewmaster_probe::switch_views {ids phase} {
    report_slots $phase
    foreach id $ids {
        report "Restoring viewmaster:$id."
        ::ViewMaster::do_restore $id
        if {[::ViewMaster::save_frames] ne $::ViewMaster::states($id,frames) ||
            [::ViewMaster::save_reps] ne $::ViewMaster::states($id,reps)} {
            error "Frames or representations differ from the records for viewmaster:$id."
        }
    }
}

# Log a traced VMD or ViewMaster event by variable name and index.
proc ::viewmaster_probe::record_event {name key operation} {
    report "During portable save, $operation $name with index {$key}."
}

# Export to temporary storage, compare live and saved records, then restore each entry.
proc ::viewmaster_probe::resave {ids} {
    set variables {::vmd_frame ::vmd_initialize_structure ::ViewMaster::states ::ViewMaster::viewlist}
    set live [molinfo list]
    set frames [::ViewMaster::save_frames]
    set viewlist $::ViewMaster::viewlist
    set current $::ViewMaster::current_view
    set tracked $::ViewMaster::oldlist
    set states [lsort -stride 2 -index 0 [array get ::ViewMaster::states]]
    set channel [file tempfile destination]
    close $channel
    file delete -- $destination
    foreach name $variables {
        trace add variable $name {write unset} ::viewmaster_probe::record_event
    }
    try {
        report "Starting portable_save with all views."
        set result [portable_save $destination -views all -result dict]
        set expectedViews [linsert [lmap id $ids {format "viewmaster:%s" $id}] 0 current]
        if {[dict get $result views] ne $expectedViews} {
            error "The exported view catalog differs from the expected catalog."
        }
    } finally {
        foreach name $variables {
            trace remove variable $name {write unset} ::viewmaster_probe::record_event
        }
        file delete -force -- $destination
    }
    set liveChanged [expr {$live ne [molinfo list] || $frames ne [::ViewMaster::save_frames]}]
    set catalogChanged [expr {$viewlist ne $::ViewMaster::viewlist || $current ne $::ViewMaster::current_view ||
        $tracked ne $::ViewMaster::oldlist ||
        $states ne [lsort -stride 2 -index 0 [array get ::ViewMaster::states]]}]
    if {$liveChanged} {
        report "Portable save changed the live molecule order or active frames."
    }
    if {$catalogChanged} {
        report "Portable save changed the ViewMaster catalog or records."
    }
    switch_views $ids "After portable save"
    if {$liveChanged || $catalogChanged} {
        error "The live scene or ViewMaster records differed after portable save."
    }
    report "Portable save preserved the live molecule order, frames, and ViewMaster records."
}

# Recreate native entries from the loaded configuration and compare switching across a save.
proc ::viewmaster_probe::check_configuration {root directory policy} {
    source [file join $root portable_save.tcl]
    set result [portable_load $directory -compatibility $policy -result dict]
    foreach diagnostic [dict get $result diagnostics] {
        if {[dict get $diagnostic code] eq "UNSUPPORTED_VISUAL"} {
            report [dict get $diagnostic message]
        }
    }
    watch_molecules
    set ids {}
    foreach entry [portable_load -list -result dict] {
        set id [dict get $entry id]
        if {![regexp {^viewmaster:([0-9]+)$} $id -> nativeID]} {
            continue
        }
        portable_load -view $id
        ::ViewMaster::do_save $nativeID
        set ::ViewMaster::states($nativeID,note) [dict get $entry note]
        lappend ids $nativeID
    }
    if {![llength $ids]} {
        error "The configuration directory has no saved ViewMaster views."
    }
    switch_views $ids "Before portable save"
    resave $ids
}

# Reproduce stale slots with native ViewMaster and verify the adapter prevents them.
proc ::viewmaster_probe::check_stale_slots {root mode} {
    if {$mode eq "save"} {
        source [file join $root portable_save.tcl]
    }
    watch_molecules
    set fixture [file join $root tests fixtures two-atom.xyz]
    mol new $fixture type xyz waitfor all
    variable failThumbnail 1
    set failed [catch {::ViewMaster::do_save 0} reason]
    unset failThumbnail
    if {!$failed || $reason ne "Simulated ViewMaster thumbnail failure."} {
        error "Expected ViewMaster thumbnail capture to fail."
    }
    report_slots "After the thumbnail failure"
    set extra [mol new $fixture type xyz waitfor all]
    report_slots "After adding a molecule with an incomplete entry"
    if {($extra in $::ViewMaster::oldlist) != ($mode eq "save")} {
        error "Unexpected ViewMaster molecule tracking after the incomplete entry."
    }
    ::ViewMaster::do_save 1
    molinfo $extra set frame 1
    mol modstyle 0 $extra VDW
    ::ViewMaster::do_save 2
    switch_views {1 2} "Before deleting the additional molecule"
    if {$mode eq "save"} {
        resave {1 2}
    }
    mol delete $extra
    if {$mode eq "save"} {
        switch_views {1 2} "After deleting the additional molecule"
        return
    }
    report_slots "After deleting the additional molecule"
    if {[llength $::ViewMaster::states(1,mols)] <= [molinfo num]} {
        error "Expected ViewMaster to retain a slot for the deleted molecule."
    }
    set failed [catch {::ViewMaster::do_restore 1} reason options]
    if {!$failed || $reason ne {expected integer but got ""} ||
        ![string match {*restore_molecules*} [dict get $options -errorinfo]]} {
        error "Expected the stale molecule slot error. Restore returned $reason"
    }
    report "Reproduced the switching error with control mode $mode."
    report [dict get $options -errorinfo]
}

if {[catch {
    set root [file dirname [file dirname [file normalize [info script]]]]
    lassign $argv action input policy
    if {$action eq "configuration" && [llength $argv] in {2 3} && $policy in {{} strict best-effort}} {
        if {$policy eq ""} {set policy strict}
        set check [list ::viewmaster_probe::check_configuration $root $input $policy]
    } elseif {$action eq "control" && [llength $argv] == 2 && $input in {native save}} {
        set check [list ::viewmaster_probe::check_stale_slots $root $input]
    } else {
        error "Use -args configuration directory ?strict|best-effort? or -args control native|save."
    }
    package require -exact ViewMaster 2.6
    set ::ViewMaster::autosave 0
    interp alias {} ::ViewMaster::save_screenshot {} ::viewmaster_probe::thumbnail
    foreach command {add_widgets update_buttons} {
        interp alias {} ::ViewMaster::$command {} ::viewmaster_probe::skip_widgets
    }
    ::viewmaster_probe::report "VMD [vmdinfo version], Tcl [info patchlevel], ViewMaster [package present ViewMaster]."
    {*}$check
} reason options]} {
    puts stderr "FAIL: $reason"
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: ViewMaster switching diagnostic}
quit

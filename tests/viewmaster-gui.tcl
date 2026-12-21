# Run as VMD's -startup script from the repository root in a fresh graphical process.
# Report results to VMD_PORTABLE_TEST_LOG and use only a private temporary bundle.
set log [open $::env(VMD_PORTABLE_TEST_LOG) w]
# Fail a GUI acceptance check with its expression.
proc check {expression} {
    if {![uplevel 1 [list expr $expression]]} {error "Failed $expression"}
}
# Require the exported view and check whether its catalog entry includes a photo.
proc check_view_thumbnail {bundle id expected} {
    set catalog {}
    foreach entry [dict get $bundle catalog] {
        dict set catalog [dict get $entry id] $entry
    }
    check {[dict exists $bundle views $id]}
    check {[dict exists $catalog $id]}
    check {[dict exists $catalog $id thumbnail] == $expected}
}

# Pump Tk events until the caller's dialog condition is true, or fail with a timeout.
proc wait_for_bundle_dialog {condition} {
    set deadline [expr {[clock milliseconds] + 5000}]
    while {![uplevel 1 [list expr $condition]]} {
        if {[clock milliseconds] >= $deadline} {error "Timed out waiting for $condition"}
        set timer [after 20 {set ::bundleDialogReady 1}]
        try {vwait ::bundleDialogReady} finally {
            after cancel $timer
            unset -nocomplain ::bundleDialogReady
        }
    }
}
# Compare the requested viewport height with the content and screen-based cap.
proc check_bundle_viewport_height {canvas content} {
    set cap [expr {max(1, min(480, [winfo screenheight $canvas] - 350))}]
    check {[$canvas cget -height] == min([winfo height $content], $cap)}
}

# Restore an editable view from a private bundle copy with a stored PNG, a
# missing PNG, and a damaged PNG whose screenshot fallback also fails.
proc check_thumbnail_restore {source bundle entry} {
    file copy -- $source $bundle
    set path $bundle/[dict get $entry thumbnail]
    set photo [image create photo -width 13 -height 9]
    try {
        $photo put #123456 -to 0 0 13 9
        $photo write $path -format png
    } finally {image delete $photo}

    set autosave $::ViewMaster::autosave
    rename ::ViewMaster::save_screenshot ::ViewMaster::actual_save_screenshot
    # Count fallback calls and give successful captures a recognizable image.
    proc ::ViewMaster::save_screenshot {} {
        incr ::thumbnailFallbackCalls
        if {$::rejectThumbnailCapture} {error "Injected screenshot failure"}
        set photo [image create photo -width 11 -height 7]
        $photo put #abcdef -to 0 0 11 7
        return $photo
    }
    try {
        foreach mode {stored missing damaged} expectedCalls {0 1 1} {
            if {$mode eq "missing"} {file delete -- $path}
            if {$mode eq "damaged"} {
                set channel [open $path w]
                try {puts $channel "This file is not a PNG."} finally {close $channel}
            }
            set ::thumbnailFallbackCalls 0
            set ::rejectThumbnailCapture [expr {$mode eq "damaged"}]
            check {![llength [molinfo list]] && ![llength $::ViewMaster::viewlist]}
            set result [portable_load $bundle -viewmaster on -result dict]
            check {$::ViewMaster::autosave eq $autosave}
            check {$::thumbnailFallbackCalls == $expectedCalls}
            check {[llength $::ViewMaster::viewlist] == 1}
            set id [lindex $::ViewMaster::viewlist 0]
            set image $::ViewMaster::states($id,thumb)
            set reports [lsearch -all -inline -glob [dict get $result diagnostics] {code THUMBNAIL *}]
            switch -- $mode {
                stored {
                    check {[image width $image] == 13 && [image height $image] == 9}
                    check {[$image get 0 0] eq {18 52 86} && $reports eq ""}
                }
                missing {
                    check {[image width $image] == 11 && [image height $image] == 7}
                    check {[$image get 0 0] eq {171 205 239} && $reports eq ""}
                }
                damaged {
                    check {[image width $image] == 50 && [image height $image] == 50}
                    set gray [lmap component [winfo rgb . gray] {expr {$component / 257}}]
                    check {[$image get 0 0] eq $gray}
                    check {[llength $reports] == 1 && [dict get [lindex $reports 0] subject] eq [dict get $entry id]}
                }
            }
            set ::ViewMaster::autosave 0
            ::ViewMaster::do_delete $id
            set ::ViewMaster::autosave $autosave
            mol delete all
        }
    } finally {
        set ::ViewMaster::autosave $autosave
        unset -nocomplain ::thumbnailFallbackCalls ::rejectThumbnailCapture
        rename ::ViewMaster::save_screenshot {}
        rename ::ViewMaster::actual_save_screenshot ::ViewMaster::save_screenshot
    }
}
# Change the displayed frame in the mapping dialog and verify the opening
# view and its PNG still describe the same frame.
proc check_opening_thumbnail_timing {path molid viewID} {
    set original [molinfo $molid get frame]
    set ::thumbnailTimingMolecule $molid
    unset -nocomplain ::thumbnailTimingPhoto
    rename ::portable_viewmaster::mapping_dialog ::portable_viewmaster::actual_mapping_dialog
    rename ::ViewMaster::save_screenshot ::ViewMaster::actual_save_screenshot
    # Simulate a display change while the mapping dialog processes callbacks.
    proc ::portable_viewmaster::mapping_dialog {id reps frames live} {
        molinfo $::thumbnailTimingMolecule set frame 1
        return $live
    }
    # Mark the photo with a color that identifies the displayed frame.
    proc ::ViewMaster::save_screenshot {} {
        set frame [molinfo $::thumbnailTimingMolecule get frame]
        set photo [image create photo -width 1 -height 1]
        $photo put [expr {$frame == 0 ? "#123456" : "#abcdef"}] -to 0 0
        set ::thumbnailTimingPhoto $photo
        return $photo
    }
    try {
        molinfo $molid set frame 0
        dict unset ::portable_viewmaster::viewSlots $viewID
        portable_save $path -estimate -views all
        check {![info exists ::thumbnailTimingPhoto]}
        molinfo $molid set frame 0
        dict unset ::portable_viewmaster::viewSlots $viewID
        portable_save $path -views all
        check {[molinfo $molid get frame] == 1}
        check {$::thumbnailTimingPhoto ni [image names]}
        set bundle [::portable_format::validate_configuration_records $path]
        check {[dict get $bundle views current molecules m0 frame] == 0}
        set photo [::portable_viewmaster::read_thumbnail $path [lindex [dict get $bundle catalog] 0]]
        try {check {[$photo get 0 0] eq {18 52 86}}} finally {image delete $photo}
    } finally {
        molinfo $molid set frame $original
        unset -nocomplain ::thumbnailTimingMolecule ::thumbnailTimingPhoto
        rename ::ViewMaster::save_screenshot {}
        rename ::ViewMaster::actual_save_screenshot ::ViewMaster::save_screenshot
        rename ::portable_viewmaster::mapping_dialog {}
        rename ::portable_viewmaster::actual_mapping_dialog ::portable_viewmaster::mapping_dialog
    }
}

set ch [file tempfile root]
close $ch
file delete $root
file mkdir $root
if {[catch {
    source portable_save.tcl
    foreach {bytes expected} {0 {0 B} 194000 {190 KB} 1790000000 {1.8 GB} 48200000000 {48 GB} 999999 {1.0 MB}} {
        check {[::portable_snapshot::human $bytes] eq $expected}
    }
    if {[info exists ::env(VMD_TEST_VIEWMASTER)]} {source $::env(VMD_TEST_VIEWMASTER)}
    package require ViewMaster
    set ::ViewMaster::sessionfile $root/native.vmd
    ::ViewMaster::init
    update
    set menu .viewmaster.menubar.file.menu
    check {[$menu index "Save Bundle…"] ne "none"}
    set end [$menu index end]
    source portable_save.tcl
    ::ViewMaster::init
    check {[$menu index end] == $end}
    set m [mol new tests/fixtures/three-atom.psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd waitfor all molid $m
    update
    ::ViewMaster::do_save
    set id $::ViewMaster::current_view
    set ::ViewMaster::states($id,note) First
    atomselect macro bundleonlymacro all
    atomselect macro existingtestmacro all
    material add BundleOnlyMaterial
    check_opening_thumbnail_timing $root/thumbnail-timing $m $id
    portable_save $root/scene -views all -title "Previous title" -description "Previous description"
    # Cancel at the last safe point to exercise rollback of a completed stage.
    proc cancel_at_publish {label done total} {
        if {$label eq "Publishing bundle"} {set ::portable_common::cancel 1}
    }
    set before [::portable_snapshot::signature $root/scene]
    set ::portable_common::observer cancel_at_publish
    check {[catch {portable_save $root/scene -overwrite on} why] && [string match *cancelled* $why]}
    set ::portable_common::observer {}
    check {$before eq [::portable_snapshot::signature $root/scene]}
    # Simulate a staging cleanup failure after cancellation at publication.
    proc refuse_stage_cleanup {command operation} {
        if {[lrange $command 1 3] eq {delete -force --} &&
            [string match {*cleanup*stage*} [file tail [lindex $command end]]]} {
            error "Simulated staging cleanup failure"
        }
    }
    # Install the failure only after the staging directory has been written.
    proc cancel_with_cleanup_failure {label done total} {
        if {$label eq "Publishing bundle"} {
            trace add execution ::file enter refuse_stage_cleanup
            set ::portable_common::cancel 1
        }
    }
    # Delete and append a frame mid-export, leaving the final frame count unchanged.
    proc reindex_during_save {label done total} {
        if {[string match {Writing frame data*} $label]} {
            set ::portable_common::observer {}
            animate delete beg 0 end 0 $::m
            animate dup $::m
        }
    }
    set temporary [mol new tests/fixtures/three-atom.psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd waitfor all molid $temporary
    set originalMolecule $m
    set m $temporary
    set ::portable_common::observer reindex_during_save
    check {[catch {portable_save $root/reindexed -all} why] && [string match {*frames changed during export*} $why]}
    check {![file exists $root/reindexed]}
    mol delete $temporary
    set m $originalMolecule
    set ::portable_common::observer cancel_with_cleanup_failure
    try {
        check {[catch {portable_save $root/cleanup} why]}
        if {![string match {*cancelled*Could not remove staging directory*} $why]} {error $why}
        check {![file exists $root/.cleanup.portable-save.lock]}
    } finally {
        trace remove execution ::file enter refuse_stage_cleanup
        set ::portable_common::observer {}
    }
    $menu invoke "Save Bundle…"
    update
    set body $::portable_ui::body
    set originalPath $::portable_ui::form(path)
    rename tk_chooseDirectory original_chooseDirectory
    # Simulate native directory selections inside the private test directory.
    proc tk_chooseDirectory {args} {return $::chosenDirectory}
    try {
        set top .portableBundle.top
        set ::chosenDirectory $root
        $top.b invoke
        check {[$top.parent get] eq $root && [$top.name get] eq "scene"}
        foreach invalid {{} . .. ../other /tmp a/b ~} {
            $top.name delete 0 end
            $top.name insert 0 $invalid
            ::portable_ui::refresh
            check {$::portable_ui::form(path) eq ""}
            check {[.portableBundle.foot.go instate disabled]}
        }
        $top.name delete 0 end
        $top.name insert 0 "new scene"
        set ::chosenDirectory {}
        $top.b invoke
        check {$::portable_ui::form(path) eq [file join $root "new scene"]}
        check {![file exists "$root/new scene"]}
        set ::chosenDirectory $root
        $top.existing invoke
        ::portable_ui::refresh
        check {[.portableBundle.foot.go instate disabled]}
        check {[string match {*different bundle name*} $::portable_ui::summary]}
        set ::chosenDirectory $originalPath
        $top.existing invoke
        check {[$top.parent get] eq [file dirname $originalPath] && [$top.name get] eq "scene"}
        update
    } finally {
        rename tk_chooseDirectory {}
        rename original_chooseDirectory tk_chooseDirectory
    }
    check {[winfo manager $body.advanced] eq "pack"}
    check {![winfo exists $body.advanced.timing]}
    check {[$body.advanced.validate instate !disabled]}
    check {[winfo exists .portableBundle]}
    check {![winfo exists $body.label]}
    check {[$body.meta.label cget -text] eq "Note (optional)"}
    check {[$body.meta.note get 1.0 end-1c] eq "Previous title\n\nPrevious description"}
    check_bundle_viewport_height [winfo parent $body] $body
    check {[winfo viewable .portableBundle.foot.go]}
    pack [ttk::frame $body.extraRows -height 600] -fill x
    update idletasks
    set canvas [winfo parent $body]
    check {[winfo height $canvas] < [winfo height $body]}
    check {[lindex [$canvas yview] 1] < 1.0}
    check {[winfo viewable .portableBundle.foot.go]}
    pack [ttk::entry $body.lastField]
    update idletasks
    focus -force $body.lastField
    update
    check {[lindex [$canvas yview] 0] > 0}
    check {[winfo rooty $body.lastField] + [winfo height $body.lastField] <=
        [winfo rooty $canvas] + [winfo height $canvas]}
    focus $body.table.frames$m
    update
    check {[winfo rooty $body.table.frames$m] >= [winfo rooty $canvas]}
    destroy $body.lastField
    destroy $body.extraRows
    update idletasks
    check_bundle_viewport_height $canvas $body
    check {[winfo ismapped $body.meta.note]}
    check {[winfo ismapped $body.advanced.validate] && !$::portable_ui::form(validate)}
    check {![winfo exists $body.views]}
    check {[dict get [::portable_ui::refresh_save_controls_and_get_args] -views] eq "all"}
    $body.meta.note insert end "\nUnsaved edit"
    set extra [mol new tests/fixtures/three-atom.psf waitfor all]
    wait_for_bundle_dialog {[winfo exists $body.table.size$extra]}
    check {[winfo exists $body.table.size$extra]}
    mol addfile tests/fixtures/three-atom.dcd waitfor all molid $extra
    wait_for_bundle_dialog {[lindex [$body.table.frames$extra cget -values] 1] eq "All [molinfo $extra get numframes] frames"}
    $body.table.frames$extra current 1
    event generate $body.table.frames$extra <<ComboboxSelected>>
    wait_for_bundle_dialog {[string match "*([molinfo $extra get numframes] frames)" [$body.table.size$extra cget -text]]}
    set previousSize [$body.table.size$extra cget -text]
    set count [molinfo $extra get numframes]
    animate dup $extra
    wait_for_bundle_dialog {[$body.table.frames$extra get] eq "All [molinfo $extra get numframes] frames"}
    incr count
    check {[$body.table.frames$extra get] eq "All $count frames"}
    check {[$body.table.size$extra cget -text] ne $previousSize &&
        [string match "*($count frames)" [$body.table.size$extra cget -text]]}
    check {[.portableBundle.foot.go instate !disabled]}
    mol delete $extra
    wait_for_bundle_dialog {![winfo exists $body.table.size$extra]}
    check {![winfo exists $body.table.size$extra]}
    check {[$body.meta.note get 1.0 end-1c] eq "Previous title\n\nPrevious description\nUnsaved edit"}
    set table $body.table
    check {[.portableBundle.foot.go cget -text] eq "Save Bundle"}
    check {[.portableBundle.foot.reset cget -text] eq "Reset"}
    check {[$body.advanced.validate cget -text] eq "Verify saved trajectories (takes longer)"}
    check {[lindex [$table.frames$m cget -values] 0] eq "Frames used by views"}
    check {[lindex [$table.frames$m cget -values] end] eq "Frame range"}
    check {![winfo exists $body.tools]}
    mol smoothrep $m 0 1
    ::portable_ui::refresh
    check {[string match {*Trajectory smoothing is enabled*} $::portable_ui::summary]}
    check {[.portableBundle.foot.go instate !disabled]}
    $table.frames$m current 1
    event generate $table.frames$m <<ComboboxSelected>>
    ::portable_ui::refresh
    check {[$table.frames$m get] eq "All 3 frames"}
    check {![string match {*Trajectory smoothing is enabled*} $::portable_ui::summary]}
    mol smoothrep $m 0 0
    check {[winfo manager $table.range$m] eq ""}
    $table.frames$m current 2
    event generate $table.frames$m <<ComboboxSelected>>
    ::portable_ui::refresh
    check {[winfo manager $table.range$m.first] eq "pack"}
    check {[winfo manager $table.range$m.last] eq ""}
    $table.range$m.first delete 0 end
    $table.range$m.first insert 0 999
    wait_for_bundle_dialog {[.portableBundle.foot.go instate disabled]}
    check {[.portableBundle.foot.go instate disabled]}
    foreach invalid {all now required -1 1.5 {}} {
        $table.range$m.first delete 0 end
        $table.range$m.first insert 0 $invalid
        ::portable_ui::refresh
        check {[.portableBundle.foot.go instate disabled]}
        check {[string match "*nonnegative integer*molecule $m*" $::portable_ui::summary]}
    }
    $table.range$m.first delete 0 end
    $table.range$m.first insert 0 0
    wait_for_bundle_dialog {[.portableBundle.foot.go instate !disabled]}
    check {[.portableBundle.foot.go instate !disabled]}
    $table.frames$m current 3
    event generate $table.frames$m <<ComboboxSelected>>
    ::portable_ui::refresh
    check {[winfo manager $table.range$m.last] eq "pack"}
    check {[winfo manager $table.range$m.skip] eq "pack"}
    check {[$table.top$m.menu entrycget end -label] eq "Choose file…"}
    rename tk_getOpenFile originalFilePicker
    # Return a known topology when the menu opens the chooser.
    proc tk_getOpenFile {args} {return [file normalize tests/fixtures/three-atom.psf]}
    $table.top$m.menu invoke end
    ::portable_ui::refresh
    check {[$table.top$m cget -text] eq "three-atom.psf"}
    rename tk_getOpenFile {}
    rename originalFilePicker tk_getOpenFile
    # Count expensive operations without replacing their implementations.
    proc count_preview_calls {command operation} {
        incr ::calls([namespace tail [lindex $command 0]])
    }
    foreach op {capture_views validate_configuration_records} {
        set ::calls($op) 0
        trace add execution ::portable_snapshot::$op enter count_preview_calls
    }
    $table.action$m set "Views only"
    event generate $table.action$m <<ComboboxSelected>>
    check {[$table.frames$m instate disabled]}
    $table.action$m set "Data + views"
    event generate $table.action$m <<ComboboxSelected>>
    check {[$table.frames$m instate readonly] && [$table.top$m instate !disabled]}
    check {$::calls(capture_views) == 0}
    ::portable_ui::bulk reuse
    check {[$table.frames$m instate disabled]}
    ::portable_ui::refresh
    check {$::calls(capture_views) == 1 && $::calls(validate_configuration_records) == 0}
    check {[$table.h1 cget -text] eq "Update"}
    check {[$table.h4 cget -text] eq "Update size"}
    check {[$table.action$m cget -values] eq {{Data + views} {Views only}}}
    check {$::portable_ui::form(action,$m) eq "Views only"}
    check {[$table.frames$m get] eq "Previously saved"}
    check {[$table.top$m cget -text] eq "Previously saved"}
    check {[string match {Unchanged (* frames)} [$table.size$m cget -text]]}
    ::portable_ui::set_save_path $root/independent
    check {[$table.frames$m instate readonly] && [$table.top$m instate !disabled]}
    ::portable_ui::refresh
    check {![winfo exists .portableBundle.destination]}
    check {[$table.action$m cget -values] eq {{Data + views}}}
    check {[$table.action$m instate disabled]}
    check {[string match {This save will create a new bundle (estimated size *).*} [$body.saveEstimate cget -text]]}
    ::portable_ui::bulk reuse
    check {$::portable_ui::form(action,$m) eq "Data + views"}
    check {[regexp {^[0-9].* frames\)$} [$table.size$m cget -text]]}
    ::portable_ui::set_save_path $root/scene
    ::portable_ui::refresh
    check {![winfo exists .portableBundle.destination]}
    check {[$table.action$m instate !disabled]}
    check {$::portable_ui::form(action,$m) eq "Views only"}
    check {[lsearch -exact [pack slaves $body] $table] < [lsearch -exact [pack slaves $body] $body.meta]}
    update idletasks
    check {[string match {This save will replace the stored views (estimated write size *).*} [$body.saveEstimate cget -text]]}
    check {[winfo y $body.saveEstimate] > [winfo y $table]}
    check {[winfo y $body.saveEstimate] < [winfo y $body.meta]}
    ::portable_ui::set_save_path $root/independent
    ::portable_ui::bulk save
    ::portable_ui::set_save_path $root/scene
    check {$::portable_ui::form(action,$m) eq "Data + views"}
    $table.action$m set "Data + views"
    ::portable_ui::refresh
    check {[string match {This save will replace the stored molecular data and views (estimated write size *).*} [$body.saveEstimate cget -text]]}
    $table.action$m set "Views only"
    ::portable_ui::refresh
    check {[winfo manager $body.advanced.validationSpace] eq ""}
    $body.advanced.validate invoke
    ::portable_ui::refresh
    update idletasks
    check {[winfo ismapped $body.advanced.validationSpace]}
    check {[winfo width $body.advanced.validationSpace] >= [winfo reqwidth $body.advanced.validationSpace]}
    $body.advanced.validate invoke
    ::portable_ui::refresh
    check {[winfo manager $body.advanced.validationSpace] eq ""}
    ::portable_ui::show_completion "Loaded scene from a bundle\nLoad timings (seconds):\n  Total load: 1.0"
    set report .portableCompletion.report.text
    check {[string first "bundle\n\nLoad timings" [$report get 1.0 end-1c]] >= 0}
    check {[$report cget -state] eq "disabled"}
    destroy .portableCompletion
    rename ::portable_ui::show_completion ::portable_ui::native_completion
    # Capture completion messages for the remaining workflow checks.
    proc ::portable_ui::show_completion {message} {set ::messageBox $message}
    rename tk_messageBox nativeMessage
    # Record modal outcomes and approve replacement only in this private test directory.
    proc tk_messageBox {args} {
        set ::messageBox [dict get $args -message]
        if {[info exists ::swapManifest] && [string match {Replace the existing bundle*} $::messageBox]} {
            set channel [open $::swapManifest a]
            puts $channel " replacement 1"
            close $channel
            unset ::swapManifest
        }
        if {[info exists ::declineReplacement]} {return no}
        return yes
    }
    set manifestPath $root/scene/manifest.tcldata
    set before [::portable_format::read_data $manifestPath]
    set ::swapManifest $manifestPath
    .portableBundle.foot.go invoke
    check {[string match {*changed after confirmation*} $::messageBox]}
    check {[dict get [::portable_format::read_data $manifestPath] replacement] == 1}
    set channel [open $manifestPath w]
    puts $channel $before
    close $channel
    $body.meta.note delete 1.0 end
    $body.meta.note insert end "Editable scene\nSecond line"
    .portableBundle.foot.go invoke
    if {[winfo exists .portableBundle]} {error $::messageBox}
    check {![llength [lsearch -all -inline -glob [lmap timer [after info] {after info $timer}] {*::portable_ui::watch_save_scene*}]]}
    check {[string match {*Save timings (seconds)*} $::messageBox]}
    check {$::calls(validate_configuration_records) > 0}
    foreach op {capture_views validate_configuration_records} {
        trace remove execution ::portable_snapshot::$op enter count_preview_calls
    }
    set bundle [::portable_format::validate_configuration_records $root/scene]
    check {[dict get $bundle manifest initialView] eq "current"}
    check {[llength [dict get $bundle catalog]] == 2}
    check {[dict get $bundle manifest metadata title] eq ""}
    check {[dict get $bundle manifest metadata description] eq "Editable scene\nSecond line"}
    check {[dict get [lindex [dict get $bundle catalog] 0] thumbnail] eq "views/v0.png"}
    set entry [lindex [dict get $bundle catalog] 1]
    check {[dict exists $entry thumbnail]}
    portable_save $root/only-editable -views [list [dict get $entry id]]
    check {[catch {portable_load $root/scene -viewmaster on}]}
    ::ViewMaster::do_delete $id
    mol delete all
    # Discard pending autosaves from edits made before this load test.
    after cancel $::ViewMaster::save_after_id
    file delete $root/native.vmd
    check_thumbnail_restore $root/scene $root/thumbnail-restore $entry
    atomselect delmacro bundleonlymacro
    atomselect macro existingtestmacro protein
    material delete BundleOnlyMaterial
    check {"BundleOnlyMaterial" ni [material list]}
    # Reindex during native reconstruction, keeping the final frame count unchanged.
    proc shift_loaded_frames {label done total} {
        if {$label eq "Restoring ViewMaster views" && $done == 0} {
            set ::portable_common::observer {}
            set m [molinfo top]
            animate dup $m
            animate delete beg 0 end 0 $m
        }
    }
    set ::portable_common::observer shift_loaded_frames
    check {[catch {portable_load $root/scene -viewmaster on} why] && [string match {*frames changed during loading*} $why]}
    check {![llength [molinfo list]] && ![llength $::ViewMaster::viewlist] && $::ViewMaster::autosave}
    # Force a standalone load to fail after shared appearance and colors are applied.
    rename ::portable_load::apply_view ::portable_load::actual_apply_view
    # Modify appearance after applying the loaded view, then simulate a late failure.
    proc ::portable_load::apply_view {view mapping policy diagnosticsVar} {
        upvar 1 $diagnosticsVar diagnostics
        ::portable_load::actual_apply_view $view $mapping $policy diagnostics
        color change rgb red 0.1 0.2 0.3
        material change opacity Opaque 0.5
        display depthcue off
        mol delete $::previousTopForTest
        error "Late standalone load failure"
    }
    set ::previousTopForTest [mol new]
    set originalRgb [colorinfo rgb red]
    set originalMaterial [material settings Opaque]
    display depthcue on
    try {
        check {[catch {portable_load $root/scene} why] && [string match {*Late standalone load failure*} $why]}
        check {"bundleonlymacro" ni [atomselect macro]}
        check {[atomselect macro existingtestmacro] eq "protein"}
        check {[string match {*no longer exists*} $why]}
        check {[colorinfo rgb red] eq $originalRgb}
        check {[material settings Opaque] eq $originalMaterial}
        check {[display get depthcue] eq "on"}
        check {![llength [molinfo list]]}
    } finally {
        rename ::portable_load::apply_view {}
        rename ::portable_load::actual_apply_view ::portable_load::apply_view
    }
    # Delete the previous top during an otherwise successful load.
    proc delete_previous_top {label done total} {
        if {$label eq "Restoring appearance"} {mol delete $::previousTopForTest}
    }
    set ::previousTopForTest [mol new]
    set ::portable_common::observer delete_previous_top
    try {
        set result [portable_load $root/scene -result dict]
        check {[string match {*no longer exists*} [dict get $result diagnostics]]}
        check {[dict get [::portable_session::current] mapping] eq [dict get $result molecules]}
        check {"bundleonlymacro" in [atomselect macro]}
    } finally {
        set ::portable_common::observer {}
        mol delete all
        material delete BundleOnlyMaterial
        atomselect delmacro bundleonlymacro
    }
    # Replace bundle bytes after reconstruction verification but before reuse registration.
    file copy -- $root/scene $root/late-replacement
    rename ::portable_snapshot::loaded ::portable_snapshot::fixture_loaded
    # Change the load entrypoint immediately before the real association check.
    proc ::portable_snapshot::loaded {root manifest mapping links signature} {
        set channel [open $root/load.tcl a]
        try {puts $channel "# Replaced during registration"} finally {close $channel}
        tailcall ::portable_snapshot::fixture_loaded $root $manifest $mapping $links $signature
    }
    try {
        check {[catch {portable_load $root/late-replacement -viewmaster on} why] &&
            [string match {*bundle changed during loading*} $why]}
        check {![llength [molinfo list]] && ![llength $::ViewMaster::viewlist]}
    } finally {
        rename ::portable_snapshot::loaded {}
        rename ::portable_snapshot::fixture_loaded ::portable_snapshot::loaded
    }

    # A molecule introduced by a callback must survive a rejected native load.
    proc add_during_restore {label done total} {
        if {$label eq "Restoring ViewMaster views"} {
            set ::portable_common::observer {}
            set ::externalMolecule [mol new]
        }
    }
    set ::portable_common::observer add_during_restore
    try {
        check {[catch {portable_load $root/scene -viewmaster on} why] &&
            [string match {*molecule list changed during ViewMaster restoration*} $why]}
        check {[molinfo list] eq [list $::externalMolecule] && ![llength $::ViewMaster::viewlist]}
    } finally {
        set ::portable_common::observer {}
        if {[info exists ::externalMolecule]} {mol delete $::externalMolecule; unset ::externalMolecule}
    }
    # Cancel during native restoration, after molecule creation.
    proc cancel_load {label done total} {
        if {$label eq "Restoring ViewMaster views"} {
            set ::externalMolecule [mol new]
            material add ExternalMaterial
            set ::portable_common::cancel 1
        }
    }
    set ::portable_common::observer cancel_load
    check {[catch {portable_load $root/scene -viewmaster yes} why] && [string match *cancelled* $why]}
    check {[molinfo list] eq [list $::externalMolecule] && $::ViewMaster::autosave}
    check {"ExternalMaterial" in [material list]}
    mol delete $::externalMolecule
    material delete ExternalMaterial
    check {"BundleOnlyMaterial" ni [material list]}
    set ::portable_common::observer {}
    $menu invoke "Load Bundle…"
    update
    set body $::portable_ui::body
    set canvas $body.viewport.c
    set preview $canvas.body
    check {![winfo exists $body.divider]}
    check {[$preview.views.stateLabel cget -text] eq "State at save time:"}
    check {[dict get [grid info $preview.views.stateLabel] -row] == [dict get [grid info $preview.views.state] -row]}
    check {[dict get [grid info $preview.views.state] -column] == 1}
    check {[image width [$preview.views.state cget -image]] > 0}
    set activePreview $::portable_ui::photos
    set activeTimer $::portable_ui::sceneTimer
    rename ::portable_ui::show_completion ::portable_ui::fixture_completion
    set ::portable_ui::running 1
    try {
        source portable_save.tcl
        check {$::portable_ui::running == 1}
        ::portable_ui::close_dialog
        check {[winfo exists .portableBundle]}
    } finally {
        set ::portable_ui::running 0
        rename ::portable_ui::show_completion {}
        rename ::portable_ui::fixture_completion ::portable_ui::show_completion
    }
    check {$::portable_ui::photos eq $activePreview && $::portable_ui::sceneTimer eq $activeTimer}
    check {[$preview.views.heading cget -text] eq "Views"}
    check {[dict get [grid info $preview.views.heading] -row] < [dict get [grid info $preview.views.stateLabel] -row]}
    check {[$preview.views.description2 cget -text] eq "First"}
    check {[dict get [grid info $preview.views.description2] -column] == 0}
    check {[dict get [grid info $preview.views.thumbnail2] -column] == 1}
    set ::portable_ui::form(path) $root/only-editable
    wait_for_bundle_dialog {[$preview.views.stateLabel cget -text] eq "Opening view: First"}
    check {[$preview.views.stateLabel cget -text] eq "Opening view: First"}
    check {[image width [$preview.views.state cget -image]] > 0}
    check {![winfo exists $preview.views.description2]}
    set ::portable_ui::form(path) $root/scene
    wait_for_bundle_dialog {[$preview.views.stateLabel cget -text] eq "State at save time:"}
    set savedThumbnail $root/scene/views/v0.png
    file rename $savedThumbnail $savedThumbnail.hidden
    try {
        ::portable_ui::refresh
        check {[$preview.views.state cget -text] eq "Preview unavailable"}
    } finally {
        file rename $savedThumbnail.hidden $savedThumbnail
        ::portable_ui::refresh
        update idletasks
    }
    check {[$preview.noteHeading cget -text] eq "Note"}
    check {[winfo y $preview.noteHeading] < [winfo y $preview.note] &&
        [winfo y $preview.note] < [winfo y $preview.moleculeHeading]}
    check {[$preview.note cget -text] eq "Editable scene\nSecond line"}
    check {[$preview.moleculeHeading cget -text] eq "Molecules"}
    check {[regexp {^three-atom\.psf \(\d+ frames?\)$} [$preview.m1 cget -text]]}
    check { ![winfo exists $preview.v] && ![winfo exists $body.advanced]}
    check {![winfo exists $body.controls.timing]}
    check {[winfo ismapped $body.controls.best]}
    check {[winfo rooty $body.controls.best] < [winfo rooty $preview.moleculeHeading]}
    check_bundle_viewport_height $canvas $preview
    pack [ttk::frame $preview.extraRows -height 600] -fill x
    update idletasks
    check {[lindex [$canvas yview] 1] < 1.0}
    check {[winfo viewable $body.controls.best] && [winfo viewable .portableBundle.foot.go]}
    destroy $preview.extraRows

    .portableBundle.top.path delete 0 end
    wait_for_bundle_dialog {[.portableBundle.foot.go instate disabled]}
    check {[.portableBundle.foot.go instate disabled]}
    .portableBundle.top.path insert 0 $root/scene
    wait_for_bundle_dialog {[.portableBundle.foot.go instate !disabled]}
    check {[.portableBundle.foot.go instate !disabled]}
    set previewImage [$preview.views.state cget -image]
    set blockingMolecule [mol new]
    wait_for_bundle_dialog {[.portableBundle.foot.go instate disabled] &&
        [winfo ismapped .portableBundle.foot.status]}
    check {[.portableBundle.foot.go instate disabled]}
    check {[winfo ismapped .portableBundle.foot.status]}
    check {[winfo rooty .portableBundle.foot.status] >=
        [winfo rooty .portableBundle.foot.go] + [winfo height .portableBundle.foot.go]}
    check {$::portable_ui::summary eq "Loading this bundle into ViewMaster requires an empty VMD session. Clear the current molecules and views or restart VMD."}
    check {[winfo ismapped $preview.note]}
    mol delete $blockingMolecule
    wait_for_bundle_dialog {[.portableBundle.foot.go instate !disabled]}
    check {[$preview.views.state cget -image] eq $previewImage}
    check {[winfo manager .portableBundle.foot.status] eq ""}
    check {![llength [molinfo list]]}
    check {[.portableBundle.foot.go instate !disabled]}
    set ::portable_common::observer cancel_load
    rename ::portable_load::apply_view ::portable_load::actual_apply_view
    set fixtureBundle [::portable_format::validate_configuration_records $root/scene]
    set ::fixtureOpeningView [dict get $fixtureBundle views current]
    check {$::fixtureOpeningView ne [lindex [dict values [dict get $fixtureBundle views]] 1]}
    # Emit distinct diagnostics for the opening and editable views.
    proc ::portable_load::apply_view {view mapping policy diagnosticsVar} {
        upvar 1 $diagnosticsVar diagnostics
        ::portable_load::actual_apply_view $view $mapping $policy diagnostics
        incr ::fixtureViewApplications
        set subject [expr {$view eq $::fixtureOpeningView ? "opening" : "editable"}]
        lappend diagnostics [dict create code FIXTURE action omit subject $subject message "Fixture $subject view diagnostic."]
    }
    set ::fixtureViewApplications 0
    try {
        .portableBundle.foot.go invoke
        check {$::fixtureViewApplications == 3}
        # One report for the initial view and one for the distinct editable view.
        check {[regexp -all {Fixture opening view diagnostic\.} $::messageBox] == 1}
        check {[regexp -all {Fixture editable view diagnostic\.} $::messageBox] == 1}
    } finally {
        unset ::fixtureViewApplications ::fixtureOpeningView
        rename ::portable_load::apply_view {}
        rename ::portable_load::actual_apply_view ::portable_load::apply_view
    }
    check {$::portable_common::observer eq "cancel_load"}
    set ::portable_common::observer {}
    if {[winfo exists .portableBundle]} {error $::messageBox}
    check {[string match {*Load timings (seconds)*} $::messageBox]}
    check {$::ViewMaster::autosave && ![file exists $root/native.vmd]}
    check {"BundleOnlyMaterial" in [material list]}
    check {[llength $::ViewMaster::viewlist] == 1}
    set id [lindex $::ViewMaster::viewlist 0]
    check {$::ViewMaster::states($id,note) eq "First"}
    ::ViewMaster::do_restore $id
    portable_save $root/scene -views all -overwrite on -reuse [molinfo list]
    portable_save $root/changed-during-load -views all
    # Simulate an external bundle edit after preflight but before registration.
    proc change_during_load {label done total} {
        if {$label eq "Restoring appearance"} {
            set channel [open $::root/changed-during-load/load.tcl a]
            puts $channel "# Concurrent edit"
            close $channel
        }
    }
    set ::portable_common::observer change_during_load
    set standalone [file normalize $root/changed-during-load]
    try {
        set previous [molinfo list]
        set active [::portable_session::current]
        check {[catch {portable_load $standalone} why] && [string match {*changed during loading*} $why]}
        check {[molinfo list] eq $previous && [::portable_session::current] eq $active}
        check {[catch {::portable_snapshot::association $standalone} why] && [string match {*stale*} $why]}
    } finally {
        set ::portable_common::observer {}
    }
    portable_save $root/scene -views all -overwrite on -description "Editable scene\nSecond line"
    set protein [molinfo top]
    set ligand [mol new tests/fixtures/three-atom.psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd waitfor all molid $ligand
    update
    portable_save $root/preview-retention -views current
    set editableViews $::ViewMaster::viewlist
    set ::ViewMaster::viewlist {}
    mol off $ligand
    try {
        $menu invoke "Save Bundle…"
        set detail $::portable_ui::body.table.detail$ligand
        check {[$detail cget -text] eq "Previously saved molecular data will be kept"}
        set ::declineReplacement 1
        .portableBundle.foot.go invoke
        check {[string match {Replace the existing bundle*} $::messageBox]}
        check {[$detail cget -text] eq "Previously saved molecular data will be kept"}
        # The hidden live ligand depends on stored data without a Retain row.
        set channel [open $root/preview-retention/load.tcl a]
        try {puts $channel "# External edit"} finally {close $channel}
        ::portable_ui::refresh
        check {[.portableBundle.foot.go instate disabled]}
        .portableBundle.foot.reset invoke
        ::portable_ui::refresh
        check {[.portableBundle.foot.go instate disabled]}
        ::portable_ui::set_save_path $root/live-only
        ::portable_ui::refresh
        check {[.portableBundle.foot.go instate !disabled]}
        check {[$detail cget -text] eq "Molecular data will not be included"}
    } finally {
        unset -nocomplain ::declineReplacement
        ::portable_ui::close_dialog
        mol on $ligand
        set ::ViewMaster::viewlist $editableViews
    }
    # Rename an existing slot because VMD 1.9.4 can return empty representation
    # material names for slots allocated after earlier material deletions.
    material rename Glass2 LigandOnly
    material change opacity LigandOnly 0.45
    material rename Glass3 GraphicsOnly
    graphics $ligand material GraphicsOnly
    graphics $ligand sphere {0 0 0}
    atomselect macro ligand_inner {index 0}
    atomselect macro ligand_outer {(ligand_inner) and all}
    mol modmaterial 0 $ligand LigandOnly
    mol modselect 0 $ligand ligand_outer
    ::ViewMaster::do_save
    set both $::ViewMaster::current_view
    set ::ViewMaster::states($both,note) Both
    label add Bonds $protein/0 $ligand/1
    label add Atoms $protein/0
    portable_save $root/scene -views all -overwrite on -reuse $protein
    # The original photo predates the newly visible ligand.
    set expanded [::portable_format::validate_configuration_records $root/scene]
    check {[dict get $expanded views viewmaster:$id molecules m1 displayed]}
    check_view_thumbnail $expanded viewmaster:$id 0
    $menu invoke "Save Bundle…"
    set body $::portable_ui::body
    $body.table.action$protein set "Views only"
    $body.table.action$ligand set "Data + views"
    set ::portable_ui::form(frames,$ligand) All
    animate dup $ligand
    ::portable_ui::refresh
    check {[$body.table.frames$ligand get] eq "All [molinfo $ligand get numframes] frames"}

    ::portable_ui::refresh
    check {[string match {This save will replace the stored views and write data for 1 molecule (estimated write size *).*} [$body.saveEstimate cget -text]]}
    ::portable_ui::close_dialog
    mol delete $ligand
    material rename LigandOnly Glass2
    material rename GraphicsOnly Glass3
    atomselect delmacro ligand_outer
    atomselect delmacro ligand_inner
    update
    ::ViewMaster::do_save
    set newest $::ViewMaster::current_view
    $menu invoke "Save Bundle…"
    ::portable_ui::refresh
    check {[.portableBundle.foot.go instate !disabled]}
    check {[string match {Retained (* frames)} [$::portable_ui::body.table.sizem1 cget -text]]}
    ::portable_ui::close_dialog
    # Reject a conflicting nested definition before overwriting the original.
    set before [::portable_snapshot::signature $root/scene]
    atomselect macro ligand_inner {index 1}
    check {[catch {portable_save $root/scene -overwrite on -views all -reuse $protein} why] && [string match {*ligand_inner*} $why]}
    check {[::portable_snapshot::signature $root/scene] eq $before}
    atomselect delmacro ligand_inner
    material add LigandOnly
    check {[catch {portable_save $root/scene -overwrite on -views all -reuse $protein} why] && [string match {*LigandOnly*} $why]}
    material delete LigandOnly
    # The same native photo is stale in an independent export but accurate
    # when the associated source restores the deleted ligand into the view.
    portable_save $root/without-ligand -views all
    set independent [::portable_format::validate_configuration_records $root/without-ligand]
    check_view_thumbnail $independent viewmaster:$both 0
    check_view_thumbnail $independent viewmaster:$id 1
    portable_save $root/copy -from $root/scene -views all -reuse $protein -retain m1
    set copy [::portable_format::validate_configuration_records $root/copy]
    check {[dict exists $copy shared materials LigandOnly]}
    check {[dict exists $copy shared materials GraphicsOnly]}
    check {abs([dict get $copy shared materials LigandOnly opacity] - 0.45) < 0.001}
    check {[dict exists $copy shared selectionMacros ligand_inner]}
    file copy $root/copy $root/retained
    check {[llength [dict get $copy shared labels]] == 2}
    check_view_thumbnail $copy viewmaster:$both 1
    check {[dict get $copy views viewmaster:$both molecules m1 displayed]}
    check {![dict exists $copy views viewmaster:$newest molecules m1]}
    check {![dict exists $copy views current molecules m1]}
    $menu invoke "Save Bundle…"
    set body $::portable_ui::body
    check {$::portable_ui::source eq [file normalize $root/copy]}
    $body.meta.note insert end "Draft for copy"
    set ::portable_ui::form(frames,$protein) All
    ::portable_ui::set_save_path $root/scene
    check {$::portable_ui::source eq [file normalize $root/scene]}
    check {[$body.meta.note get 1.0 end-1c] eq "Editable scene\nSecond line"}
    check {[winfo exists $body.table.actionm1]}
    ::portable_ui::set_save_path $root/copy
    check {$::portable_ui::source eq [file normalize $root/copy]}
    check {[string match {*Draft for copy} [$body.meta.note get 1.0 end-1c]]}
    check {$::portable_ui::form(frames,$protein) eq "All"}
    ::portable_ui::set_save_path $root/scene
    ::portable_ui::set_save_path $root/independent
    .portableBundle.foot.reset invoke
    check {$::portable_ui::source eq [file normalize $root/scene]}
    check {$::portable_ui::form(path) eq "$root/independent"}
    ::portable_ui::close_dialog
    portable_save $root/copy -overwrite on -views all -reuse $protein -remove m1
    set copy [::portable_format::validate_configuration_records $root/copy]
    check {[llength [dict get $copy shared labels]] == 1}
    check {![dict exists $copy molecules m1]}
    check_view_thumbnail $copy viewmaster:$both 0
    check {![dict exists $copy views viewmaster:$both molecules m1]}
    portable_save $root/copy -overwrite on -views all -reuse $protein
    set copy [::portable_format::validate_configuration_records $root/copy]
    check_view_thumbnail $copy viewmaster:$both 0
    check {[file exists $root/scene/molecules/m1/trajectory.dcd]}
    $menu invoke "Save Bundle…"
    check {$::portable_ui::source eq [file normalize $root/copy]}
    $::portable_ui::body.meta.note insert end "Draft during external edit"
    set channel [open $root/copy/load.tcl a]
    puts $channel "# External edit"
    close $channel
    set unchanged [::portable_snapshot::signature $root/copy]
    ::portable_ui::refresh
    check {[.portableBundle.foot.go instate disabled]}
    check {[string match {*Reload*new directory*} $::portable_ui::summary]}
    check {![winfo exists .portableBundle.foot.fix]}
    check {[::portable_snapshot::signature $root/copy] eq $unchanged}
    ::portable_ui::set_save_path $root/fresh
    ::portable_ui::refresh
    check {[.portableBundle.foot.go instate !disabled]}
    check {[string match {*Draft during external edit} [$::portable_ui::body.meta.note get 1.0 end-1c]]}
    ::portable_ui::close_dialog
    # Keep stale choices visible at the original path. A new directory saves
    # only the live scene. A note equal to a flag is literal text.
    portable_save $root/stale-source -from $root/scene -views all -retain m1
    $menu invoke "Save Bundle…"
    ::portable_ui::set_save_path $root/stale-destination
    ::portable_ui::set_save_path $root/scene
    set channel [open $root/stale-source/load.tcl a]
    try {puts $channel "# External source edit"} finally {close $channel}
    ::portable_ui::set_save_path $root/stale-source
    ::portable_ui::refresh
    check {[.portableBundle.foot.go instate disabled]}
    ::portable_ui::set_save_path $root/scene
    ::portable_ui::set_save_path $root/stale-source
    ::portable_ui::refresh
    check {[.portableBundle.foot.go instate disabled]}
    check {[string match {*stale-source*m1*} $::portable_ui::summary]}
    check {[winfo exists $::portable_ui::body.table.actionm1]}
    .portableBundle.foot.go invoke
    check {![file exists $root/stale-destination]}
    ::portable_ui::set_save_path $root/stale-destination
    ::portable_ui::submit
    check {![file exists $root/stale-destination]}
    check {[string match {*Only the live scene*} $::portable_ui::summary]}
    check {![winfo exists $::portable_ui::body.table.actionm1]}
    set note $::portable_ui::body.meta.note
    $note delete 1.0 end
    $note insert end -all
    .portableBundle.foot.go invoke
    set literal [::portable_format::read_manifest $root/stale-destination]
    check {[dict get $literal metadata description] eq "-all"}
    # Failure before the first positional write must preserve the original link.
    set scenePath [file normalize $root/scene]
    rename ::ViewMaster::save_molecules ::ViewMaster::actual_save_molecules
    # Simulate failure before ViewMaster changes the saved molecule membership.
    proc ::ViewMaster::save_molecules {} {error "Fixture capture failure"}
    try {
        check {[catch {::ViewMaster::do_save $both} why] && $why eq "Fixture capture failure"}
        check {[dict exists $::portable_snapshot::sessions $scenePath views viewmaster:$both]}
    } finally {
        rename ::ViewMaster::save_molecules {}
        rename ::ViewMaster::actual_save_molecules ::ViewMaster::save_molecules
    }
    # Native autosave fails after replacement when its target is a directory.
    # The replacement must still exclude m1 while keeping the live slot mapping.
    set sessionFile $::ViewMaster::sessionfile
    set auto $::ViewMaster::autosave
    try {
        set ::ViewMaster::sessionfile $root
        set ::ViewMaster::autosave 1
        check {[catch {::ViewMaster::do_save $both} why] && [string match "*$root*" $why]}
        check {![dict exists $::portable_snapshot::sessions $scenePath views viewmaster:$both]}
        check {[dict get $::portable_viewmaster::viewSlots $both] eq [molinfo list]}
    } finally {
        set ::ViewMaster::sessionfile $sessionFile
        set ::ViewMaster::autosave $auto
    }
    portable_save $root/rewritten -from $root/scene -views all -reuse $protein -retain m1
    set rewritten [::portable_format::validate_configuration_records $root/rewritten]
    check {[dict exists $rewritten molecules m1]}
    check_view_thumbnail $rewritten viewmaster:$both 1
    check {![dict exists $rewritten views viewmaster:$both molecules m1]}
    # Restore the retained representation and rebuild its missing nested macros.
    mol delete all
    material rename Glass2 LigandOnly
    set restored [portable_load $root/retained -view viewmaster:$both -result dict]
    set ligand [dict get $restored molecules m1]
    check {[molinfo $ligand get {{material 0} {selection 0}}] eq {LigandOnly ligand_outer}}
    check {[[atomselect $ligand ligand_outer] get index] eq "0"}
} message opts]} {
    puts $log [dict get $opts -errorinfo]
} else {puts $log PASS}
close $log
file delete -force $root
quit

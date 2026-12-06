# Set VMD_TEST_VIEWMASTER to the installed ViewMaster 2.6 viewmaster.tcl.
# Run in fresh VMD text mode from the repository root with -e tests/load-views.tcl.

# Fail if a condition is false in the caller's scope.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Load the actual ViewMaster data routines and replace its GUI-only callbacks.
proc prepare_viewmaster {} {
    source $::env(VMD_TEST_VIEWMASTER)
    # Return a placeholder thumbnail in text mode.
    proc ::ViewMaster::save_screenshot {} {return fixture-thumbnail}
    # Discard the thumbnail because this test has no widgets.
    proc ::ViewMaster::add_widgets {id thumbnail} {}
    # Skip updating GUI button state in text mode.
    proc ::ViewMaster::update_buttons {} {}
    # Fail if snapshot capture accidentally invokes ViewMaster autosave.
    proc ::ViewMaster::save_session {} {error "Unexpected ViewMaster autosave"}
    set ::ViewMaster::autosave 0
}

# Create a molecule with three frames and one representation.
proc fixture_molecule {name} {
    set molid [mol new atoms 2]
    mol rename $molid $name
    mol addfile [file join tests fixtures two-atom.xyz] type xyz waitfor all molid $molid
    set selection [atomselect $molid all]
    for {set i 0} {$i < 3} {incr i} {
        $selection frame $i
        $selection set x [list [expr {10.25 + $i}] [expr {20.5 + $i}]]
        $selection set user3 [list $i [expr {$i + 1}]]
        molinfo $molid set frame $i
        molinfo $molid set {a b c alpha beta gamma} [list [expr {30 + $i}] 40 50 80 85 95]
    }
    $selection delete
    mol addrep $molid
    return $molid
}

# Verify selection and frame validation with VMD, and inject confirm/cancel outcomes.
proc check_mapping {a b c} {
    set live [molinfo list]
    set reps $::ViewMaster::states(2,reps)
    set frames $::ViewMaster::states(2,frames)
    set before [list [atomselect list] [molinfo $a get frame] [molinfo $b get frame]]
    ::portable_snapshot::validate_mapping viewmaster:2 $reps $frames $live [list $b $a $c]
    set failed [catch {
        ::portable_snapshot::validate_mapping viewmaster:2 $reps {5 0 0} $live [list $b $a $c]
    } reason options]
    assert {$failed && [string match {*Slot 1*frame 5*} $reason]}
    set failed [catch {
        ::portable_snapshot::validate_mapping viewmaster:2 $reps $frames $live [list $a $a $c]
    } reason]
    assert {$failed && [string match {*assigned more than once*} $reason]}
    set invalid [lreplace $reps 0 0 {{{rep Lines} {selection {invalid_selection_keyword}}}}]
    set failed [catch {
        ::portable_snapshot::validate_mapping viewmaster:2 $invalid $frames $live [list $a $b $c]
    } reason]
    assert {$failed && [string match {*Slot 1*invalid selection*} $reason]}
    assert {[list [atomselect list] [molinfo $a get frame] [molinfo $b get frame]] eq $before}

    # Advertise Tk command names while substituting only the window driver.
    # Provide a placeholder Tk toplevel command for capability detection.
    proc ::toplevel {args} {}
    namespace eval ::ttk {}
    # Provide a placeholder Tk combobox command for capability detection.
    proc ::ttk::combobox {args} {}
    # Provide a placeholder Tk grab command for capability detection.
    proc ::grab {args} {}
    # Provide a placeholder Tk wait command for capability detection.
    proc ::tkwait {args} {}
    rename ::portable_viewmaster::mapping_dialog ::portable_viewmaster::fixture_original_dialog
    # Return the injected mapping exactly as a completed dialog would.
    proc ::portable_viewmaster::mapping_dialog {id reps frames live} {return $::fixture_mapping}
    try {
        set ::fixture_mapping {}
        set failed [catch {::portable_snapshot::capture_views {viewmaster:2}} reason options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CANCELLED}}
        set ::fixture_mapping [list $b $a $c]
        set mapped [::portable_snapshot::capture_views {viewmaster:2}]
        assert {[dict get $mapped molecules m0 sourceMolid] == $b}
    } finally {
        rename ::portable_viewmaster::mapping_dialog {}
        rename ::portable_viewmaster::fixture_original_dialog ::portable_viewmaster::mapping_dialog
        foreach command {::toplevel ::ttk::combobox ::grab ::tkwait} {
            rename $command {}
        }
        unset ::fixture_mapping
    }
    assert {[list [atomselect list] [molinfo $a get frame] [molinfo $b get frame]] eq $before}
}

# Skip a failed ViewMaster entry, export two complete views, and switch without the plugin.
proc check_views {temp} {
    foreach command {{portable_load -list} {portable_load -view current}} {
        set failed [catch {{*}$command} reason options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    }
    set a [fixture_molecule Alpha]
    set b [fixture_molecule Beta]
    set c [fixture_molecule Gamma]
    rename ::ViewMaster::save_screenshot ::ViewMaster::fixture_screenshot
    # Simulate a thumbnail failure before ViewMaster records molecule slots.
    proc ::ViewMaster::save_screenshot {} {error "Fixture thumbnail failure"}
    try {
        set failed [catch {::ViewMaster::do_save} reason]
        assert {$failed && $reason eq "Fixture thumbnail failure"}
        assert {$::ViewMaster::viewlist eq {0} && ![info exists ::ViewMaster::states(0,mols)]}
    } finally {
        rename ::ViewMaster::save_screenshot {}
        rename ::ViewMaster::fixture_screenshot ::ViewMaster::save_screenshot
    }
    mol off $c
    mol off $b
    molinfo $a set frame 0
    ::ViewMaster::do_save 2
    set ::ViewMaster::states(2,note) {Alpha first frame}
    set rejected [catch {::portable_snapshot::capture_views {viewmaster:2}} reason options]
    assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT MAPPING}}
    assert {[string match {*requires graphical VMD with Tk*} $reason]}
    check_mapping $a $b $c

    # Capture identity for subsequent saves.
    source portable_save.tcl
    set drawn [mol new]
    graphics $drawn sphere {0 0 0} radius 2
    set firstMatrix [molinfo $drawn get global_matrix]
    ::ViewMaster::do_save 3
    set ::ViewMaster::states(3,note) {Alpha first frame}
    mol off $a
    mol on $b
    molinfo $b set frame 2
    molinfo $b set global_matrix {{{1 0 0 2} {0 1 0 3} {0 0 1 4} {0 0 0 1}}}
    mol modstyle 0 $b VDW
    mol showperiodic $b 0 xX
    mol numperiodic $b 0 2
    color Display Background white
    mol off $drawn
    molinfo $drawn set global_matrix {{{1 0 0 7} {0 1 0 8} {0 0 1 9} {0 0 0 1}}}
    set secondMatrix [molinfo $drawn get global_matrix]
    ::ViewMaster::do_save 5
    set ::ViewMaster::states(5,note) {Beta third frame}
    set addedDrawn [mol new]
    graphics $addedDrawn point {0 0 0}
    molinfo $addedDrawn set global_matrix {{{1 0 0 3} {0 1 0 4} {0 0 1 5} {0 0 0 1}}}
    set addedMatrix [molinfo $addedDrawn get global_matrix]
    mol off $b
    mol on $a
    molinfo $a set frame 1
    color Display Background blue
    material change opacity Opaque 0.75
    set ::ViewMaster::autosave 1
    set pluginState [lsort -stride 2 -index 0 [array get ::ViewMaster::states]]
    set scene [list [molinfo list] [molinfo $a get frame] [colorinfo category Display Background]]

    set beforeListing [::portable_snapshot::directory_entries $temp]
    set catalog [portable_save -list -result dict]
    assert {[string match "Available views*viewmaster:3*Alpha first frame*" [portable_save -list]]}
    assert {[::portable_snapshot::directory_entries $temp] eq $beforeListing}
    assert {$catalog eq [portable_save_views]}
    set rejected [catch {portable_save -list unexpected} reason options]
    assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    assert {[lmap entry $catalog {dict get $entry id}] eq {current viewmaster:2 viewmaster:3 viewmaster:5}}
    set rejected [catch {portable_save [file join $temp incomplete] -views {viewmaster:0}} reason options]
    assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    assert {[string match {Unknown view 'viewmaster:0'.*} $reason]}
    set rejected [catch {::portable_snapshot::capture_views {viewmaster:99}} reason options]
    assert {$rejected && [string match {*viewmaster:99*Available views*} $reason]}
    set chosen [::portable_snapshot::capture_views {viewmaster:5 viewmaster:3 viewmaster:5}]
    assert {[dict keys [dict get $chosen views]] eq {viewmaster:5 viewmaster:3}}
    assert {[dict size [dict get $chosen molecules]] == 4}

    # Remove the intentionally untracked view from the fixture catalog for all-view capture.
    set ::ViewMaster::viewlist {0 3 5}
    set snapshot [::portable_snapshot::capture_views all]
    assert {[dict keys [dict get $snapshot views]] eq {current viewmaster:3 viewmaster:5}}
    assert {[dict size [dict get $snapshot molecules]] == 4}
    assert {![dict get $snapshot views current molecules m1 displayed]}
    assert {[dict get $snapshot views viewmaster:5 molecules m1 frame] == 2}
    assert {[lsort -stride 2 -index 0 [array get ::ViewMaster::states]] eq $pluginState}
    assert {[list [molinfo list] [molinfo $a get frame] [colorinfo category Display Background]] eq $scene}

    label add Bonds $a/0 $b/1
    set savedBundle [file join $temp saved]
    set allBundle [file join $temp all]
    set result [portable_save $savedBundle -all -result dict -views {viewmaster:5 viewmaster:3 viewmaster:5}]
    assert {[dict get $result views] eq {viewmaster:5 viewmaster:3}}
    set result [portable_save $allBundle -all -result dict -views all]
    assert {[dict get $result views] eq {current viewmaster:3 viewmaster:5}}
    set codes [lmap diagnostic [dict get $result diagnostics] {dict get $diagnostic code}]
    assert {[llength [lsearch -all -exact $codes CLIPPING_UNAVAILABLE]] == 1}
    set manifest [::portable_format::read_manifest $allBundle]
    assert {[dict get $manifest diagnostics] eq [dict get $result diagnostics]}
    set currentOnly [portable_save [file join $temp current-only] -result dict]
    set codes [lmap diagnostic [dict get $currentOnly diagnostics] {dict get $diagnostic code}]
    assert {"CLIPPING_UNAVAILABLE" ni $codes}
    assert {$::ViewMaster::viewlist eq {0 3 5}}
    set moved [file join $temp "Moved views \u00e9"]
    file rename -- $savedBundle $moved

    # A positional record rewrite invalidates identity even if it has the same length.
    set ::ViewMaster::states(5,frames) $::ViewMaster::states(5,frames)
    set rejected [catch {::portable_snapshot::capture_views {viewmaster:5}} reason options]
    assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT MAPPING}}
    namespace delete ::ViewMaster
    package forget ViewMaster
    label delete Bonds all
    mol delete all

    set before [molinfo list]
    set catalog [portable_load $moved -list -result dict]
    assert {[string match "Available views*viewmaster:5*Beta third frame*" [portable_load $moved -list]]}
    assert {[molinfo list] eq $before}
    assert {[lmap entry $catalog {dict get $entry id}] eq {viewmaster:5 viewmaster:3}}
    set rejected [catch {portable_load $moved -view nonexistent} reason options]
    assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    assert {[molinfo list] eq $before}
    set result [portable_load $moved -result dict]
    assert {[dict get $result view] eq "viewmaster:5"}
    assert {[portable_load -list -result dict] eq {{id viewmaster:5 note {Beta third frame}} {id viewmaster:3 note {Alpha first frame}}}}
    set beta [dict get $result molecules m0]
    set alpha [dict get $result molecules m1]
    assert {$beta != $b && $alpha != $a}
    set importedDrawn [dict get $result molecules m2]
    set importedAdded [dict get $result molecules m3]
    assert {[molinfo $importedAdded get displayed]}
    assert {[molinfo $importedAdded get global_matrix] eq $addedMatrix}
    assert {[lindex [graphics $importedAdded info 0] 0] eq "point"}
    assert {![molinfo $importedDrawn get displayed]}
    assert {[molinfo $importedDrawn get global_matrix] eq $secondMatrix}
    set sphere [graphics $importedDrawn info 0]
    assert {[lindex $sphere 0] eq "sphere"}
    set labels [label list Bonds]
    assert {[llength $labels] == 1}
    set refs [lrange [lindex $labels 0] 0 1]
    assert {[lsort $refs] eq [lsort [list [list $alpha 0] [list $beta 1]]]}
    assert {[molinfo $beta get {displayed frame numframes}] eq {1 2 3}}
    assert {[mol showperiodic $beta 0] eq "xX" && [mol numperiodic $beta 0] == 2}
    set selection [atomselect $beta all frame 2]
    assert {[$selection get x] eq {12.25 22.5} && [$selection get user3] eq {2.0 3.0}}
    $selection delete
    assert {[molinfo $beta get a] == 32 && [molinfo $beta get alpha] == 80}
    assert {![molinfo $alpha get displayed]}
    assert {[colorinfo category Display Background] eq "white"}
    assert {[lindex [molinfo $beta get global_matrix] 0] eq
        [lindex [dict get $chosen views viewmaster:5 molecules m0 transforms] 3]}
    set before [molinfo list]
    portable_load -view viewmaster:3
    assert {[molinfo $importedDrawn get displayed]}
    assert {[molinfo $importedDrawn get global_matrix] eq $firstMatrix}
    assert {[molinfo $importedAdded get global_matrix] eq $addedMatrix}
    assert {[graphics $importedDrawn list] eq {0} && [graphics $importedDrawn info 0] eq $sphere}
    assert {[llength [label list Bonds]] == 1}
    assert {[lrange [lindex [label list Bonds] 0] 0 1] eq $refs}
    assert {[molinfo list] eq $before}
    assert {[molinfo $alpha get {displayed frame numframes}] eq {1 0 3}}
    assert {[molinfo $alpha get a] == 30 && [molinfo $alpha get gamma] == 95}
    assert {![molinfo $beta get displayed]}
    assert {[colorinfo category Display Background] eq "black"}
    assert {[lindex [material settings Opaque] 5] == 0.75}
    set confirmation [portable_load $allBundle -view viewmaster:3 -compatibility best-effort]
    assert {[string match "Loaded scene from *" $confirmation]}
    set result [portable_load -view viewmaster:3 -result dict]
    assert {[dict get $result view] eq "viewmaster:3"}
    assert {[dict get $result views] eq {current viewmaster:3 viewmaster:5}}
    assert {[portable_load -view current] eq "Switched to current"}
    assert {[colorinfo category Display Background] eq "blue"}
    foreach bad {{-list -view current} {-view} {-compatibility wrong} {-list -list}} {
        set rejected [catch {portable_load {*}$bad} reason options]
        assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    }
    assert {[llength [portable_load -list -result dict]] == 3}
    rename ::portable_load {}
    set confirmation [source $allBundle/load.tcl]
    set help [portable_load -help]
    assert {[string match {*VMD Tk Console*-compatibility strict|best-effort*} $help]}
    assert {[llength [portable_load -list -result dict]] == 3}
    assert {[lindex [split $confirmation \n] 0] eq "Loaded scene from [file normalize $allBundle]"}
    foreach command {portable_save portable_load} {
        foreach arguments {{-unknown} {-result} {-result invalid} {-list -result dict -result dict}} {
            set rejected [catch {$command {*}$arguments} reason options]
            assert {$rejected && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
        }
    }
}

# Reconcile a confirmed reversed mapping through a molecule deletion and addition.
proc check_reversed_slots {} {
    mol delete all
    prepare_viewmaster
    ::portable_viewmaster::install
    set a [fixture_molecule First]
    set b [fixture_molecule Second]
    molinfo $a set frame 0
    molinfo $b set frame 1
    set ::ViewMaster::oldlist [list $a $b]
    ::ViewMaster::do_save 0

    # Model saved records whose slot identities were confirmed in reverse order.
    foreach field {mols reps frames graphics} {
        set key 0,$field
        set ::ViewMaster::states($key) [lreverse $::ViewMaster::states($key)]
    }
    dict set ::portable_viewmaster::viewSlots 0 [list $b $a]
    mol delete $a
    ::ViewMaster::update_molecules
    assert {$::ViewMaster::states(0,frames) eq {1}}
    assert {[dict get $::portable_viewmaster::viewSlots 0] eq [list $b]}

    set c [fixture_molecule Added]
    molinfo $c set frame 2
    ::ViewMaster::update_molecules
    assert {$::ViewMaster::states(0,frames) eq {1 2}}
    assert {[dict get $::portable_viewmaster::viewSlots 0] eq [list $b $c]}
    set view [::portable_viewmaster::capture_saved viewmaster:0]
    assert {[dict get $view molecules $b frame] == 1}
    assert {[dict get $view molecules $c frame] == 2}
}

if {[catch {
    prepare_viewmaster
    source portable_save.tcl
    # Detach the adapter temporarily to model a view created before setup.
    trace remove execution ::ViewMaster::do_save leave ::portable_snapshot::remember_view_slots
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        check_views $temp
        check_reversed_slots
    } finally {
        file delete -force -- $temp
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: ViewMaster capture and loaded view switching}
quit

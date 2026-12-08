# Run from the repository root in fresh VMD text mode with -e tests/load-single.tcl.
source portable_save.tcl

# Raise an error if a condition in the caller's scope is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Return the state used to verify that loading leaves a pre-existing molecule intact.
proc occupied_state {molid} {
    return [list [molinfo top] [molinfo $molid get {
        rotate_matrix center_matrix scale_matrix global_matrix frame numreps
        displayed fixed active {rep 0} {selection 0}
    }]]
}

# Replace representation styles in the saved current view for the load checks.
proc write_fixture_styles {directory styles} {
    set path $directory/views/v0.tcldata
    set view [::portable_load::read_data $path]
    set reps [dict get $view molecules m0 reps]
    set index 0
    foreach style $styles {
        set rep [lindex $reps $index]
        dict set rep style $style
        lset reps $index $rep
        incr index
    }
    dict set view molecules m0 reps $reps
    set channel [open $path w]
    puts $channel $view
    close $channel
}

# Replace a bundle after preflight, before its first trajectory is opened.
proc replace_loading_bundle {root label done total} {
    if {[string match {Loading molecule *} $label]} {
        set ::portable_common::observer {}
        file rename $root $root.old
        file rename $root.copy $root
    }
}

# Shift loaded indices without changing the frame count while only standalone tracking runs.
proc reindex_loading_bundle {label done total} {
    if {$label eq "Restoring appearance"} {
        set m [lindex [molinfo list] end]
        animate dup $m
        animate delete beg 0 end 0 $m
    }
}

# Stage, move and load a scene containing PSF-backed and native molecules.
proc run_load_check {temp} {
    set psf [file join $temp original.psf]
    file copy -- [file join tests fixtures three-atom.psf] $psf
    set dcd [file join $temp original.dcd]
    file copy -- [file join tests fixtures three-atom.dcd] $dcd
    set source [mol new $psf type psf waitfor all]
    mol addfile $dcd type dcd waitfor all molid $source
    set plain [mol new atoms 1]
    mol addfile [file join tests fixtures one-atom.xyz] type xyz waitfor all molid $plain
    mol rename $source {PSF fixture}
    mol rename $plain {Native fixture}
    foreach molid [list $source $plain] {
        set sel [atomselect $molid all]
        for {set i 0} {$i < 3} {incr i} {
            $sel frame $i
            $sel set x [lrepeat [$sel num] [expr {10.25 + $i}]]
            $sel set user4 [lrepeat [$sel num] [expr {20.5 + $i}]]
            molinfo $molid set frame $i
            molinfo $molid set {a b c alpha beta gamma} [list [expr {30 + $i}] 31 32 80 85 95]
        }
        $sel delete
        molinfo $molid set frame 1
        if {[molinfo $molid get numreps] == 0} {
            mol addrep $molid
        }
        mol modstyle 0 $molid Licorice 0.5 12 12
        mol modselect 0 $molid {index 0}
        mol modcolor 0 $molid User4
        mol showperiodic $molid 0 xX
        mol numperiodic $molid 0 2
        mol clipplane center 0 0 $molid {1 2 3}
        mol clipplane status 0 0 $molid 1
    }
    mol addrep $source
    mol showrep $source 1 off
    molinfo $source set global_matrix {{{1 0 0 2} {0 1 0 3} {0 0 1 4} {0 0 0 1}}}
    color Molecule {PSF fixture} red
    color Display Background white
    set rampIndex [expr {[colorinfo num] + 205}]
    color change rgb $rampIndex 0.25 0.75 1.0
    display projection Orthographic
    set stereo [lindex [display get stereomodes] end]
    set renderMode [lindex [display get rendermodes] end]
    display stereo $stereo
    display rendermode $renderMode
    display stereoswap on
    display culling on
    set culling [display get culling]
    display fps on
    stage location Origin
    stage size 2
    stage panels 12
    label textsize 2
    label textthickness 3
    axes location Off
    display resize 840 480
    set snapshot [::portable_snapshot::capture_current_configuration]
    set stage [file join $temp stage]
    portable_save $stage -title {- Two molecules} -description "- one\ntwo" -all -psf [dict create $source auto]
    assert {[catch {portable_save $stage -description -all} why options]}
    assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    assert {[string match {Option -description requires a value.*} $why]}
    set manifest [::portable_load::read_data [file join $stage manifest.tcldata]]
    assert {[dict get $manifest version] == 4}
    assert {[dict get $manifest metadata title] eq {- Two molecules}}
    assert {[dict get $manifest metadata description] eq "- one\ntwo"}
    assert {[dict get $manifest molecules m0 trajectory format] eq "dcd"}
    assert {[dict get $manifest molecules m1 trajectory format] eq "xyz"}
    assert {![file exists [file join $stage molecules m0 frames.tcldata]]}
    mol delete $source
    mol delete $plain
    file delete -- $psf $dcd
    set relocated [file join $temp "Moved snapshot \u00e9"]
    file rename -- $stage $relocated

    set savedStyles {
        {Licorice 0.500000 12.000000 12.000000 0 0}
        {NewCartoon 0.300000 10.000000 4.100000 0 0}
    }
    write_fixture_styles $relocated $savedStyles

    set existing [mol new atoms 1]
    mol addfile [file join tests fixtures one-atom.xyz] type xyz last 0 waitfor all molid $existing
    mol addrep $existing
    molinfo $existing set global_matrix {{{1 0 0 7} {0 1 0 8} {0 0 1 9} {0 0 0 1}}}
    set before [occupied_state $existing]
    color Molecule {PSF fixture} green
    color Display Background black
    color change rgb $rampIndex 0.0 0.0 0.0
    display projection Perspective
    display stereo Off
    display rendermode Normal
    display stereoswap off
    display culling off
    display fps off
    stage location Off
    stage size 1
    stage panels 8
    label textsize 1
    label textthickness 1
    axes location LowerLeft
    display resize 640 640
    set portable_load_result dict
    # Exercise the generated loader without the integration's association hook.
    file copy $relocated $relocated.copy
    rename ::portable_snapshot::loaded ::portable_snapshot::saved_load_hook
    trace remove execution ::animate {enter leave} ::portable_snapshot::invalidate_deleted_frames
    set traces [trace info execution ::animate]
    set ::portable_common::observer [list replace_loading_bundle $relocated]
    try {
        assert {[catch {source $relocated/load.tcl} why] && [string match {*changed during loading*} $why]}
        assert {[molinfo list] eq [list $existing]}
        set ::portable_common::observer reindex_loading_bundle
        assert {[catch {source $relocated/load.tcl} why] && [string match {*frames changed during loading*} $why]}
        assert {[molinfo list] eq [list $existing]}
        assert {[trace info execution ::animate] eq $traces}
    } finally {
        set ::portable_common::observer {}
        ::portable_snapshot::watch_frame_deletions
        rename ::portable_snapshot::saved_load_hook ::portable_snapshot::loaded
    }
    # A successful standalone load must keep observing deletions after it returns.
    trace remove execution ::animate {enter leave} ::portable_snapshot::invalidate_deleted_frames
    set loaded [source $relocated/load.tcl]
    assert {[occupied_state $existing] eq $before}
    assert {[dict get [lindex [dict get $loaded diagnostics] end] code] eq "OCCUPIED_WORKSPACE"}
    assert {[dict get $loaded directory] eq [file normalize $relocated]}
    assert {[portable_view list] eq {{id current note {}}}}
    foreach id {m0 m1} original [list $source $plain] {
        set molid [dict get $loaded molecules $id]
        assert {$molid != $original && $molid != $existing}
        assert {[molinfo $molid get frame] == 1}
        assert {[molinfo $molid get numframes] == 3}
        set rep [lindex [dict get $snapshot view molecules $id reps] 0]
        assert {[molinfo $molid get {{selection 0} {color 0}}] eq
            [list [dict get $rep selection] [dict get $rep color]]}
        if {$id eq "m1"} {
            assert {[molinfo $molid get {{rep 0}}] eq [list [dict get $rep style]]}
        }
        assert {[mol showperiodic $molid 0] eq "xX" && [mol numperiodic $molid 0] == 2}
        assert {[mol clipplane status 0 0 $molid] == 1}
        set sel [atomselect $molid all]
        foreach frame {0 1 2} {
            $sel frame $frame
            molinfo $molid set frame $frame
            assert {[lindex [$sel get x] 0] == 10.25 + $frame}
            assert {[lindex [$sel get user4] 0] == 20.5 + $frame}
            assert {[molinfo $molid get a] == 30 + $frame && [molinfo $molid get gamma] == 95}
        }
        if {$id eq "m0"} {
            assert {[molinfo $molid get numreps] == 2 && ![mol showrep $molid 1]}
            foreach index {0 1} style $savedStyles {
                set restored [lindex [molinfo $molid get [list [list rep $index]]] 0]
                assert {[lrange $restored 0 3] eq [lrange $style 0 3]}
                assert {[llength $restored] == 4 || $restored eq $style}
            }
            assert {[$sel getbonds] eq {1 {0 2} 1}}
            assert {[file tail [lindex [molinfo $molid get filename] 0 0]] eq "structure.psf"}
        }
        $sel delete
    }
    assert {[colorinfo category Display Background] eq "white"}
    assert {[colorinfo rgb $rampIndex] eq {0.25 0.75 1.0}}
    assert {[colorinfo category Molecule {PSF fixture}] eq "red"}
    assert {[display get projection] eq "Orthographic"}
    assert {[display get stereo] eq $stereo}
    assert {[display get rendermode] eq $renderMode}
    assert {[display get culling] eq $culling}
    foreach setting {stereoswap fps} {
        assert {[display get $setting] eq "on"}
    }
    assert {[stage location] eq "Origin" && [stage size] == 2 && [stage panels] == 12}
    assert {[label textsize] == 2 && [label textthickness] == 3}
    assert {[axes location] eq "Off"}
    assert {[display get size] eq {840 480}}
    portable_view show current
    assert {[occupied_state $existing] eq $before}

    # Appending preserves existing indices. A same-count shift invalidates both switch commands.
    set first [dict get $loaded molecules m0]
    set last [dict get $loaded molecules m1]
    animate dup $last
    portable_load -view current
    molinfo $first set frame 0
    animate delete beg 0 end 0 $last
    animate dup $last
    foreach command {{portable_load -view current} {portable_view show current}} {
        assert {[catch $command why] && [string match {*Reload the bundle*} $why]}
        assert {[molinfo $first get frame] == 0}
    }
    assert {[portable_view list] eq {{id current note {}}}}
    assert {[list {enter leave} ::portable_common::deleted_frames] in [trace info execution ::animate]}
    ::portable_snapshot::watch_frame_deletions
    set traces [trace info execution ::animate]
    assert {[list {enter leave} ::portable_common::deleted_frames] ni $traces}
    assert {[llength [lsearch -all -exact $traces {{enter leave} ::portable_snapshot::invalidate_deleted_frames}]] == 1}
    set beforeMolecules [molinfo list]
    set unsupportedStyle {Licorice 0.500000 12.000000 12.000000 1 0}
    set defaultStyle [mol default style]
    set unsupported [catch {mol default style $unsupportedStyle}]
    mol default style $defaultStyle
    if {$unsupported} {
        write_fixture_styles $relocated [list $unsupportedStyle]
        set failed [catch {source $relocated/load.tcl} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
        assert {[string match {Cannot load current m0 representation 0:*} $message]}
        assert {[molinfo list] eq $beforeMolecules}
        write_fixture_styles $relocated $savedStyles
    }

    set path [file join $relocated molecules m0 cells.bin]
    set channel [open $path wb]
    puts -nonewline $channel [binary format q6 {0 0 0 90 90 90}]
    close $channel
    set failed [catch {source $relocated/load.tcl} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $beforeMolecules}
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        run_load_check $temp
    } finally {
        file delete -force -- $temp
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: relocated single-view load}
quit

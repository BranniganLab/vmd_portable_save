# Run from the repository root in VMD text mode with -e tests/save-current-frame.tcl.
source portable_save.tcl

# Raise an error when a condition in the caller's scope is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} { error "Assertion failed: $condition" }
}

# Fail after VMD has written the second run to exercise cleanup of both DCD files.
proc fail_second_dcd_run {command code result operation} {
    if {[lrange $command 1 2] eq {write dcd} && [lindex $command 5] == 3} {
        error "Injected second DCD run failure."
    }
}

# Check opt-in timings, validation accounting, readable output, and per-save isolation.
# Use the caller's loaded molecule; timing metadata must not enter saved files.
proc check_save_timings {folder} {
    set plain [portable_save [file join $folder untimed] -result dict]
    assert {![dict exists $plain timings]}
    foreach validate {off on} {
        set path [file join $folder timed$validate]
        set result [portable_save $path -all -timing on -validate $validate -result dict]
        set timings [dict get $result timings]
        assert {[lsort [dict keys $timings]] eq [lsort {trajectory userChannels cells validationReference validation total}]}
        set sum 0.0
        dict for {key value} $timings {
            assert {[string is double -strict $value] && $value >= 0}
            if {$key ne "total"} { set sum [expr {$sum + $value}] }
        }
        assert {[dict get $timings total] >= $sum - 0.001}
        if {$validate} {
            assert {[dict get $timings validation] > 0}
            assert {[dict get $timings validationReference] > 0}
        } else {
            assert {[dict get $timings validation] == 0}
            assert {[dict get $timings validationReference] == 0}
        }
        set manifest [::portable_load::read_data [file join $path manifest.tcldata]]
        assert {![dict exists $manifest timings]}
        ::portable_load::validate_configuration_records $path
    }
    set path [file join $folder timed-message]
    set message [portable_save $path -timing on]
    assert {[string match {*Save timings (seconds):*Trajectory writing:*User channels:*Periodic cells:*Save overhead:*Total save:*} $message]}
    assert {![string match {*Validation*} $message]}
    set message [portable_save $path -overwrite on -reuse [molinfo list] -timing on]
    assert {[regexp {Save timings \(seconds\):
  Save overhead: ([0-9]+\.[0-9])
  Total save: \1$} $message]}
    set message [portable_save [file join $folder default-message]]
    assert {![string match {*Save timings*} $message]}
    set result [portable_save [file join $folder timing-off] -timing 0 -result dict]
    assert {![dict exists $result timings]}
    assert {[catch {portable_save [file join $folder invalid-timing] -timing invalid} message]}
    assert {$message eq "Use -timing on or off.\nRun portable_save -help for usage."}
    assert {[catch {portable_save -list -timing 1}]}
}

# Check boolean spellings normalize consistently and affect actual saves.
# Invalid values fail before creating a directory; legacy numeric values still work.
proc check_boolean_options {folder} {
    foreach spelling {on true yes 1 ON TRUE YES off false no 0 OFF FALSE NO} expected {1 1 1 1 1 1 1 0 0 0 0 0 0 0} {
        lassign [::portable_snapshot::parse_save_options [list target -overwrite $spelling -validate $spelling -timing $spelling]] directory options seen
        foreach option {-overwrite -validate -timing} {
            assert {[dict get $options $option] == $expected}
        }
    }
    set path [file join $folder boolean-options]
    portable_save $path
    foreach spelling {off false no 0} {
        assert {[catch {portable_save $path -overwrite $spelling}]}
    }
    foreach spelling {on true yes 1} {
        set result [portable_save $path -overwrite $spelling -validate $spelling -timing $spelling -result dict]
        assert {[dict get $result timings validation] > 0}
    }
    foreach option {-overwrite -validate -timing} {
        foreach invalid {invalid 2 {}} {
            set path [file join $folder invalid-boolean]
            assert {[catch {portable_save $path $option $invalid} message options]}
            assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
            assert {$message eq "Use $option on or off.\nRun portable_save -help for usage."}
            assert {![file exists $path]}
        }
    }
}

# Reindex a reused trajectory while an explicit topology chooser is open.
proc check_planning_frame_race {folder} {
    set retained [mol new tests/fixtures/three-atom.psf type psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd type dcd waitfor all molid $retained
    set bundle $folder/planning-source
    portable_save $bundle -all
    set before [::portable_snapshot::signature $bundle]
    set fresh [mol new atoms 3]
    animate dup $fresh
    mol addrep $fresh
    set ::planningFixtureMolecule $retained
    # Simulate VMD processing same-count trajectory edits during the picker.
    proc tk_getOpenFile {args} {
        animate delete beg 0 end 0 $::planningFixtureMolecule
        animate dup $::planningFixtureMolecule
        return [file normalize tests/fixtures/three-atom.psf]
    }
    try {
        assert {[catch {portable_save $bundle -overwrite on -reuse $retained \
            -psf [dict create $fresh auto]} why]}
        assert {[string match {*frames changed during save planning*} $why]}
        assert {[::portable_snapshot::signature $bundle] eq $before}
    } finally {
        rename tk_getOpenFile {}
        unset ::planningFixtureMolecule
        mol delete $fresh
        mol delete $retained
    }
}

# Round-trip a displayed frame and strided frames; verify range and default exports.
proc check_current_frame {folder} {
    set source [mol new tests/fixtures/three-atom.psf type psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd type dcd waitfor all molid $source
    set values [atomselect $source all]
    foreach frame {0 2} {
        $values frame $frame
        $values set x [lrepeat 3 [expr {40.0 + $frame}]]
        $values set user4 [lrepeat 3 [expr {50.0 + $frame}]]
        molinfo $source set frame $frame
        molinfo $source set {a b c alpha beta gamma} [list [expr {60 + $frame}] 31 32 80 85 95]
    }
    $values delete
    molinfo $source set frame 1
    set selection [atomselect $source all frame 1]
    $selection set x {12.25 13.5 14.75}
    $selection set user4 {1.25 2.5 3.75}
    molinfo $source set {a b c alpha beta gamma} {30 31 32 80 85 95}
    $selection delete
    if {[molinfo $source get numreps] == 0} { mol addrep $source }
    check_save_timings $folder
    check_boolean_options $folder
    set leadingZero $folder/leading-zero
    molinfo $source set frame 0
    portable_save $leadingZero -beg 01
    set numbered [::portable_format::read_manifest $leadingZero]
    assert {[dict get $numbered molecules m0 sourceFrames] eq {0 1 2}}
    molinfo $source set frame 1
    portable_save $leadingZero -overwrite on -reuse $source
    set full [file join $folder full]
    portable_save $full -all
    set manifest [::portable_load::read_data [file join $full manifest.tcldata]]
    assert {[dict get $manifest molecules m0 frameCount] == 3}
    assert {[dict get [portable_save $full -molecules -result dict] m0 live] == $source}
    set estimate [portable_save $folder/absent -estimate -all -result dict]
    assert {![file exists $folder/absent] && [dict get $estimate write] > 0}
    set rowBytes [dict get $estimate molecules m0 write]
    set minimum [expr {3 * 3 * (12 + 16)}]
    assert {$rowBytes >= $minimum && [dict get $estimate peak] == [dict get $estimate write]}
    set failed [catch {portable_save $folder/conflicting-topology -psf [dict create $source auto] \
        -topology [dict create $source none]} why options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    set validated [portable_save $folder/absent -estimate -all -validate on -result dict]
    assert {[dict get $validated validationBytes] == 12 * 3 * 3}
    assert {[dict get $validated peak] - [dict get $estimate peak] == [dict get $validated validationBytes]}
    set estimate [portable_save $full -estimate -reuse $source -result dict]
    assert {[dict get $estimate molecules m0 write] == 0 && [dict get $estimate existing] > 0}
    set reusedBytes [::portable_snapshot::bytes_in $full/molecules/m0]
    assert {[dict get $estimate peakWithCopies] == [dict get $estimate peak] + $reusedBytes}
    rename ::portable_snapshot::free_bytes ::portable_snapshot::actual_free_bytes
    set ::testFreeBytes [dict get $estimate peak]
    # Report room for the expected writes alone to exercise the fallback warning.
    proc ::portable_snapshot::free_bytes {path} {return $::testFreeBytes}
    try {
        set limited [portable_save $full -estimate -reuse $source -result dict]
        assert {[string match {*if reused files have to be copied*} [dict get $limited spaceWarning]]}
    } finally {
        rename ::portable_snapshot::free_bytes {}
        rename ::portable_snapshot::actual_free_bytes ::portable_snapshot::free_bytes
        unset ::testFreeBytes
    }
    set traj $full/molecules/m0/trajectory.dcd
    set hardLinks [expr {![catch {file link -hard $folder/link-probe $traj}]}]
    if {$hardLinks} {file delete -- $folder/link-probe}
    set channel [open $traj rb]
    try {set originalBytes [read $channel]} finally {close $channel}
    file stat $traj before
    set reused [portable_save $full -overwrite on -reuse $source -validate on -result dict]
    set reports [lmap diagnostic [dict get $reused diagnostics] {
        if {[dict get $diagnostic code] ne "REUSED_TRAJECTORIES_UNVERIFIED"} continue
        dict get $diagnostic subject
    }]
    assert {$reports eq {m0}}
    file stat $traj after
    if {$hardLinks} {assert {$before(ino) == $after(ino)}}
    set channel [open $traj rb]
    try {assert {[read $channel] eq $originalBytes}} finally {close $channel}
    portable_save $folder/copy -reuse $source
    file stat $folder/copy/molecules/m0/trajectory.dcd copied
    if {$copied(ino) && $after(ino)} {assert {$copied(ino) != $after(ino)}}
    set added [mol new atoms 1]
    animate dup $added
    mol addrep $added
    portable_save $full -overwrite on -reuse $source
    assert {[file exists $full/molecules/m1/trajectory.dcd]}
    mol off $added
    set retained [portable_save $full -overwrite on -reuse $source -result dict]
    assert {[lsearch -exact [lmap item [dict get $retained diagnostics] {dict get $item code}] RETAINED] >= 0}
    set savedBundle [::portable_format::validate_configuration_records $full]
    assert {[dict exists $savedBundle molecules m1]}
    assert {![dict exists $savedBundle views current molecules m1]}
    mol delete $added
    portable_save $full -overwrite on -reuse $source -retain m1
    assert {[file exists $full/molecules/m1/trajectory.dcd]}
    portable_save $folder/retry -from $full -retain m1
    set channel [open $folder/retry/load.tcl a]
    try {puts $channel "# External edit"} finally {close $channel}
    set unchanged [::portable_snapshot::signature $folder/retry]
    foreach attempt {first retry} {
        assert {[catch {portable_save $folder/retry -overwrite on} why] && [string match {*stale*} $why]}
        assert {[::portable_snapshot::signature $folder/retry] eq $unchanged}
        assert {[file exists $folder/retry/molecules/m1/trajectory.dcd]}
    }
    assert {[catch {portable_save $folder/retry -from $full -overwrite on}]}
    assert {[::portable_snapshot::signature $folder/retry] eq $unchanged}
    portable_save $folder/recovered
    assert {![file exists $folder/recovered/molecules/m1]}
    assert {[file exists $folder/retry/molecules/m1/trajectory.dcd]}
    portable_save $full -overwrite on -reuse $source -remove m1
    assert {![file exists $full/molecules/m1]}
    rename ::portable_snapshot::saved ::portable_snapshot::actual_saved
    # Simulate a registration failure after publication and record lock ownership.
    proc ::portable_snapshot::saved {root scene} {
        set ::registrationLocked [file exists [file dirname $root]/.[file tail $root].portable-save.lock]
        error "Simulated registration failure"
    }
    try {
        set result [portable_save $full -overwrite on -reuse $source -result dict]
        assert {$::registrationLocked}
        assert {[file isfile $full/manifest.tcldata]}
        assert {![file exists $folder/.full.portable-save.lock]}
        assert {[dict get [lindex [dict get $result diagnostics] end] code] eq "ASSOCIATION"}
        assert {[catch {::portable_snapshot::association $full} why] && [string match {*stale*} $why]}
    } finally {
        rename ::portable_snapshot::saved {}
        rename ::portable_snapshot::actual_saved ::portable_snapshot::saved
        unset ::registrationLocked
    }
    set single [file join $folder single]
    portable_save $single -validate 1
    assert {[molinfo $source get frame] == 1}
    assert {[molinfo $source get numframes] == 3}
    set manifest [::portable_load::read_data [file join $single manifest.tcldata]]
    assert {[dict get $manifest molecules m0 frameCount] == 1}
    assert {[file size [file join $single molecules m0 cells.bin]] == 48}
    assert {[catch {portable_save [file join $folder invalid] -frame invalid} message]}
    assert {$message eq "Use -frame now or -frame with a nonnegative index.\nRun portable_save -help for usage."}
    foreach selectionArgs {{-frame now} {-all} {-beg 1 -end 2} {-frame 2} {-beg 1} {-end 1} {-all -skip 2} {-beg 1 -end 2 -skip 2} {-skip 5}} expected {1 3 2 2 2 2 3 1 2} {
        set target [file join $folder range$expected-[join $selectionArgs _]]
        portable_save $target {*}$selectionArgs -validate 1
        set data [::portable_load::read_data [file join $target manifest.tcldata]]
        assert {[dict get $data molecules m0 frameCount] == $expected}
        set checked [::portable_load::validate_configuration_records $target]
        assert {[molinfo $source get frame] == 1}
    }
    foreach selectionArgs {{-all -frame now} {-frame now -beg 0} {-beg 2 -end 1} {-frame 99} {-end 99} {-beg 1 -beg 2} {-skip 0} {-skip invalid} {-skip 1 -skip 2} {-skip} {all} {frame now} {beg 0 end 1} {skip 2} {-all -all}} {
        assert {[catch {portable_save [file join $folder invalid-range] {*}$selectionArgs}]}
    }
    foreach selectors [list [dict create $source {-psf x}] [dict create unknown {-all}] invalid \
        [dict create $source "\{"]] {
        set failed [catch {portable_save $folder/invalid-selector -frames $selectors} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
        assert {[string match {*Run portable_save -help for usage.} $message]}
    }
    assert {[catch {portable_save $folder/invalid-selector -frames [dict create $source {-beg 2 -end 1}]} why]}
    assert {[string match "*Invalid frame range for molecule $source.*" $why]}
    set irregular $folder/irregular
    animate dup $source
    molinfo $source set frame 1
    portable_save $irregular -frames [dict create $source {-beg 0 -end 3 -skip 3}] -validate on
    set data [::portable_load::read_data $irregular/manifest.tcldata]
    assert {[dict get $data molecules m0 sourceFrames] eq {0 1 3}}
    set failedRun $folder/failed-run
    file mkdir $failedRun
    set empty [::portable_snapshot::write_selected_trajectory $failedRun \
        [dict create sourceMolid $source sourceFrames {}]]
    assert {[dict get $empty frameCount] == 0 && [dict get $empty file] eq ""}
    assert {[glob -nocomplain -directory $failedRun *] eq ""}
    trace add execution ::animate leave fail_second_dcd_run
    try {
        set failed [catch {::portable_snapshot::write_selected_trajectory $failedRun \
            [dict create sourceMolid $source sourceFrames {0 1 3}]} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT TRAJECTORY}}
        assert {[string match "Could not export molecule $source as dcd.*Injected second DCD run failure." $message]}
        assert {[glob -nocomplain -directory $failedRun *.dcd] eq ""}
    } finally {trace remove execution ::animate leave fail_second_dcd_run}
    animate delete beg 3 end 3 $source
    molinfo $source set frame 1
    set strided [file join $folder strided]
    portable_save $strided -all -skip 2 -validate 1
    assert {[molinfo $source get frame] == 1}
    mol delete $source
    set restored [portable_load $strided -result dict]
    set result [dict get $restored molecules m0]
    assert {[molinfo $result get numframes] == 3}
    assert {[molinfo $result get frame] == 1}
    set values [atomselect $result all]
    foreach frame {0 2} original {0 2} {
        $values frame $frame
        foreach value [$values get x] { assert {$value == 40.0 + $original} }
        foreach value [$values get user4] { assert {$value == 50.0 + $original} }
        molinfo $result set frame $frame
        assert {[molinfo $result get a] == 60 + $original}
    }
    $values delete
    molinfo $result set frame 0
    assert {[::portable_snapshot::drawing_frames {-1 99} 3] eq {}}
    assert {[::portable_snapshot::drawing_frames {} 3] eq {}}
    assert {[::portable_snapshot::drawing_frames {-3:2:4 -1 99} 5] eq {1 3}}
    mol drawframes $result 0 {-1 99}
    portable_save $folder/no-drawn-frames
    set emptyDraw [::portable_format::validate_configuration_records $folder/no-drawn-frames]
    assert {[dict get $emptyDraw manifest molecules m0 sourceFrames] eq {0}}
    set rep [lindex [dict get $emptyDraw views current molecules m0 reps] 0]
    assert {[dict get $rep drawFrames] eq ""}
    mol drawframes $result 0 {0:2:}
    portable_save $folder/drawn
    set drawn [::portable_format::validate_configuration_records $folder/drawn]
    assert {[dict get $drawn manifest molecules m0 sourceFrames] eq {0 2}}
    set rep [lindex [dict get $drawn views current molecules m0 reps] 0]
    assert {[dict get $rep drawFrames] eq {0 1}}
    portable_save $folder/drawn -overwrite on -reuse $result
    mol drawframes $result 0 {0 1}
    assert {[catch {portable_save $folder/drawn -overwrite on -reuse $result} why]}
    assert {[string match {*needs frame 1*} $why]}
    mol drawframes $result 0 now
    set shifted $folder/shifted
    portable_save $shifted -all
    animate dup $result
    molinfo $result set frame 1
    portable_save $shifted -overwrite on -reuse $result
    # Simulate a rejected deletion targeting the associated molecule.
    set rejected [list animate delete beg 0 end 0 $result]
    ::portable_snapshot::invalidate_deleted_frames $rejected enter
    ::portable_snapshot::invalidate_deleted_frames $rejected 1 rejected leave
    portable_save $shifted -overwrite on -reuse $result
    animate delete beg 0 end 0 $result
    molinfo $result set frame 1
    assert {[catch {portable_save $shifted -overwrite on -reuse $result} why] && [string match {*Frames were removed*} $why]}
    animate dup $result
    molinfo $result set frame 1
    assert {[catch {portable_save $shifted -overwrite on -reuse $result}]}
    portable_save $shifted -overwrite on -all
    portable_save $shifted -overwrite on -reuse $result
    # Reindex a reused molecule after planning, without changing its frame count.
    proc shift_reused_frames {label done total} {
        if {$label eq "Publishing bundle"} {
            animate delete beg 0 end 0 $::reuseTarget
            animate dup $::reuseTarget
        }
    }
    set ::reuseTarget $result
    set previous [::portable_snapshot::signature $shifted]
    set ::portable_common::observer shift_reused_frames
    try {
        assert {[catch {portable_save $shifted -overwrite on -reuse $result} why]}
        assert {[string match {*frames changed during export*} $why]}
    } finally {set ::portable_common::observer {}}
    assert {[::portable_snapshot::signature $shifted] eq $previous}
    assert {[catch {portable_save $shifted -overwrite on -reuse $result} why] && [string match {*Frames were removed*} $why]}
    portable_save $shifted -overwrite on -all
    lassign [::portable_common::frame_state $result] count generation
    # Deliver native deletion events without entering the Tcl animate trace.
    foreach request {{beg 0 end 2 skip 1} {beg 0 end 0 skip 2}} {
        set ::vmd_logfile "animate delete  $request $result"
        assert {[::portable_common::frame_state $result] eq [list $count $generation]}
    }
    portable_save $shifted -overwrite on -reuse $result
    set published [::portable_snapshot::signature $shifted]
    set ::vmd_logfile "animate delete  beg 0 end 0 skip 0 $result"
    assert {[::portable_common::frame_state $result] eq [list $count [expr {$generation + 1}]]}
    assert {[catch {portable_save $shifted -overwrite on -reuse $result} why] &&
        [string match {*Frames were removed*} $why]}
    assert {[::portable_snapshot::signature $shifted] eq $published}
    mol delete $result
    set loaded [portable_load $single -result dict]
    set molid [dict get $loaded molecules m0]
    assert {[molinfo $molid get numframes] == 1}
    assert {[molinfo $molid get frame] == 0}
    set selection [atomselect $molid all]
    assert {[$selection get x] eq {12.25 13.5 14.75}}
    assert {[$selection get user4] eq {1.25 2.5 3.75}}
    foreach actual [molinfo $molid get {a b c alpha beta gamma}] expected {30 31 32 80 85 95} {
        assert {abs($actual - $expected) < 1e-5}
    }
    $selection delete
    mol delete $molid
}

if {[catch {
    set channel [file tempfile folder]
    close $channel
    file delete -- $folder
    file mkdir $folder
    try {
        check_current_frame $folder
        check_planning_frame_race $folder
    } finally {file delete -force -- $folder}
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: displayed-frame save and default displayed frame}
quit

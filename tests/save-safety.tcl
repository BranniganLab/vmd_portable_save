# Run from the repository root in fresh VMD text mode with -e tests/save-safety.tcl.
source portable_save.tcl

# Raise an error when the caller's condition is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Write a Tcl record or sentinel to a test path.
proc write_test_file {path data} {
    set channel [open $path w]
    try {
        puts $channel $data
    } finally {
        close $channel
    }
}

# Exercise writer and isolated-validator failures against an existing destination.
# Verify the published files and the live frame survive each failed save.
proc check_validation_failures {temp directory molid manifest} {
    set manifestPath [file join $directory manifest.tcldata]
    set path [file join $directory [dict get $manifest molecules m0 trajectory file]]
    set trajectory [::portable_load::read_data $path]
    set frame [molinfo $molid get frame]

    rename ::portable_snapshot::select_trajectory_export_format ::portable_snapshot::fixture_format
    # Select an unavailable writer while retaining the real VMD write path.
    proc ::portable_snapshot::select_trajectory_export_format {molid} {
        return [dict create format unavailable_fixture_writer fallback {}]
    }
    try {
        set failed [catch {portable_save $directory -overwrite 1} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT TRAJECTORY}}
        assert {[string match "*molecule $molid as unavailable_fixture_writer*" $message]}
    } finally {
        rename ::portable_snapshot::select_trajectory_export_format {}
        rename ::portable_snapshot::fixture_format ::portable_snapshot::select_trajectory_export_format
    }
    assert {[::portable_load::read_data $manifestPath] eq $manifest}
    assert {[::portable_load::read_data $path] eq $trajectory}
    assert {[molinfo $molid get frame] == $frame}

    rename ::portable_snapshot::write_stage ::portable_snapshot::fixture_write_stage
    # Replace the staged XYZ with different coordinates, forwarding optional timings.
    proc ::portable_snapshot::write_stage {stage snapshot topology scratch {timingVar {}}} {
        set timingTarget {}
        if {$timingVar ne ""} {
            upvar 1 $timingVar timings
            set timingTarget timings
        }
        set diagnostics [fixture_write_stage $stage $snapshot $topology $scratch $timingTarget]
        write_test_file [file join $stage molecules m0 trajectory.xyz] "2\nchanged frame\nC 9 0 0\nC 1 0 0"
        return $diagnostics
    }
    try {
        set failed [catch {portable_save $directory -overwrite 1 -validate 1} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VALIDATION}}
        assert {[string match {*xyz trajectory differs at frame 0, atom 0*} $message]}
    } finally {
        rename ::portable_snapshot::write_stage {}
        rename ::portable_snapshot::fixture_write_stage ::portable_snapshot::write_stage
    }
    assert {[::portable_load::read_data $manifestPath] eq $manifest}
    assert {[::portable_load::read_data $path] eq $trajectory}
    assert {[molinfo $molid get frame] == $frame}

    set validator $::portable_snapshot::validatorSource
    set script [file join $temp validator.tcl]
    set ::portable_snapshot::validatorSource $script
    try {
        write_test_file $script {puts PORTABLE_VALIDATOR_PASS
puts {Segmentation fault (core dumped)}
quit}
        set failed [catch {portable_save $directory -overwrite 1 -validate 1} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VALIDATION}}
        assert {[string match {*Segmentation fault*} $message]}

        write_test_file $script {quit}
        set failed [catch {portable_save $directory -overwrite 1 -validate 1} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VALIDATION}}
        assert {[string match {*without a validation result*} $message]}
    } finally {
        set ::portable_snapshot::validatorSource $validator
        file delete -- $script
    }
    assert {[::portable_load::read_data $manifestPath] eq $manifest}
    assert {[::portable_load::read_data $path] eq $trajectory}
    assert {[molinfo $molid get frame] == $frame}
    assert {[::portable_snapshot::directory_entries $temp] eq {bundle}}
}

# Simulate an unavailable axes query while capturing existing appearance.
proc reject_axes_query {command operation} {
    if {[lrange $command 1 end] eq {location}} {error "Fixture axes query unavailable."}
}

# Verify rollback capture skips unavailable settings and strict capture still fails.
proc check_rollback_capture {} {
    trace add execution ::axes enter reject_axes_query
    try {
        set shared [::portable_common::capture_shared 1]
        assert {![dict exists $shared display axes] && [dict exists $shared display size]}
        assert {[catch {::portable_common::capture_shared} why] && $why eq "Fixture axes query unavailable."}
    } finally {trace remove execution ::axes enter reject_axes_query}
}

# Check public save destination protection, staging failure, and load compatibility.
proc check_safety {temp} {
    set molid [mol new atoms 2]
    mol addfile [file join tests fixtures two-atom.xyz] type xyz last 0 waitfor all molid $molid
    mol addrep $molid
    set selection [atomselect $molid all]
    $selection set user {1 0}
    $selection delete
    set bundle [file join $temp bundle]
    set failed [catch {portable_save $bundle -validate invalid} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    set validator $::portable_snapshot::validatorSource
    set ::portable_snapshot::validatorSource [file join $temp missing-validator.tcl]
    try {
        set result [portable_save $bundle -result dict]
    } finally {
        set ::portable_snapshot::validatorSource $validator
    }
    assert {[dict get $result views] eq "current"}
    assert {[dict get $result directory] eq [file normalize $bundle]}
    set manifestPath [file join $bundle manifest.tcldata]
    set original [::portable_load::read_data $manifestPath]
    check_validation_failures $temp $bundle $molid $original
    set failed [catch {portable_save $bundle} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[string match {*bundle directory to create, including its new name*} $message]}
    assert {[string first [list portable_save [file join [file normalize $bundle] figure_4]] $message] >= 0}
    assert {[string match {*-overwrite on*} $message]}

    set empty [file join $temp empty]
    file mkdir $empty
    set confirmation [portable_save $empty -validate 1]
    assert {$confirmation eq "Saved current view to [file normalize $empty]"}
    set unrelated [file join $temp unrelated]
    file mkdir $unrelated
    write_test_file [file join $unrelated .important] keep
    set failed [catch {portable_save $unrelated -overwrite 1} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[::portable_load::read_data [file join $unrelated .important]] eq "keep"}
    if {![catch {file link -symbolic $unrelated/link $unrelated/.important}]} {
        set failed [catch {portable_save $unrelated} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
        assert {[string match {*bundle directory to create*} $message]}
    }

    set extra [file join $bundle molecules m0 .unrelated]
    write_test_file $extra keep
    set failed [catch {portable_save $bundle -overwrite 1} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[::portable_load::read_data $extra] eq "keep"}
    file delete -- $extra

    rename ::portable_snapshot::write_and_verify_staged_configuration ::portable_snapshot::fixture_stage
    # Simulate an I/O error after creating partial staged output.
    proc ::portable_snapshot::write_and_verify_staged_configuration {stage snapshot topology validate {timingVar {}}} {
        write_test_file [file join $stage partial] partial
        error "forced staging failure"
    }
    try {
        set failed [catch {portable_save $bundle -overwrite 1} message options]
        assert {$failed && [string match {*forced staging failure*} $message]}
    } finally {
        rename ::portable_snapshot::write_and_verify_staged_configuration {}
        rename ::portable_snapshot::fixture_stage ::portable_snapshot::write_and_verify_staged_configuration
    }
    assert {[::portable_load::read_data $manifestPath] eq $original}
    assert {[lsort [::portable_snapshot::directory_entries $temp]] eq {bundle empty unrelated}}

    set ::fixture_destination [file normalize $bundle]
    rename ::file ::fixture_file
    # Fail only the final stage-to-destination rename, allowing backup rollback.
    proc ::file {command args} {
        if {$command eq "rename" && [lindex $args end] eq $::fixture_destination &&
            ![string match *.previous [lindex $args end-1]]} {
            error "forced publication failure"
        }
        tailcall ::fixture_file $command {*}$args
    }
    try {
        set failed [catch {portable_save $bundle -overwrite 1} message]
        assert {$failed && [string match {*forced publication failure*} $message]}
    } finally {
        rename ::file {}
        rename ::fixture_file ::file
        unset ::fixture_destination
    }
    assert {[::portable_load::read_data $manifestPath] eq $original}
    assert {[::portable_snapshot::directory_entries $temp] eq {bundle empty unrelated}}

    # Check version 1 rejection before replacing a valid version 3 configuration.
    write_test_file $manifestPath [dict replace $original version 1]
    set failed [catch {portable_load $bundle} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VERSION}}
    assert {[string match {*included loader*} $message]}
    set failed [catch {portable_save $bundle -overwrite 1} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[string match {*Choose a new destination*} $message]}
    assert {[dict get [::portable_load::read_data $manifestPath] version] == 1}
    write_test_file $manifestPath $original
    mol rename $molid Replacement
    portable_save $bundle -overwrite 1
    assert {[dict get [::portable_load::read_data $manifestPath] molecules m0 name] eq "Replacement"}
    assert {[file isfile [file join $bundle load.tcl]]}
    set sharedPath [file join $bundle shared.tcldata]
    set shared [::portable_load::read_data $sharedPath]
    dict set shared display unsupported_test_setting on
    write_test_file $sharedPath $shared
    set viewPath [file join $bundle views v0.tcldata]
    set view [::portable_load::read_data $viewPath]
    set reps [dict get $view molecules m0 reps]
    lappend reps [dict replace [lindex $reps 0] style UnsupportedTestStyle]
    dict set view molecules m0 reps $reps
    write_test_file $viewPath $view

    set before [molinfo list]
    set failed [catch {source $bundle/load.tcl} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    assert {[string match {*unsupported_test_setting*} $message]}
    assert {[molinfo list] eq $before}
    dict unset shared display unsupported_test_setting
    write_test_file $sharedPath $shared
    set failed [catch {source $bundle/load.tcl} message options]
    assert {$failed && [string match {*representation 1*} $message]}
    assert {[molinfo list] eq $before}
    dict set shared display unsupported_test_setting on
    write_test_file $sharedPath $shared

    set portable_load_policy best-effort
    set portable_load_result dict
    set result [source $bundle/load.tcl]
    set subjects [lmap diagnostic [dict get $result diagnostics] {dict get $diagnostic subject}]
    assert {"display unsupported_test_setting" in $subjects}
    assert {"current m0 representation 1" in $subjects}
    assert {[molinfo [dict get $result molecules m0] get numreps] == 1}

    dict unset shared display unsupported_test_setting
    write_test_file $sharedPath $shared
    dict set view molecules m0 reps [lrange $reps 0 end-1]
    write_test_file $viewPath $view
    set channel [open [file join $bundle molecules m0 channels.bin] r+b]
    try {
        seek $channel -4 end
        puts -nonewline $channel [binary format H8 0000c07f]
    } finally {
        close $channel
    }
    set before [molinfo list]
    foreach portable_load_policy {strict best-effort} {
        set failed [catch {source $bundle/load.tcl} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
        assert {[molinfo list] eq $before}
    }
}

# Exercise compatibility policies and records that predate shared scene settings.
proc check_scene_compatibility {temp} {
    set original [mol new tests/fixtures/one-atom.xyz type xyz waitfor all]
    graphics $original point {1 2 3}
    set originalGraphics [graphics $original info 0]
    axes location Off
    display resize 840 480
    stage location Origin
    display fps on
    set directory $temp/scene-compatibility
    portable_save $directory
    set path $directory/shared.tcldata
    set saved [::portable_load::read_data $path]
    set unsupported $saved
    dict set unsupported display stereo UnsupportedStereoMode
    set commands [dict get $unsupported graphics m0]
    lappend commands {material PortableMissingGraphicsMaterial}
    dict set unsupported graphics m0 $commands
    write_test_file $path $unsupported

    axes location LowerLeft
    set before [molinfo list]
    set failed [catch {portable_load $directory} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    assert {[string match {Cannot load display stereo*} $message]}
    assert {[molinfo list] eq $before && [axes location] eq "LowerLeft"}

    dict set unsupported display stereo [dict get $saved display stereo]
    write_test_file $path $unsupported
    set failed [catch {portable_load $directory} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    assert {[string match {Cannot load m0 custom graphics*} $message]}
    assert {[molinfo list] eq $before}

    dict set unsupported display stereo UnsupportedStereoMode
    write_test_file $path $unsupported
    set loaded [portable_load $directory -compatibility best-effort -result dict]
    set imported [dict get $loaded molecules m0]
    set subjects [lmap entry [dict get $loaded diagnostics] {dict get $entry subject}]
    assert {"display stereo" in $subjects && "m0 custom graphics" in $subjects}
    assert {[axes location] eq "Off" && [stage location] eq "Origin"}
    assert {![llength [graphics $imported list]]}
    assert {[graphics $original list] eq {0} && [graphics $original info 0] eq $originalGraphics}
    mol delete $imported

    set legacy [dict remove $saved graphics labels]
    foreach key {axes size stereo stereoswap culling rendermode fps
        {stage location} {stage size} {stage panels} {label textsize} {label textthickness}} {
        dict unset legacy display $key
    }
    write_test_file $path $legacy
    axes location LowerLeft
    display resize 640 640
    stage location Off
    display fps off
    set loaded [portable_load $directory -result dict]
    set imported [dict get $loaded molecules m0]
    assert {[axes location] eq "LowerLeft" && [display get size] eq {640 640}}
    assert {[stage location] eq "Off" && [display get fps] eq "off"}
    assert {[graphics $original info 0] eq $originalGraphics}
    mol delete $imported
    mol delete $original
    file delete -force -- $directory
}

# Check that the dashboard sees the imported structure only after frames are ready.
proc check_colvars_dashboard {temp} {
    mol new tests/fixtures/one-atom.xyz type xyz waitfor all
    set directory $temp/colvars
    portable_save $directory
    namespace eval ::cv_dashboard {
        variable mol -1
        variable frames {}
        # Record the frame count that the dashboard would use to initialize Colvars.
        proc update_mol_list {name molid op} {
            variable mol
            variable frames
            if {$mol == -1 && $::vmd_initialize_structure($molid) == 1} {
                set mol $molid
                lappend frames [molinfo $molid get numframes]
            }
        }
    }
    set callback {write ::cv_dashboard::update_mol_list}
    trace add variable ::vmd_initialize_structure {*}$callback
    try {
        set path $directory/shared.tcldata
        set saved [::portable_load::read_data $path]
        set broken $saved
        dict set broken graphics m0 {{material PortableMissingGraphicsMaterial}}
        write_test_file $path $broken
        set before [molinfo list]
        set failed [catch {source $directory/load.tcl} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
        assert {$::cv_dashboard::frames eq {} && [molinfo list] eq $before}
        assert {$callback in [trace info variable ::vmd_initialize_structure]}
        write_test_file $path $saved

        set portable_load_result dict
        set result [source $directory/load.tcl]
        assert {$::cv_dashboard::frames eq {1}}
        assert {$::cv_dashboard::mol == [dict get $result molecules m0]}
        assert {$callback in [trace info variable ::vmd_initialize_structure]}
    } finally {
        trace remove variable ::vmd_initialize_structure {*}$callback
        namespace delete ::cv_dashboard
        mol delete all
        file delete -force -- $directory
    }
}

# Keep stored graphics when their live zero-atom molecule has been emptied.
proc check_retained_graphics {temp} {
    set molid [mol new]
    graphics $molid sphere {0 0 0}
    set bundle $temp/graphics-retained
    try {
        portable_save $bundle
        set before [::portable_format::validate_configuration_records $bundle]
        graphics $molid delete all
        portable_save $bundle -estimate
        portable_save $bundle -overwrite on
        set after [::portable_format::validate_configuration_records $bundle]
        assert {[dict get $after shared graphics] eq [dict get $before shared graphics]}
    } finally {mol delete $molid}
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        check_colvars_dashboard $temp
        check_scene_compatibility $temp
        check_rollback_capture
        set legacyMaterial {opacity 1.0 diffuse 0.5}
        set liveMaterial {diffuse 0.50 emission {0 0 0} emissionpower 0 opacity 1}
        assert {[::portable_snapshot::material_matches $legacyMaterial $liveMaterial]}
        assert {![::portable_snapshot::material_matches [dict replace $legacyMaterial opacity 0.5] $liveMaterial]}
        assert {[::portable_snapshot::material_matches {emission {0.0 0.0 0.0}} $liveMaterial]}
        check_safety $temp
        check_retained_graphics $temp
    } finally {
        file delete -force -- $temp
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: save publication and load safety}
quit

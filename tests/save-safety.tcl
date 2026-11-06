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

# Check public save destination protection, staging failure, and load compatibility.
proc check_safety {temp} {
    set molid [mol new atoms 2]
    mol addfile [file join tests fixtures two-atom.xyz] type xyz last 0 waitfor all molid $molid
    mol addrep $molid
    set bundle [file join $temp bundle]
    set result [portable_save $bundle -result dict]
    assert {[dict get $result views] eq "current"}
    assert {[dict get $result directory] eq [file normalize $bundle]}
    set manifestPath [file join $bundle manifest.tcldata]
    set original [::portable_load::read_data $manifestPath]
    set failed [catch {portable_save $bundle} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}

    set empty [file join $temp empty]
    file mkdir $empty
    set confirmation [portable_save $empty]
    assert {$confirmation eq "Saved current view to [file normalize $empty]"}
    set unrelated [file join $temp unrelated]
    file mkdir $unrelated
    write_test_file [file join $unrelated .important] keep
    set failed [catch {portable_save $unrelated -overwrite 1} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[::portable_load::read_data [file join $unrelated .important]] eq "keep"}

    set extra [file join $bundle molecules m0 .unrelated]
    write_test_file $extra keep
    set failed [catch {portable_save $bundle -overwrite 1} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    assert {[::portable_load::read_data $extra] eq "keep"}
    file delete -- $extra

    rename ::portable_snapshot::stage_views ::portable_snapshot::fixture_stage
    # Simulate an I/O error after creating partial staged output.
    proc ::portable_snapshot::stage_views {stage snapshot topology} {
        write_test_file [file join $stage partial] partial
        error "forced staging failure"
    }
    try {
        set failed [catch {portable_save $bundle -overwrite 1} message options]
        assert {$failed && [string match {*forced staging failure*} $message]}
    } finally {
        rename ::portable_snapshot::stage_views {}
        rename ::portable_snapshot::fixture_stage ::portable_snapshot::stage_views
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

    # Check version 1 rejection before replacing a valid version 2 configuration.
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
    set failed [catch {source [file join $bundle load.tcl]} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    assert {[string match {*unsupported_test_setting*} $message]}
    assert {[molinfo list] eq $before}
    dict unset shared display unsupported_test_setting
    write_test_file $sharedPath $shared
    set failed [catch {source [file join $bundle load.tcl]} message options]
    assert {$failed && [string match {*representation 1*} $message]}
    assert {[molinfo list] eq $before}
    dict set shared display unsupported_test_setting on
    write_test_file $sharedPath $shared

    set portable_load_policy best-effort
    set portable_load_result dict
    set result [source [file join $bundle load.tcl]]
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
        puts -nonewline $channel [binary format H8 0000c07f]
    } finally {
        close $channel
    }
    set before [molinfo list]
    foreach portable_load_policy {strict best-effort} {
        set failed [catch {source [file join $bundle load.tcl]} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
        assert {[molinfo list] eq $before}
    }
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        check_safety $temp
    } finally {
        file delete -force -- $temp
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: save publication and load safety}
quit

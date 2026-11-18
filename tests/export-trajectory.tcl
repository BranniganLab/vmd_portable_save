# Run through the diagnostic runner in a fresh VMD process.
source portable_save.tcl

# Raise an error when the caller's condition is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Verify format selection, edited live frames, and deletion before reading the export.
proc check_trajectory_export {folder} {
    set psf [file join tests fixtures three-atom.psf]
    set dcd [file join tests fixtures three-atom.dcd]
    set xyz [file join tests fixtures three-atom.xyz]
    set pdb [file join tests fixtures three-atom.pdb]
    set molid [mol new $psf type psf waitfor all]
    set result [::portable_snapshot::export_trajectory $folder $molid]
    assert {[dict get $result file] eq {} && [dict get $result fallback] ne {}}

    mol addfile $pdb type pdb waitfor all molid $molid
    set result [::portable_snapshot::export_trajectory $folder $molid]
    assert {[dict get $result format] eq "pdb" && [dict get $result frameCount] == 1}
    assert {[dict get $result file] eq "trajectory.pdb"}
    mol addfile $dcd type dcd first 1 waitfor all molid $molid
    mol addfile $dcd type dcd last 0 waitfor all molid $molid
    assert {[molinfo $molid get numframes] == 4}
    animate delete beg 1 end 1 $molid
    molinfo $molid set frame 1
    set selection [atomselect $molid {index 0} frame 1]
    $selection set x 12.25
    $selection delete

    set result [::portable_snapshot::export_trajectory $folder $molid]
    assert {[dict get $result format] eq "dcd" && [dict get $result fallback] eq {}}
    assert {[dict get $result frameCount] == 3}
    assert {[molinfo $molid get frame] == 1}
    mol delete $molid
    assert {$molid ni [molinfo list]}

    set loaded [mol new $psf type psf waitfor all]
    mol addfile [file join $folder [dict get $result file]] type dcd waitfor all molid $loaded
    assert {[molinfo $loaded get numframes] == 3}
    set selection [atomselect $loaded {index 0}]
    foreach frame {0 1 2} expected {{0 -1 0} {12.25 2 0} {0 0 0}} {
        $selection frame $frame
        foreach actual [lindex [$selection get {x y z}] 0] value $expected {
            assert {abs($actual - $value) < 1e-5}
        }
    }
    $selection delete
    mol addfile $xyz type xyz waitfor all molid $loaded
    set mixed [::portable_snapshot::select_trajectory_export_format $loaded]
    assert {[dict get $mixed format] eq "dcd" && [dict get $mixed fallback] ne {}}
    mol delete $loaded
}

# Simulate XTC/TRR source metadata while using the real DCD writer and reader.
# Restore molinfo and remove temporary molecules even when an assertion fails.
proc check_read_only_trajectory_export {folder} {
    set molid [mol new tests/fixtures/three-atom.psf type psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd type dcd waitfor all molid $molid
    set sourceSelection [atomselect $molid all frame 1]
    try {set expected [$sourceSelection get {x y z}]} finally {$sourceSelection delete}
    set loaded -1
    rename ::molinfo ::original_molinfo
    # Override only the source format query; forward all other VMD queries unchanged.
    proc ::molinfo {args} {
        if {[lrange $args 1 end] eq {get filetype}} {
            return [list [list psf $::readOnlySourceFormat]]
        }
        tailcall ::original_molinfo {*}$args
    }
    try {
        foreach ::readOnlySourceFormat {xtc trr} {
            set result [::portable_snapshot::export_trajectory $folder $molid 1 1 1]
            assert {[dict get $result format] eq "dcd"}
            assert {[dict get $result file] eq "trajectory.dcd"}
            assert {[dict get $result frameCount] == 1}
            assert {[string match "*not writing*" [dict get $result fallback]]}
            set loaded [mol new tests/fixtures/three-atom.psf type psf waitfor all]
            mol addfile [file join $folder trajectory.dcd] type dcd waitfor all molid $loaded
            assert {[molinfo $loaded get numframes] == 1}
            set selection [atomselect $loaded all]
            try {
                assert {[$selection get {x y z}] eq $expected}
            } finally {$selection delete}
            mol delete $loaded
            set loaded -1
            file delete [file join $folder trajectory.dcd]
        }
    } finally {
        rename ::molinfo {}
        rename ::original_molinfo ::molinfo
        unset -nocomplain ::readOnlySourceFormat
        if {$loaded != -1} {mol delete $loaded}
        mol delete $molid
    }
}

if {[catch {
    set channel [file tempfile folder]
    close $channel
    file delete -- $folder
    file mkdir $folder
    try {
        check_trajectory_export $folder
        file delete -force -- {*}[glob -nocomplain -directory $folder *]
        check_read_only_trajectory_export $folder
    } finally {
        file delete -force -- $folder
    }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: live trajectory export and molecule deletion}
quit

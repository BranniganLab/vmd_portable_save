# Run from the repository root in fresh VMD text mode with -e tests/restore-single.tcl.
source portable_save.tcl

# Raise an error if a condition in the caller's scope is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Create a PSF with a three-atom angle for testing topology retention.
proc write_fixture_psf {path} {
    set channel [open $path w]
    try {
        puts $channel {PSF

       1 !NTITLE
 REMARKS checkpoint 4 test fixture

       3 !NATOM
       1 SEG  1    MOL  C1   CT       0.000000       12.0110           0
       2 SEG  1    MOL  C2   CT       0.000000       12.0110           0
       3 SEG  1    MOL  O1   OT       0.000000       15.9990           0

       2 !NBOND: bonds
       1       2       2       3

       1 !NTHETA: angles
       1       2       3

       0 !NPHI: dihedrals

       0 !NIMPHI: impropers

       0 !NDON: donors

       0 !NACC: acceptors

       0 !NNB

       0       0       0

       0       0 !NGRP}
    } finally {
        close $channel
    }
}

# Return the state used to verify that restoration leaves a pre-existing molecule intact.
proc occupied_state {molid} {
    return [list [molinfo top] [molinfo $molid get {
        rotate_matrix center_matrix scale_matrix global_matrix frame numreps
        displayed fixed active {rep 0} {selection 0}
    }]]
}

# Stage, move and restore a snapshot containing PSF-backed and native molecules.
proc run_restore_check {temp} {
    set psf [file join $temp original.psf]
    write_fixture_psf $psf
    set dcd [file join $temp original.dcd]
    set seed [mol new $psf type psf waitfor all]
    for {set i 0} {$i < 3} {incr i} {
        animate dup $seed
    }
    animate write dcd $dcd waitfor all $seed
    mol delete $seed
    set source [mol new $psf type psf waitfor all]
    mol addfile $dcd type dcd waitfor all molid $source
    set plain [mol new atoms 1]
    mol rename $source {PSF fixture}
    mol rename $plain {Native fixture}
    foreach molid [list $source $plain] {
        set sel [atomselect $molid all]
        for {set i 0} {$i < 3} {incr i} {
            if {$molid == $plain} {
                animate dup $molid
            }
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
    display projection Orthographic
    set snapshot [::portable_snapshot::capture_current]
    set stage [file join $temp stage]
    file mkdir $stage
    ::portable_snapshot::stage_current $stage $snapshot [dict create m0 $psf]
    mol delete $source
    mol delete $plain
    file delete -- $psf $dcd
    set relocated [file join $temp "Moved snapshot \u00e9"]
    file rename -- $stage $relocated

    set existing [mol new atoms 1]
    animate dup $existing
    mol addrep $existing
    molinfo $existing set global_matrix {{{1 0 0 7} {0 1 0 8} {0 0 1 9} {0 0 0 1}}}
    set before [occupied_state $existing]
    color Molecule {PSF fixture} green
    color Display Background black
    display projection Perspective
    set restored [source [file join $relocated restore.tcl]]
    assert {[occupied_state $existing] eq $before}
    assert {[dict get [lindex [dict get $restored diagnostics] end] code] eq "OCCUPIED_WORKSPACE"}
    assert {[dict get $restored directory] eq [file normalize $relocated]}
    assert {[portable_view list] eq {{id current note {}}}}
    foreach id {m0 m1} original [list $source $plain] {
        set molid [dict get $restored molecules $id]
        assert {$molid != $original && $molid != $existing}
        assert {[molinfo $molid get frame] == 1}
        assert {[molinfo $molid get numframes] == 3}
        set rep [lindex [dict get $snapshot view molecules $id reps] 0]
        assert {[molinfo $molid get {{rep 0} {selection 0} {color 0}}] eq
            [list [dict get $rep style] [dict get $rep selection] [dict get $rep color]]}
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
            assert {[$sel getbonds] eq {1 {0 2} 1}}
            assert {[file tail [lindex [molinfo $molid get filename] 0 0]] eq "structure.psf"}
        }
        $sel delete
    }
    assert {[colorinfo category Display Background] eq "white"}
    assert {[colorinfo category Molecule {PSF fixture}] eq "red"}
    assert {[display get projection] eq "Orthographic"}
    portable_view show current
    assert {[occupied_state $existing] eq $before}

    set beforeMolecules [molinfo list]
    set path [file join $relocated molecules m0 cells.tcldata]
    set channel [open $path w]
    puts $channel {0 0 0 90 90 90}
    close $channel
    set failed [catch {source [file join $relocated restore.tcl]} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $beforeMolecules}
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        run_restore_check $temp
    } finally {
        file delete -force -- $temp
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: relocated single-view restore}
quit

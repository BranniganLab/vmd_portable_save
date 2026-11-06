# Run from the repository root in fresh VMD text mode with -e tests/export-molecules.tcl.
source portable_save.tcl

# Raise an error if the condition is false in the caller's scope.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Read a complete UTF-8 Tcl data file without evaluating it.
proc read_record {path} {
    set channel [open $path r]
    try {
        fconfigure $channel -encoding utf-8 -translation lf
        return [string trimright [read $channel] \n]
    } finally {
        close $channel
    }
}

# Compare numeric rows recursively using the v1 absolute and relative tolerances.
proc compare_numbers {actual expected} {
    assert {[llength $actual] == [llength $expected]}
    foreach a $actual b $expected {
        if {[llength $b] == 1} {
            assert {abs($a - $b) <= 1e-6 + 1e-6 * abs($b)}
        } else {
            compare_numbers $a $b
        }
    }
}

# Create a fixture with distinct topology, optional trajectory, and edited frame data.
proc make_molecule {name frameCount} {
    set molid [mol new atoms 2]
    if {$frameCount > 0} {
        mol addfile [file join tests fixtures two-atom.xyz] type xyz last [expr {$frameCount - 1}] waitfor all molid $molid
    }
    mol rename $molid $name
    set sel [atomselect $molid all]
    $sel set {name type element atomicnumber resname resid chain segname altloc occupancy beta mass charge radius} {
        {C CT C 6 MOL 1 A SEG {} 0.75 2.5 12.1 -0.25 1.7}
        {O OT O 8 MOL 1 A SEG B 0.5 3.5 16.1 0.25 1.5}
    }
    $sel setbonds {{1} {0}}
    $sel setbondorders {{2.0} {2.0}}
    $sel setbondtypes {{double} {double}}
    mol reanalyze $molid
    for {set i 0} {$i < $frameCount} {incr i} {
        $sel frame $i
        $sel set {x y z user user2 user3 user4} [list \
            [list [expr {20.125 + $i}] 2 -3 $i 2 3 4] \
            [list -4 [expr {5.5 + $i}] 6 7 $i 9 10]]
    }
    if {$frameCount > 0} {
        foreach frame {0 1} cell {{10 11 12 90 90 90} {11.5 12.25 13.125 80 85 95}} {
            molinfo $molid set frame $frame
            molinfo $molid set {a b c alpha beta gamma} $cell
        }
    }
    $sel delete
    mol addrep $molid
    mol modselect 0 $molid {index 0}
    return $molid
}

# Rebuild a scratch molecule from exported records, then compare it with the original.
proc check_reload {stage source record} {
    foreach field {atoms bonds frames cells} {
        set path [dict get $record $field]
        assert {[file pathtype $path] eq "relative"}
        set $field [read_record [file join $stage $path]]
    }
    set frameCount [dict get $record frameCount]
    assert {[llength [split $frames \n]] == $frameCount}
    assert {[llength [split $cells \n]] == $frameCount}
    set target [mol new atoms [dict get $record atomCount]]
    assert {$target != $source}
    if {$frameCount > 0} {
        mol addfile [file join tests fixtures two-atom.xyz] type xyz last [expr {$frameCount - 1}] waitfor all molid $target
    }
    set from [atomselect $source all]
    set to [atomselect $target all]
    set fields [dict get $atoms fields]
    # VMD exposes insertion as read-only. This fixture uses the default value.
    foreach field $fields {
        if {$field eq "insertion"} {
            continue
        }
        set index [lsearch -exact $fields $field]
        $to set $field [lmap row [dict get $atoms rows] {lindex $row $index}]
    }
    set neighbors {}
    set orders {}
    set types {}
    foreach row $bonds {
        set n {}
        set o {}
        set t {}
        foreach triple $row {
            lassign $triple neighbor order type
            lappend n $neighbor
            lappend o $order
            lappend t $type
        }
        lappend neighbors $n
        lappend orders $o
        lappend types $t
    }
    $to setbonds $neighbors
    $to setbondorders $orders
    $to setbondtypes $types
    mol reanalyze $target
    assert {[$from num] == [$to num] && [$to num] == 2}
    assert {[$to get $fields] eq [$from get $fields]}
    foreach getter {getbonds getbondorders getbondtypes} {
        assert {[$to $getter] eq [$from $getter]}
    }

    set initial [molinfo $source get frame]
    set i 0
    set cellFields {a b c alpha beta gamma}
    set frameFields {x y z user user2 user3 user4}
    foreach frame [split $frames \n] cell [split $cells \n] {
        $from frame $i
        $to frame $i
        $to set $frameFields $frame
        molinfo $source set frame $i
        molinfo $target set frame $i
        molinfo $target set $cellFields $cell
        compare_numbers [$to get $frameFields] [$from get $frameFields]
        compare_numbers [molinfo $target get $cellFields] [molinfo $source get $cellFields]
        incr i
    }
    if {$frameCount > 0} {
        molinfo $source set frame $initial
    }
    assert {[molinfo $target get numframes] == $frameCount}
    $from delete
    $to delete
    mol delete $target
}

# Check export, reload, active frame preservation, and rollback after a cell query fails.
proc run_export_check {stage} {
    set moving [make_molecule {Trajectory fixture} 3]
    set static [make_molecule {Structure only} 0]
    set snapshot [::portable_snapshot::capture_current]
    set molecules [dict get $snapshot molecules]
    assert {[dict size $molecules] == 2}
    set frame [molinfo $moving get frame]
    set selections [atomselect list]
    set manifest [::portable_snapshot::export_molecules $stage $molecules]
    assert {[molinfo $moving get frame] == $frame}
    assert {[molinfo $static get frame] == -1}
    assert {[atomselect list] eq $selections}
    assert {![dict exists $manifest m0 sourceMolid]}
    set cells [read_record [file join $stage [dict get $manifest m0 cells]]]
    compare_numbers [split $cells \n] {{10 11 12 90 90 90} {11.5 12.25 13.125 80 85 95} {0 0 0 90 90 90}}
    set failed [catch {::portable_snapshot::export_molecules $stage $molecules} reason options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DESTINATION}}
    check_reload $stage $moving [dict get $manifest m0]
    check_reload $stage $static [dict get $manifest m1]
    file delete -force -- [file join $stage molecules]

    rename ::molinfo ::fixture_molinfo
    # Fail a cell query once the exporter has changed the active frame.
    proc ::molinfo {args} {
        if {[lrange $args 1 end] eq {get {a b c alpha beta gamma}}} {
            error "forced cell query failure"
        }
        tailcall ::fixture_molinfo {*}$args
    }
    try {
        set failed [catch {::portable_snapshot::export_molecules $stage $molecules} reason]
        assert {$failed && $reason eq "forced cell query failure"}
    } finally {
        rename ::molinfo {}
        rename ::fixture_molinfo ::molinfo
    }
    assert {![file exists [file join $stage molecules]]}
    assert {[molinfo $moving get frame] == $frame}
    assert {[atomselect list] eq $selections}
}

if {[catch {
    set temp [file tempfile stage]
    close $temp
    file delete -- $stage
    file mkdir $stage
    try {
        run_export_check $stage
    } finally {
        file delete -force -- $stage
    }
} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: molecular export and reload}
quit

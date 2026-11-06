# Set VMD_TEST_TOPOLOGY to a .prmtop, .parm7, or .tpr fixture path.
# Run in fresh VMD text mode from the repository root with -e tests/restore-topology.tcl.
source portable_save.tcl

# Raise an error when the caller's condition is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Stage a topology-backed fixture, remove its input copy, and compare restored data.
proc check_topology {temp input} {
    set extension [string tolower [file extension $input]]
    set type [expr {$extension eq ".tpr" ? "tpr" : "parm7"}]
    set original [file join $temp original$extension]
    file copy -- $input $original
    set source [mol new $original type $type waitfor all]
    set atomCount [molinfo $source get numatoms]
    assert {$atomCount > 0}
    animate dup $source
    set frame [expr {[molinfo $source get numframes] - 1}]
    molinfo $source set frame $frame
    molinfo $source set {a b c alpha beta gamma} {35 36 37 80 85 95}
    set first [atomselect $source {index 0} frame $frame]
    $first set {x y z user user2 user3 user4} {{8.25 -4 12.5 1 2 3 4}}
    $first delete
    set all [atomselect $source all]
    set identifiers [$all get {name resname resid segname}]
    set bonds [$all getbonds]
    $all delete
    if {[molinfo $source get numreps] == 0} {
        mol addrep $source
    }
    set snapshot [::portable_snapshot::capture_current]
    set stage [file join $temp stage]
    file mkdir $stage
    ::portable_snapshot::stage_current $stage $snapshot [dict create m0 $original]
    mol delete $source
    file delete -- $original
    set moved [file join $temp {Moved bundle}]
    file rename -- $stage $moved
    set result [source [file join $moved restore.tcl]]
    set imported [dict get $result molecules m0]
    assert {$imported != $source}
    assert {[file tail [lindex [molinfo $imported get filename] 0 0]] eq "structure.$type"}
    assert {[molinfo $imported get numframes] == $frame + 1}
    assert {[molinfo $imported get frame] == $frame}
    assert {[molinfo $imported get gamma] == 95}
    set all [atomselect $imported all]
    assert {[$all get {name resname resid segname}] eq $identifiers}
    assert {[$all getbonds] eq $bonds}
    assert {[lindex [$all get {x y z user user2 user3 user4}] 0] eq {8.25 -4.0 12.5 1.0 2.0 3.0 4.0}}
    $all delete

    set before [molinfo list]
    file delete -- [file join $moved molecules m0 structure.$type]
    set failed [catch {source [file join $moved restore.tcl]} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $before}

    if {[list {mol file reader} tpr] ni [plugin list {mol file reader}]} {
        # Exercise reader preflight with an existing file. It must fail before opening it.
        file copy -- $input [file join $moved molecules m0 structure.tpr]
        set manifestPath [file join $moved manifest.tcldata]
        set manifest [::portable_restore::read_data $manifestPath]
        dict set manifest molecules m0 topology {type tpr file molecules/m0/structure.tpr}
        set channel [open $manifestPath w]
        puts $channel $manifest
        close $channel
        set failed [catch {source [file join $moved restore.tcl]} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
        assert {[string match {*tpr topology reader*} $message]}
        assert {[molinfo list] eq $before}
    }
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        check_topology $temp $::env(VMD_TEST_TOPOLOGY)
    } finally {
        file delete -force -- $temp
    }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: relocated topology restore}
quit

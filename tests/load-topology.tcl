# Optionally set VMD_TEST_TOPOLOGY to a .prmtop, .parm7, or .tpr fixture path.
# For a custom topology without frames, set VMD_TEST_COORDINATES to matching coordinates.
# Run in fresh VMD text mode from the repository root with -e tests/load-topology.tcl.
source portable_save.tcl

# Raise an error when the caller's condition is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Stage a topology-backed fixture, remove its input copy, and compare loaded data.
# Custom inputs must have frames or matching coordinates in VMD_TEST_COORDINATES.
proc check_topology {temp input} {
    set extension [string tolower [file extension $input]]
    set type [expr {$extension eq ".tpr" ? "tpr" : "parm7"}]
    set original [file join $temp original$extension]
    file copy -- $input $original
    set source [mol new $original type $type waitfor all]
    set atomCount [molinfo $source get numatoms]
    assert {$atomCount > 0}
    if {[info exists ::env(VMD_TEST_COORDINATES)]} {
        mol addfile $::env(VMD_TEST_COORDINATES) waitfor all molid $source
    } elseif {$input eq [file join tests fixtures three-atom.parm7]} {
        mol addfile [file join tests fixtures three-atom.dcd] type dcd last 0 waitfor all molid $source
    }
    assert {[molinfo $source get numframes] > 0}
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
    set stage [file join $temp stage]
    portable_save $stage -all
    assert {[file exists $stage/molecules/m0/structure.$type]}
    foreach args [list {-autotopology off} [list -topology [dict create $source none]]] {
        portable_save $temp/plain -overwrite on {*}$args
        assert {![file exists $temp/plain/molecules/m0/structure.$type]}
    }
    portable_save $stage -overwrite on -all -topology [dict create $source $original]
    mol delete $source
    # VMD can load a topology by explicit type even when its filename has no known extension.
    set renamed [file join $temp renamed.data]
    file copy -- $original $renamed
    set renamedMol [mol new $renamed type $type waitfor all]
    if {![molinfo $renamedMol get numreps]} {mol addrep $renamedMol}
    try {
        assert {[::portable_snapshot::topologies $renamedMol [list $type]] eq ""}
        portable_save $temp/renamed-bundle
        set saved [::portable_format::read_manifest $temp/renamed-bundle]
        assert {![dict exists $saved molecules m0 topology]}
    } finally {mol delete $renamedMol}
    file delete -- $original
    set moved [file join $temp {Moved bundle}]
    file rename -- $stage $moved
    set portable_load_result dict
    set result [source $moved/load.tcl]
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
    set failed [catch {source $moved/load.tcl} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $before}

    if {[list {mol file reader} tpr] ni [plugin list {mol file reader}]} {
        # Exercise reader preflight with an existing file. It must fail before opening it.
        file copy -- $input [file join $moved molecules m0 structure.tpr]
        set manifestPath [file join $moved manifest.tcldata]
        set manifest [::portable_load::read_data $manifestPath]
        dict set manifest molecules m0 topology {type tpr file molecules/m0/structure.tpr}
        set channel [open $manifestPath w]
        puts $channel $manifest
        close $channel
        set failed [catch {source $moved/load.tcl} message options]
        assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
        assert {[string match {*tpr topology reader*} $message]}
        assert {[molinfo list] eq $before}
    }
    mol delete $imported
}

# Skip automatic PSF inclusion after a live atom edit, while validating explicit PSFs.
proc check_edited_psf {temp} {
    set psf [file normalize tests/fixtures/three-atom.psf]
    set molid [mol new $psf type psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd type dcd waitfor all molid $molid
    set selection [atomselect $molid {index 0}]
    try {
        $selection set name Edited
        set result [portable_save $temp/edited -result dict]
        set manifest [::portable_format::read_manifest $temp/edited]
        assert {![dict exists $manifest molecules m0 topology]}
        assert {[string match {*Skipped automatic PSF*} [dict get $result diagnostics]]}
        assert {[catch {portable_save $temp/edited-explicit -psf [dict create $molid $psf]} why]}
        assert {[string match {*does not match captured atom order*} $why]}
    } finally {
        $selection delete
        mol delete $molid
    }
}

if {[catch {
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        set topology [file join tests fixtures three-atom.parm7]
        if {[info exists ::env(VMD_TEST_TOPOLOGY)]} {
            set topology $::env(VMD_TEST_TOPOLOGY)
        }
        check_topology $temp $topology
        check_edited_psf $temp
    } finally {
        file delete -force -- $temp
    }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: relocated topology load}
quit

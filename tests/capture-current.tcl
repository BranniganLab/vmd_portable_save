# Run from the repository root with -dispdev text -startup /dev/null -e tests/capture-current.tcl.
source portable_save.tcl

# Evaluate a condition in the caller’s scope and raise an error if it is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Create a named two-atom molecule with three frames and one rep. Return its VMD ID.
proc fixture_molecule {name} {
    set molid [mol new atoms 2]
    mol rename $molid $name
    mol addfile [file join tests fixtures two-atom.xyz] type xyz waitfor all molid $molid
    mol addrep $molid
    return $molid
}

# Return queried scene state for comparison before and after capture.
proc live_state {molid} {
    return [list [molinfo list] [molinfo top] [molinfo $molid get {
        frame rotate_matrix center_matrix scale_matrix global_matrix fixed active displayed
        numreps {selection 0} {rep 1}
    }] [mol showrep $molid 1] [mol showperiodic $molid 0] \
        [mol clipplane status 0 0 $molid] [display get projection] \
        [colorinfo category Display Background] [material settings Opaque]]
}

# Check volume and orbital omissions through public save and load commands.
proc verify_dependency_omissions {temp molid} {
    set dx $temp/grid.dx
    set channel [open $dx w]
    puts $channel {object 1 class gridpositions counts 2 2 2
origin 0 0 0
delta 1 0 0
delta 0 1 0
delta 0 0 1
object 2 class gridconnections counts 2 2 2
object 3 class array type double rank 0 items 8 data follows
0 1 2
3 4 5
6 7
attribute "dep" string "positions"
object "grid" class field
component "positions" value 1
component "connections" value 2
component "data" value 3}
    close $channel
    set volume [mol new $dx type dx waitfor all]
    assert {[molinfo $volume get numvolumedata] == 1}
    if {[molinfo $volume get numreps] == 0} {
        mol addrep $volume
    }
    mol modstyle 0 $volume Isosurface
    mol modstyle 1 $molid Isosurface
    mol addrep $molid
    mol modstyle 2 $molid Orbital
    set before [live_state $molid]

    set result [portable_save $temp/config -result dict]
    set omissions {}
    foreach diagnostic [dict get $result diagnostics] {
        dict lappend omissions [dict get $diagnostic code] [dict get $diagnostic subject]
    }
    assert {[dict get $omissions VOLUME] eq [list $volume]}
    assert {[dict get $omissions REP_DEPENDENCY] eq [list \
        "current molecule $molid representation 1" "current molecule $molid representation 2" \
        "current molecule $volume representation 0"]}
    set message [portable_save $temp/message]
    assert {[string match "*Warning: Volumetric data on molecule $volume*" $message]}
    assert {[string match "*Warning: Volumetric or orbital representation 2*" $message]}
    assert {[live_state $molid] eq $before}

    set loaded [portable_load $temp/config -result dict]
    set restored [dict get $loaded molecules m0]
    assert {[molinfo $restored get numvolumedata] == 0}
    assert {[molinfo $restored get numreps] == 1}
    assert {[molinfo $restored get {{rep 0}}] eq [molinfo $molid get {{rep 0}}]}
    label delete Atoms 1
    dict for {id imported} [dict get $loaded molecules] {
        mol delete $imported
    }
}

# Verify remapped labels, label-only molecules, and preservation of existing labels.
proc verify_label_round_trip {temp visible disabled} {
    label textformat Atoms 0 {atom {%a}}
    label textoffset Atoms 0 {0.25 -0.5}
    label hide Atoms 0
    label add Bonds $visible/0 $disabled/1
    label textoffset Bonds 0 {0.5 0.25}
    label add Angles $visible/0 $visible/1 $disabled/0
    label add Dihedrals $visible/0 $visible/1 $disabled/1 $disabled/0
    label addspring $visible 0 1 1

    foreach category {Atoms Bonds Angles Dihedrals} {
        set original($category) [lindex [label list $category] 0]
        set count($category) [llength [label list $category]]
    }
    set springCount [llength [label list Springs]]
    set saved [portable_save $temp/labels -result dict]
    assert {[lsearch -exact [lmap entry [dict get $saved diagnostics] {dict get $entry subject}] Springs] >= 0}
    set loaded [portable_load $temp/labels -result dict]
    set mapping {}
    dict for {id molid} [dict get $loaded molecules] {
        dict set mapping [lindex [molinfo $molid get name] 0] $molid
    }
    set importedVisible [dict get $mapping {Visible molecule}]
    set importedDisabled [dict get $mapping {Disabled reps}]
    assert {![mol showrep $importedDisabled 0]}
    foreach category {Atoms Bonds Angles Dihedrals} {
        set labels [label list $category]
        assert {[llength $labels] == $count($category) * 2}
        assert {[lindex $labels 0] eq $original($category)}
        set refs [lmap ref [lrange $original($category) 0 end-2] {
            lassign $ref molid atom
            list [expr {$molid == $visible ? $importedVisible : $importedDisabled}] $atom
        }]
        set restored [lindex $labels $count($category)]
        set restoredRefs [lrange $restored 0 end-2]
        assert {$restoredRefs eq $refs || $restoredRefs eq [lreverse $refs]}
        assert {[lindex $restored end] eq [lindex $original($category) end]}
        assert {[label textoffset $category $count($category)] eq [label textoffset $category 0]}
    }
    assert {[label textformat Atoms $count(Atoms)] eq {atom {%a}}}
    assert {[llength [label list Springs]] == $springCount}
    portable_view show current
    assert {[llength [label list Atoms]] == 2 * $count(Atoms)}

    set path $temp/labels/shared.tcldata
    set shared [::portable_load::read_data $path]
    set records [dict get $shared labels]
    set record [lindex $records 0]
    dict set record atoms {{m0 999}}
    lset records 0 $record
    dict set shared labels $records
    set channel [open $path w]
    puts $channel $shared
    close $channel
    set before [molinfo list]
    set failed [catch {portable_load $temp/labels} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $before}
}

# Round-trip graphics styling, text, visibility, and transforms into an occupied session.
proc verify_graphics_round_trip {temp atomMolid} {
    set drawn [mol new]
    mol rename $drawn {Graphics only}
    mol off $drawn
    molinfo $drawn set global_matrix {{{1 0 0 4} {0 1 0 5} {0 0 1 6} {0 0 0 1}}}
    graphics $drawn color red
    graphics $drawn material Transparent
    graphics $drawn materials off
    graphics $drawn line {1 2 3} {2 3 4} style dashed width 2
    set text "unmatched\} \$literal \[literal\]"
    graphics $drawn text {0 1 2} $text size 2 thickness 3
    graphics $drawn materials on
    graphics $drawn cone {0 0 0} {1 1 2} radius 0.5 radius2 0.2 resolution 8
    graphics $drawn cylinder {0 0 0} {2 1 2} radius 0.5 resolution 8 filled 1
    graphics $drawn triangle {0 0 0} {1 0 0} {0 1 0}
    graphics $drawn trinorm {0 0 0} {1 0 0} {0 1 0} {0 0 1} {0 0 1} {0 0 1}
    graphics $drawn tricolor {0 0 0} {1 0 0} {0 1 0} {0 0 1} {0 0 1} {0 0 1} 1 2 3
    graphics $drawn pickpoint {1 2 3}
    graphics $atomMolid point {1 2 3}

    set saved [portable_save $temp/graphics -validate on -result dict]
    assert {"GRAPHICS" ni [lmap entry [dict get $saved diagnostics] {dict get $entry code}]}
    set result [portable_load $temp/graphics -result dict]
    set mapping {}
    dict for {id molid} [dict get $result molecules] {
        dict set mapping [lindex [molinfo $molid get name] 0] $molid
    }
    set imported [dict get $mapping {Graphics only}]
    set importedAtoms [dict get $mapping {Visible molecule}]
    assert {$imported != $drawn}
    assert {[molinfo $imported get {numatoms numframes displayed}] eq {0 0 0}}
    assert {[molinfo $imported get global_matrix] eq [molinfo $drawn get global_matrix]}
    set expected [lmap item [graphics $drawn list] {graphics $drawn info $item}]
    assert {[lmap item [graphics $imported list] {graphics $imported info $item}] eq $expected}
    assert {[graphics $atomMolid list] eq {0} && [graphics $importedAtoms list] eq {0}}
    assert {[graphics $atomMolid info 0] eq [graphics $importedAtoms info 0]}

    set path $temp/graphics/shared.tcldata
    set shared [::portable_load::read_data $path]
    set id [lindex [dict keys [dict get $shared graphics]] end]
    set commands [dict get $shared graphics $id]
    lappend commands {delete all}
    dict set shared graphics $id $commands
    set channel [open $path w]
    puts $channel $shared
    close $channel
    set before [molinfo list]
    set failed [catch {portable_load $temp/graphics} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[molinfo list] eq $before}
    assert {[lmap item [graphics $drawn list] {graphics $drawn info $item}] eq $expected}

    foreach molid [molinfo list] {
        if {$molid != $drawn} {
            mol delete $molid
        }
    }
    portable_save $temp/graphics-only -validate on
    assert {![file exists $temp/graphics-only/molecules]}
    set result [portable_load $temp/graphics-only -result dict]
    set imported [dict get $result molecules m0]
    assert {[lmap item [graphics $imported list] {graphics $imported info $item}] eq $expected}
}

# Populate a fresh VMD session and check capture results and scene preservation.
# Raise an error on any failed assertion.
proc run_capture_check {} {
    set empty [::portable_snapshot::capture_current_configuration]
    assert {[dict size [dict get $empty molecules]] == 0}

    set visible [fixture_molecule {Visible molecule}]
    set hidden [fixture_molecule {Hidden molecule}]
    set disabled [fixture_molecule {Disabled reps}]
    set second [fixture_molecule {Second visible molecule}]
    mol off $hidden
    mol showrep $disabled 0 off
    mol addrep $visible
    mol showrep $visible 1 off
    mol modselect 0 $visible {index < 0}
    mol showperiodic $visible 0 xX
    mol numperiodic $visible 0 2
    mol selupdate 0 $visible on
    mol clipplane center 0 0 $visible {1 2 3}
    mol clipplane status 0 0 $visible 1
    molinfo $visible set frame 1
    molinfo $visible set global_matrix {{{1 0 0 2} {0 1 0 3} {0 0 1 4} {0 0 0 1}}}
    mol fix $visible
    display projection Orthographic
    color Display Background white
    material change opacity Opaque 0.75
    light 0 off
    atomselect macro snapshot_fixture {index < 0}
    label add Atoms $visible/0

    # Keep a sentinel catalog and trap accidental ViewMaster commands.
    namespace eval ::ViewMaster {
        variable viewlist {5}
        variable states
        set states(5,note) fixture
        variable autosave 1
        # Fail the check if capture invokes ViewMaster autosave.
        proc save_session {} {error "ViewMaster autosave called"}
        # Fail the check if capture invokes the ViewMaster save command.
        proc do_save {args} {error "ViewMaster save called"}
    }
    # Fail the check if capture invokes VMD’s built-in state saver.
    proc ::save_state {args} {error "VMD built-in state saver called"}

    set before [live_state $visible]
    set snapshot [::portable_snapshot::capture_current_configuration]
    set molecules [dict get $snapshot molecules]
    assert {[dict keys $molecules] eq {m0 m1}}
    assert {[dict get $molecules m0 sourceMolid] == $visible}
    assert {[dict get $molecules m1 sourceMolid] == $second}
    assert {[dict get $molecules m0 frameCount] == 3}
    set state [dict get $snapshot view molecules m0]
    assert {[dict get $state frame] == 1 && [dict get $state fixed] == 1}
    assert {[dict get $state transforms] eq [molinfo $visible get {
        rotate_matrix center_matrix scale_matrix global_matrix
    }]}
    set reps [dict get $state reps]
    assert {[llength $reps] == 2 && ![dict get [lindex $reps 1] enabled]}
    set rep [lindex $reps 0]
    assert {[dict get $rep selection] eq {index < 0}}
    assert {[dict get $rep periodicDirections] eq "xX"}
    assert {[dict get $rep periodicImages] == 2 && [dict get $rep selectionUpdate] == 1}
    assert {[dict get $rep clipPlanes 0 status] == 1}
    assert {[dict get [lindex $reps 1] clipPlanes 0 status] == 0}
    set diagnostics [dict get $snapshot diagnostics]
    assert {![llength $diagnostics]}
    assert {[dict get $snapshot view colors assignments Display Background] eq "white"}
    assert {[dict get $snapshot shared display projection] eq "Orthographic"}
    assert {[dict get $snapshot shared display lights 0 enabled] eq "off"}
    assert {[dict get $snapshot shared materials Opaque opacity] == 0.75}
    assert {[dict get $snapshot shared selectionMacros snapshot_fixture] eq {index < 0}}
    assert {[live_state $visible] eq $before}

    # Force a late read failure and verify the original state again.
    rename ::display ::fixture_display
    # Inject a display query error to exercise the capture failure path.
    proc ::display {args} {error "forced display query failure"}
    try {
        set failed [catch {::portable_snapshot::capture_current_configuration} reason]
        assert {$failed && $reason eq "forced display query failure"}
    } finally {
        rename ::display {}
        rename ::fixture_display ::display
    }
    assert {[live_state $visible] eq $before}
    set channel [file tempfile temp]
    close $channel
    file delete -- $temp
    file mkdir $temp
    try {
        verify_dependency_omissions $temp $visible
        verify_label_round_trip $temp $visible $disabled
        label delete Atoms all
        label delete Bonds all
        label delete Angles all
        label delete Dihedrals all
        label delete Springs all
        mol delete all
        set atoms [fixture_molecule {Visible molecule}]
        verify_graphics_round_trip $temp $atoms
    } finally {
        file delete -force -- $temp
    }
    assert {$::ViewMaster::viewlist eq {5} && $::ViewMaster::states(5,note) eq "fixture"}
}

if {[catch {run_capture_check} reason options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: current scene capture}
quit

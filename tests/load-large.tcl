# Run the opt-in load-large check through diagnostics/run-tests.py.
source portable_save.tcl

# Raise an error when the caller's condition is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Print and flush a boundary so a timeout or crash leaves the last operation.
proc large_step {message} {
    puts "STEP: $message"
    flush stdout
}

# Save, relocate, and reload the generated DCD after deleting its source molecule.
# Check file sizes, frame order, edited coordinates, user channels, and cells.
proc check_large_roundtrip {root atoms frames minimum} {
    set dcd [file join $root large.dcd]
    set bytes [file size $dcd]
    assert {$bytes > $minimum}
    large_step "Read $bytes bytes from DCD ($atoms atoms, $frames frames)"
    set molid [mol new atoms $atoms]
    mol addfile $dcd type dcd waitfor all autobonds off filebonds off molid $molid
    assert {[molinfo $molid get {numatoms numframes}] eq [list $atoms $frames]}
    mol addrep $molid
    set middle [expr {$frames / 2}]
    set last [expr {$frames - 1}]
    set cellFields {a b c alpha beta gamma}
    set userFields {user user2 user3 user4}
    set cell {31 32 33 80 85 95}
    set users {1.25 -2.5 3.75 -4.125}
    set sel [atomselect $molid {index 0} frame $middle]
    $sel set x -12.25
    $sel set $userFields [list $users]
    $sel delete
    molinfo $molid set frame $middle
    molinfo $molid set $cellFields $cell

    set saved [file join $root configuration]
    large_step {Save and validate the full configuration}
    portable_save $saved
    assert {[molinfo $molid get frame] == $middle}
    set manifest [::portable_load::read_data [file join $saved manifest.tcldata]]
    set entry [dict get $manifest molecules m0]
    assert {[dict get $manifest version] == 2}
    assert {[dict get $entry trajectory format] eq "dcd"}
    set bytes [file size [file join $saved [dict get $entry trajectory file]]]
    large_step "Exported DCD contains $bytes bytes"
    assert {$bytes > $minimum}
    assert {[file size [file join $saved [dict get $entry channels]]] == 16 * $atoms * $frames}

    large_step {Delete the original molecule and remove the source DCD}
    mol delete $molid
    assert {[molinfo list] eq {}}
    file delete -- $dcd
    set moved [file join $root {Relocated configuration}]
    file rename -- $saved $moved

    large_step {Load the relocated full configuration}
    set result [portable_load $moved -result dict]
    set loaded [dict get $result molecules m0]
    assert {[molinfo $loaded get {numatoms numframes frame}] eq [list $atoms $frames $middle]}
    set sel [atomselect $loaded {index 0}]
    try {
        foreach frame [list 0 $middle $last] expected [list 0 -12.25 [expr {$last / 8.0}]] {
            $sel frame $frame
            assert {[$sel get x] == $expected}
        }
        $sel frame $middle
        foreach actual [lindex [$sel get $userFields] 0] expected $users {
            assert {$actual == $expected}
        }
        foreach actual [molinfo $loaded get $cellFields] expected $cell {
            assert {$actual == $expected}
        }
        molinfo $loaded set frame 0
        foreach actual [molinfo $loaded get $cellFields] expected {0 0 0 90 90 90} {
            assert {$actual == $expected}
        }
    } finally {
        $sel delete
    }
    large_step {Delete the loaded molecule}
    mol delete $loaded
    assert {[molinfo list] eq {}}
}

if {[catch {
    check_large_roundtrip $::env(PORTABLE_PROBE_ROOT) $::env(PORTABLE_LARGE_ATOMS) \
        $::env(PORTABLE_LARGE_FRAMES) $::env(PORTABLE_LARGE_MINIMUM)
} message options]} {
    puts stderr "FAIL: $message"
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: large relocated DCD round trip}
flush stdout
quit

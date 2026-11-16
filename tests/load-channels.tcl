# Run from the repository root in VMD text mode with -e tests/load-channels.tcl.
source portable_save.tcl

# Fail the check if the condition in the caller's scope is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Assertion failed: $condition"
    }
}

# Build expected channel rows for a frame. The protein occupies the first
# hundred atoms, with the remaining atoms representing solvent.
proc channel_rows {case frame atoms} {
    set count 0
    if {$case eq "dense" || ($case eq "mixed" && $frame == 2)} {
        set count $atoms
    } elseif {$case eq "protein-solvent" || ($case eq "mixed" && $frame == 1)} {
        set count 100
    }
    return [concat [lrepeat $count {1.25 -2.5 3.75 -4.125}] \
        [lrepeat [expr {$atoms - $count}] {0.0 0.0 0.0 0.0}]]
}

# Convert a copy of a saved configuration into a version 2 fixture with
# independently generated dense records and the original trajectory.
proc make_dense_fixture {compact legacy case atoms frames} {
    file copy -- $compact $legacy
    set manifestPath [file join $legacy manifest.tcldata]
    set manifest [::portable_load::read_data $manifestPath]
    dict set manifest version 2
    dict unset manifest molecules m0 channelsEncoding
    dict set manifest molecules m0 channels molecules/m0/channels.bin
    set channel [open [file join $legacy molecules m0 channels.bin] wb]
    try {
        for {set frame 0} {$frame < $frames} {incr frame} {
            puts -nonewline $channel [binary format r* [concat {*}[channel_rows $case $frame $atoms]]]
        }
    } finally {
        close $channel
    }
    set channel [open $manifestPath w]
    try {
        puts $channel $manifest
    } finally {
        close $channel
    }
}

# Load a configuration through the public command, verify every channel and
# cell, and time its trajectory reader and auxiliary restoration separately.
proc check_channel_load {path case atoms frames} {
    set loaded [portable_load $path -result dict]
    set molid [dict get $loaded molecules m0]
    set selection [atomselect $molid all]
    try {
        for {set frame 0} {$frame < $frames} {incr frame} {
            $selection frame $frame
            assert {[$selection get {user user2 user3 user4}] eq [channel_rows $case $frame $atoms]}
            molinfo $molid set frame $frame
            assert {[molinfo $molid get a] == 20 + $frame}
        }
    } finally {
        $selection delete
        mol delete $molid
    }
    set data [dict get [::portable_load::preflight $path] molecules m0]
    set bytes 0
    if {[dict exists $data channels]} {
        set bytes [file size [dict get $data channels]]
    }
    set trajectoryTotal 0
    set auxiliaryTotal 0
    # Use a fresh molecule on each iteration so first assignments include
    # VMD's user-channel allocation cost.
    for {set iteration 0} {$iteration < 5} {incr iteration} {
        set molid [mol new atoms $atoms]
        incr trajectoryTotal [lindex [time {::portable_load::load_trajectory $molid m0 $data}] 0]
        set selection [atomselect $molid all]
        incr auxiliaryTotal [lindex [time {::portable_load::restore_auxiliary $molid $selection $data}] 0]
        $selection delete
        mol delete $molid
    }
    return [list $bytes [expr {$trajectoryTotal / 5000.0}] [expr {$auxiliaryTotal / 5000.0}]]
}

# Save and reload four representative channel patterns through both formats.
proc check_channel_formats {root} {
    set atoms 10000
    set frames 3
    foreach case {zero protein-solvent mixed dense} {
        set molid [mol new atoms $atoms]
        for {set frame 0} {$frame < $frames} {incr frame} {
            animate dup $molid
        }
        assert {[molinfo $molid get numframes] == $frames}
        mol addrep $molid
        set selection [atomselect $molid all]
        for {set frame 0} {$frame < $frames} {incr frame} {
            $selection frame $frame
            $selection set {user user2 user3 user4} [channel_rows $case $frame $atoms]
            molinfo $molid set frame $frame
            molinfo $molid set {a b c alpha beta gamma} [list [expr {20 + $frame}] 21 22 90 90 90]
        }
        $selection delete
        set compact [file join $root $case]
        set selections [lsort [atomselect list]]
        portable_save $compact -all
        assert {[lsort [atomselect list]] eq $selections}
        mol delete $molid
        set legacy [file join $root $case-v2]
        make_dense_fixture $compact $legacy $case $atoms $frames
        foreach path [list $compact $legacy] version {3 2} {
            lassign [check_channel_load $path $case $atoms $frames] bytes trajectory auxiliary
            if {$version == 3} {
                set expected [dict get [dict create zero 0 protein-solvent 9615 mixed 163207 dense 480003] $case]
                assert {$bytes == $expected}
            } else {
                assert {$bytes == 16 * $atoms * $frames}
            }
            puts [format "%s v%d  %d bytes  trajectory %.2f ms  channels and cells %.2f ms" \
                $case $version $bytes $trajectory $auxiliary]
        }
    }
}

# Preserve tiny nonzero values and reject infinities through the native zero check.
# Ensure failed saves release selections and restore the original displayed frame.
proc check_invalid_channels {root} {
    set molid [mol new atoms 3]
    animate dup $molid
    animate dup $molid
    mol addrep $molid
    set selection [atomselect $molid all frame 0]
    try {
        molinfo $molid set frame 1
        foreach field {user user2 user3 user4} {
            foreach value {Inf -Inf} {
                $selection set $field [lrepeat 3 $value]
                set selections [lsort [atomselect list]]
                set failed [catch {portable_save [file join $root invalid] -all} message options]
                assert {$failed}
                assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
                assert {[string match {*Non-finite*} $message]}
                assert {[lsort [atomselect list]] eq $selections}
                assert {[molinfo $molid get frame] == 1}
                $selection set $field {0 0 0}
            }
            $selection set $field {0 1e-30 0}
            set path [file join $root tiny-$field]
            set selections [lsort [atomselect list]]
            portable_save $path -all
            set manifest [::portable_load::read_data [file join $path manifest.tcldata]]
            assert {[dict get $manifest molecules m0 channelsEncoding] eq "framed-v1"}
            assert {[lsort [atomselect list]] eq $selections}
            $selection set $field {0 0 0}
        }
    } finally {
        $selection delete
        mol delete $molid
    }
}

if {[catch {
    set channel [file tempfile root]
    close $channel
    file delete -- $root
    file mkdir $root
    try {
        check_channel_formats $root
        check_invalid_channels $root
    } finally {
        file delete -force -- $root
    }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: version 2 and 3 user-channel restoration}
quit

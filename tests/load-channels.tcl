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
    set data [dict get [::portable_load::validate_configuration_records $path] molecules m0]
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
        incr auxiliaryTotal [lindex [time {::portable_load::restore_user_channels_and_cells $molid $selection $data}] 0]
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

# Reuse version 2 structure-only and dense records through the public save path.
proc check_legacy_reuse {root} {
    foreach frames {0 1} encoding {zero dense} {
        set current $root/reuse-current-$frames
        set legacy $root/reuse-v2-$frames
        set output $root/reuse-updated-$frames
        set molid [mol new atoms 3]
        if {$frames} {
            animate dup $molid
            molinfo $molid set {a b c alpha beta gamma} {20 21 22 90 90 90}
        }
        mol addrep $molid
        try {
            assert {[molinfo $molid get numframes] == $frames}
            portable_save $current -all
        } finally {mol delete $molid}
        make_dense_fixture $current $legacy dense 3 $frames
        set loaded [portable_load $legacy -result dict]
        set molid [dict get $loaded molecules m0]
        try {
            portable_save $output -from $legacy -reuse [list $molid]
            set manifest [::portable_format::read_manifest $output]
            set entry [dict get $manifest molecules m0]
            assert {[dict get $manifest version] == 4}
            assert {[dict get $entry frameCount] == $frames}
            assert {[dict get $entry channelsEncoding] eq $encoding}
            assert {[dict exists $entry channels] == $frames}
            assert {[file exists $output/molecules/m0/channels.bin] == $frames}
            assert {[file size $legacy/molecules/m0/channels.bin] == 48 * $frames}
        } finally {mol delete $molid}
        check_channel_load $output dense 3 $frames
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

# Check full-frame encoding against independently specified binary records.
# Exercise the sparse/dense boundary, sparse fallback with many selected atoms,
# signed/tiny values, and invalid data after dense encoding becomes inevitable.
proc check_full_frame_encoder {} {
    set zero [lrepeat 16 {0 -0.0 0.0 0}]
    assert {[::portable_snapshot::encode_user_channel_frame $zero check] eq [binary format c 0]}
    assert {[::portable_snapshot::encode_user_channel_frame {} check] eq [binary format c 0]}
    foreach count {31 32 64} {
        set flat [concat [lrepeat $count 1.25] [lrepeat [expr {64 - $count}] 0]]
        set rows {}
        foreach {a b c d} $flat { lappend rows [list $a $b $c $d] }
        if {$count == 31} {
            set indices {}
            for {set index 0} {$index < $count} {incr index} { lappend indices $index }
            set expected [binary format cii*r* 1 $count $indices [lrepeat $count 1.25]]
        } else {
            set expected [binary format cr* 2 $flat]
        }
        assert {[::portable_snapshot::encode_user_channel_frame $rows check] eq $expected}
    }
    set rows [concat [lrepeat 8 {0 -2.5 0 0}] [lrepeat 8 {0 0 0 0}]]
    set expected [binary format cii*r* 1 8 {1 5 9 13 17 21 25 29} [lrepeat 8 -2.5]]
    assert {[::portable_snapshot::encode_user_channel_frame $rows check] eq $expected}
    set rows [concat [lrepeat 15 {1.25 -2.5 3.75 -4.125}] {{0 -0.0 1e-30 -1e-30}}]
    assert {[::portable_snapshot::encode_user_channel_frame $rows check] eq [binary format cr* 2 [concat {*}$rows]]}
    foreach value {Inf -Inf NaN invalid {1 + 2} {}} {
        set rows [concat [lrepeat 15 {1 2 3 4}] [list [list 1 2 3 $value]]]
        assert {[catch {::portable_snapshot::encode_user_channel_frame $rows check} message options]}
        assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
        assert {[string match {*Non-finite or invalid number*} $message]}
    }
    foreach rows {{{1 2 3} {4 5 6 7 8}} {{1 2 3 4} {5 6 7}}} {
        assert {[catch {::portable_snapshot::encode_user_channel_frame $rows check} message options]}
        assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
        assert {$message eq "Wrong record width in check."}
    }
}

# Reject calls to the Tcl validator while a valid frame takes the native path.
proc forbid_tcl_channel_validation {command operation} {
    error "Valid native frames must not run the Tcl validator."
}

# Reject per-row channel validation on a frame already validated natively.
# Other numeric checks, including periodic cells, remain allowed.
proc forbid_tcl_channel_row_validation {command operation} {
    if {[string match {*user channels*} [lindex $command 3]]} {
        error "Valid native frames must not run the Tcl row validator."
    }
}

# Force a partial query-pool allocation failure to verify all selections are released.
proc fail_native_counter_creation {command operation} {
    if {[lindex $command 2] eq "user2 != 0"} { error "Forced native counter allocation failure." }
}

# Compare integrated native export with generic encoding and loaded values.
# Cover high-occupancy sparse/dense decisions, strides, invalid data after the dense
# cutoff, no duplicate validation on valid frames, and partial-allocation cleanup.
proc check_native_frame_export {root} {
    set molid [mol new atoms 16]
    set all {}
    try {
        for {set frame 0} {$frame < 5} {incr frame} { animate dup $molid }
        mol addrep $molid
        set all [atomselect $molid all]
        set rowsByFrame [list \
            [lrepeat 16 {0 0 0 0}] \
            [lrepeat 16 {1.25 0 0 0}] \
            [lrepeat 16 {1.25 -2.5 0 0}] \
            [lrepeat 16 {1.25 -2.5 3.75 -4.125}] \
            [concat [lrepeat 15 {1 2 3 4}] {{1e-45 -1e-45 -0.0 3.4028234663852886e38}}]]
        set expected {}
        foreach rows $rowsByFrame frame {0 1 2 3 4} {
            $all frame $frame
            $all set {user user2 user3 user4} $rows
            lappend expected [$all get {user user2 user3 user4}]
        }
        molinfo $molid set frame 2
        set selections [lsort [atomselect list]]
        foreach name {full strided} args {{-all} {-beg 1 -end 4 -skip 2}} frames {{0 1 2 3 4} {1 2 3}} {
            set path [file join $root native-$name]
            trace add execution ::portable_snapshot::validate_user_channel_values enter forbid_tcl_channel_validation
            trace add execution ::portable_load::require_finite_numbers enter forbid_tcl_channel_row_validation
            try {
                portable_save $path {*}$args -timing on
            } finally {
                trace remove execution ::portable_snapshot::validate_user_channel_values enter forbid_tcl_channel_validation
                trace remove execution ::portable_load::require_finite_numbers enter forbid_tcl_channel_row_validation
            }
            assert {[lsort [atomselect list]] eq $selections}
            assert {[molinfo $molid get frame] == 2}
            set channel [open [file join $path molecules m0 channels.bin] rb]
            try { set bytes [read $channel] } finally { close $channel }
            set reference {}
            foreach frame $frames {
                append reference [::portable_snapshot::encode_user_channel_frame [lindex $expected $frame] check]
            }
            assert {$bytes eq $reference}
            set restored [portable_load $path -result dict]
            set loaded [dict get $restored molecules m0]
            set check [atomselect $loaded all]
            try {
                assert {[molinfo $loaded get numframes] == [llength $frames]}
                set index 0
                foreach original $frames {
                    $check frame $index
                    foreach row [$check get {user user2 user3 user4}] wanted [lindex $expected $original] {
                        foreach value $row reference $wanted { assert {$value == $reference} }
                    }
                    incr index
                }
            } finally {
                $check delete
                mol delete $loaded
            }
        }
        # First two channels already force dense encoding; user4 must still be checked.
        $all frame 4
        foreach value {Inf -Inf} {
            $all set user4 [concat [lrepeat 15 0] [list $value]]
            set failed [catch {portable_save [file join $root invalid-native] -all} message options]
            assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
            assert {[string match "*Non-finite or invalid number in molecule $molid user channels, frame 4: $value.*" $message]}
            assert {[lsort [atomselect list]] eq $selections}
            assert {[molinfo $molid get frame] == 2}
            assert {![file exists [file join $root invalid-native]]}
        }
        $all set user4 [lrepeat 16 4]
        trace add execution atomselect enter fail_native_counter_creation
        try {
            set failed [catch {portable_save [file join $root partial-native] -all} message]
        } finally {
            trace remove execution atomselect enter fail_native_counter_creation
        }
        assert {$failed && [string match {*Forced native counter allocation failure*} $message]}
        assert {[lsort [atomselect list]] eq $selections}
        assert {[molinfo $molid get frame] == 2}
        assert {![file exists [file join $root partial-native]]}
    } finally {
        if {$all ne ""} { $all delete }
        mol delete $molid
    }
}

# Compare optimized records byte-for-byte with the original full-frame encoder.
# Cover noncontiguous atoms, each channel, signed zeros, threshold boundaries,
# tiny values, and range/stride export; verify loaded rows and selection cleanup.
proc check_sparse_extraction {root} {
    set molid [mol new atoms 16]
    set all {}
    set subset {}
    try {
        for {set frame 0} {$frame < 5} {incr frame} { animate dup $molid }
        mol addrep $molid
        set all [atomselect $molid all]
        set subset [atomselect $molid {not (user == 0 and user2 == 0 and user3 == 0 and user4 == 0)}]
        set expected {}
        foreach frame {0 1 2 3 4} rows [list \
            [lrepeat 16 {0 0 0 0}] \
            [lreplace [lrepeat 16 {0 0 0 0}] 15 15 {0 -0.0 0 1e-30}] \
            [concat {{1 0 0 0} {0 -2 0 0} {0 0 3 0} {0 0 0 -4}} [lrepeat 12 {0 0 0 0}]] \
            [concat [lrepeat 5 {1 2 3 4}] [lrepeat 11 {0 0 0 0}]] \
            [lreplace [lreplace [lrepeat 16 {0 0 0 0}] 2 2 {0 -2 0 0}] 13 13 {3 0 -4 0}]] {
            $all frame $frame
            $all set {user user2 user3 user4} $rows
            set actual [$all get {user user2 user3 user4}]
            lappend expected $actual
            $subset frame $frame
            $subset update
            set full [::portable_snapshot::encode_user_channel_frame $actual check]
            set sparse [::portable_snapshot::encode_sparse_user_channel_frame $subset check]
            assert {$full eq $sparse}
        }
        molinfo $molid set frame 2
        set selections [lsort [atomselect list]]
        set path [file join $root subset-frames]
        portable_save $path -beg 1 -end 4 -skip 2
        assert {[lsort [atomselect list]] eq $selections}
        assert {[molinfo $molid get frame] == 2}
        set channel [open [file join $path molecules m0 channels.bin] rb]
        try { set bytes [read $channel] } finally { close $channel }
        set reference {}
        foreach frame {1 2 3} {
            append reference [::portable_snapshot::encode_user_channel_frame [lindex $expected $frame] check]
        }
        assert {$bytes eq $reference}
        set restored [portable_load $path -result dict]
        set loaded [dict get $restored molecules m0]
        set check [atomselect $loaded all]
        try {
            assert {[molinfo $loaded get numframes] == 3}
            foreach frame {0 1 2} original {1 2 3} {
                $check frame $frame
                foreach row [$check get {user user2 user3 user4}] reference [lindex $expected $original] {
                    foreach value $row wanted $reference { assert {$value == $wanted} }
                }
            }
        } finally {
            $check delete
            mol delete $loaded
        }
        # Force invalid data through the subset path, not the dense fallback.
        $all frame 0
        foreach value {Inf -Inf} {
            $all set user4 [concat [lrepeat 15 0] [list $value]]
            assert {[catch {portable_save [file join $root invalid-subset] -frame 0} message]}
            assert {[string match {*Non-finite*} $message]}
            assert {[lsort [atomselect list]] eq $selections}
            assert {[molinfo $molid get frame] == 2}
        }
    } finally {
        if {$subset ne ""} { $subset delete }
        if {$all ne ""} { $all delete }
        mol delete $molid
    }
}

if {[catch {
    set channel [file tempfile root]
    close $channel
    file delete -- $root
    file mkdir $root
    try {
        check_full_frame_encoder
        check_channel_formats $root
        check_legacy_reuse $root
        check_invalid_channels $root
        check_sparse_extraction $root
        check_native_frame_export $root
    } finally {
        file delete -force -- $root
    }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: version 2 and 3 user-channel restoration}
quit

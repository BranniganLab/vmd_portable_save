# Run from the repository root in VMD text mode with -e tests/load-validation.tcl.
source portable_save.tcl

# Fail when a condition in the caller's scope is false.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} { error "Assertion failed: $condition" }
}

# Write exact binary fixture bytes, closing the file even on failure.
proc write_channel_bytes {path bytes} {
    set output [open $path wb]
    try { puts -nonewline $output $bytes } finally { close $output }
}

# Count valid assignments and reject assignment of the deliberately corrupted frame.
proc guard_invalid_channel_assignment {command operation} {
    set selection [lindex $command 1]
    if {[$selection frame] == 2} { error "Invalid frame reached channel assignment." }
    incr ::load_validation_assignments
}

# Require a failed load to preserve its DATA diagnostic and clean all new objects.
# Keep a pre-existing molecule/selection intact, including its displayed frame.
proc require_channel_load_failure {directory pattern} {
    set before [molinfo list]
    set selections [lsort [atomselect list]]
    set states {}
    foreach molid $before { dict set states $molid [molinfo $molid get frame] }
    set failed [catch {portable_load $directory -result dict} message options]
    assert {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    assert {[string match $pattern $message]}
    assert {[molinfo list] eq $before}
    assert {[lsort [atomselect list]] eq $selections}
    dict for {molid frame} $states { assert {[molinfo $molid get frame] == $frame} }
}

# Build version 3 dense/sparse and version 2 dense configurations with three frames.
# Return paths and expected float32 rows; release the source molecule/selections.
proc channel_validation_fixtures {root} {
    set atoms 16
    set molid [mol new atoms $atoms]
    set selection {}
    try {
        for {set frame 0} {$frame < 3} {incr frame} { animate dup $molid }
        mol addrep $molid
        set selection [atomselect $molid all]
        set expected {}
        set paths {}
        foreach kind {dense sparse} {
            set frames {}
            for {set frame 0} {$frame < 3} {incr frame} {
                set row [list [expr {1.25 + $frame}] -2.5 1e-45 3.4028234663852886e38]
                set rows [expr {$kind eq "dense" ? [lrepeat $atoms $row] : [lreplace [lrepeat $atoms {0 0 0 0}] 15 15 $row]}]
                $selection frame $frame
                $selection set {user user2 user3 user4} $rows
                lappend frames [$selection get {user user2 user3 user4}]
            }
            molinfo $molid set frame 1
            set directory [file join $root v3-$kind]
            portable_save $directory -all
            dict set paths v3-$kind $directory
            dict set expected v3-$kind $frames
        }
        set legacy [file join $root v2-dense]
        file copy -- [dict get $paths v3-dense] $legacy
        set manifest [::portable_load::read_data [file join $legacy manifest.tcldata]]
        dict set manifest version 2
        dict unset manifest molecules m0 channelsEncoding
        set output [open [file join $legacy manifest.tcldata] w]
        try { puts $output $manifest } finally { close $output }
        set bytes {}
        foreach rows [dict get $expected v3-dense] { append bytes [binary format r* [concat {*}$rows]] }
        write_channel_bytes [file join $legacy molecules m0 channels.bin] $bytes
        dict set paths v2-dense $legacy
        dict set expected v2-dense [dict get $expected v3-dense]
        return [list $paths $expected]
    } finally {
        if {$selection ne ""} { $selection delete }
        mol delete $molid
    }
}

# Round-trip finite extremes and test corrupted floating payloads in all supported
# channel layouts. Invalid values at the end of the last frame must fail before
# that frame is assigned. Retain length, extra-record, and sparse-index rejection.
proc check_binary_channel_validation {root} {
    lassign [channel_validation_fixtures $root] paths expected
    set existing [mol new atoms 1]
    animate dup $existing
    set retained [atomselect $existing all]
    try {
        dict for {kind directory} $paths {
            set result [portable_load $directory -result dict]
            set loaded [dict get $result molecules m0]
            set selection [atomselect $loaded all]
            try {
                foreach frame {0 1 2} rows [dict get $expected $kind] {
                    $selection frame $frame
                    foreach row [$selection get {user user2 user3 user4}] reference $rows {
                        foreach value $row wanted $reference { assert {$value == $wanted} }
                    }
                }
            } finally { $selection delete; mol delete $loaded }
            set path [file join $directory molecules m0 channels.bin]
            set input [open $path rb]
            try { set original [read $input] } finally { close $input }
            try {
                foreach bits {0000807f 000080ff 0000c07f 0000c0ff} {
                    set bytes [string replace $original end-3 end [binary format H* $bits]]
                    write_channel_bytes $path $bytes
                    set ::load_validation_assignments 0
                    trace add execution ::portable_load::set_user_channels_from_flat_values enter guard_invalid_channel_assignment
                    try {
                        require_channel_load_failure $directory {*Non-finite or invalid number*user channels, frame 2:*}
                        assert {$::load_validation_assignments == 2}
                    } finally {
                        trace remove execution ::portable_load::set_user_channels_from_flat_values enter guard_invalid_channel_assignment
                    }
                }
                write_channel_bytes $path [string range $original 0 end-1]
                require_channel_load_failure $directory {*binary record*}
                write_channel_bytes $path "$original\x00"
                require_channel_load_failure $directory {*binary record*}
                if {$kind eq "v3-sparse"} {
                    # Each record starts with tag, uint32 count, then sorted uint32 indices.
                    foreach offset {5 9} value {64 60} {
                        set bytes [string replace $original $offset [expr {$offset + 3}] [binary format i $value]]
                        write_channel_bytes $path $bytes
                        require_channel_load_failure $directory {*Invalid sparse user-channel entry*}
                    }
                    write_channel_bytes $path [string replace $original 1 4 [binary format i 0]]
                    require_channel_load_failure $directory {*Invalid sparse user-channel count*}
                    write_channel_bytes $path [string replace $original end-3 end [binary format H* 00000000]]
                    require_channel_load_failure $directory {*Invalid sparse user-channel entry*}
                }
            } finally { write_channel_bytes $path $original }
        }
        assert {[catch {::portable_load::require_finite_channel_values {1 2} 3 check} message options]}
        assert {$message eq "Wrong record width in check."}
        assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    } finally {
        unset -nocomplain ::load_validation_assignments
        $retained delete
        mol delete $existing
    }
}

if {[catch {
    set output [file tempfile root]
    close $output
    file delete -- $root
    file mkdir $root
    try { check_binary_channel_validation $root } finally { file delete -force -- $root }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: bulk channel validation and corrupted record rejection}
quit

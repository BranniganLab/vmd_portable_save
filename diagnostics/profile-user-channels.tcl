# Run from the repository root in VMD text mode, with optional atoms/repeats arguments.
# PORTABLE_PROFILE_TOOL may name an older portable_save.tcl for comparison.
if {[info exists ::env(PORTABLE_PROFILE_TOOL)]} {
    source $::env(PORTABLE_PROFILE_TOOL)
} else {
    source portable_save.tcl
}

# Measure the original per-atom validation pattern without encoding or extraction.
proc profile_channel_row_validation {rows} {
    foreach row $rows { ::portable_load::require_finite_numbers $row 4 profile }
}

# Profile dense values in memory, excluding setup and file I/O. Return no value.
# Reuse the same extracted Tcl values across repeats; delete the selection/molecule.
# Print per-stage microseconds; stages are independent probes and are not additive.
proc profile_user_channels {atoms repetitions} {
    foreach value [list $atoms $repetitions] {
        if {![string is integer -strict $value] || $value < 1} { error "Counts must be positive integers." }
    }
    set molid [mol new atoms $atoms]
    set selection {}
    try {
        animate dup $molid
        set selection [atomselect $molid all]
        $selection set {user user2 user3 user4} [lrepeat $atoms {1.25 -2.5 3.75 -4.125}]
        set rows [$selection get {user user2 user3 user4}]
        set flat [concat {*}$rows]
        puts "VMD: [vmdinfo version]; Tcl: [info patchlevel]; atoms: $atoms; repetitions: $repetitions"
        puts "stage\tmicroseconds"
        puts "extraction\t[lindex [time {$selection get {user user2 user3 user4}} $repetitions] 0]"
        puts "rowValidation\t[lindex [time {profile_channel_row_validation $rows} $repetitions] 0]"
        puts "flattening\t[lindex [time {concat {*}$rows} $repetitions] 0]"
        if {[llength [info commands ::portable_snapshot::validate_user_channel_values]]} {
            set validation {::portable_snapshot::validate_user_channel_values $flat profile}
        } else {
            set validation {::portable_load::require_finite_numbers $flat [llength $flat] profile}
        }
        puts "bulkValidation\t[lindex [time $validation $repetitions] 0]"
        puts "packing\t[lindex [time {binary format cr* 2 $flat} $repetitions] 0]"
        puts "encoding\t[lindex [time {::portable_snapshot::encode_user_channel_frame $rows profile} $repetitions] 0]"
    } finally {
        if {$selection ne ""} { $selection delete }
        mol delete $molid
    }
}

if {[catch {
    if {![llength $argv]} { set argv {10000 30} }
    if {[llength $argv] != 2} { error "Expected atoms repetitions." }
    profile_user_channels {*}$argv
} message options]} {
    puts stderr [dict get $options -errorinfo]
    puts {FAIL: user-channel profile}
    exit 1
}
puts {PASS: user-channel profile}
quit

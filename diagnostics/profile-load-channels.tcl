# Run from the repository root in VMD text mode.
# Arguments: new results directory, existing storage directory, atoms, frames, repeats.
# Temporary diagnostic wrappers split dense restoration; production code is unchanged.
source portable_save.tcl
source diagnostics/benchmark-common.tcl

namespace eval ::load_channel_profile {
    variable installed {}
    variable metrics {}
}

# Retain production numeric checks and time only user-channel validation calls.
# Do not stringify/copy value lists for tracing; preserve normal errors and results.
proc ::load_channel_profile::require_finite_numbers {values width subject} {
    variable metrics
    if {![string match {*user channels*} $subject]} {
        return [::portable_load::profile_original_require_finite_numbers $values $width $subject]
    }
    set started [clock clicks -microseconds]
    try {
        ::portable_load::profile_original_require_finite_numbers $values $width $subject
    } finally {
        dict incr metrics validation [expr {[clock clicks -microseconds] - $started}]
        dict incr metrics validationCalls
    }
}

# Measure bulk channel validation using the same scope as the original validator.
# Preserve results/errors and include the complete finite-value pass in validation.
proc ::load_channel_profile::require_finite_channel_values {values width subject} {
    variable metrics
    set started [clock clicks -microseconds]
    try {
        ::portable_load::profile_original_require_finite_channel_values $values $width $subject
    } finally {
        dict incr metrics validation [expr {[clock clicks -microseconds] - $started}]
        dict incr metrics validationCalls
    }
}

# Time production binary reading/scanning including nested numeric validation.
# Non-channel reads retain normal behavior without adding to these metrics.
proc ::load_channel_profile::read_binary {channel bytes format width subject {validator require_finite_numbers}} {
    variable metrics
    if {![string match {*user channels*} $subject]} {
        return [::portable_load::profile_original_read_binary $channel $bytes $format $width $subject $validator]
    }
    set started [clock clicks -microseconds]
    try {
        ::portable_load::profile_original_read_binary $channel $bytes $format $width $subject $validator
    } finally {
        dict incr metrics readInclusive [expr {[clock clicks -microseconds] - $started}]
        dict incr metrics readCalls
    }
}

# Match the production row-building/assignment algorithm, adding two timer boundaries.
# Preserve validation upstream; rows are temporary and released when the proc returns.
proc ::load_channel_profile::set_user_channels_from_flat_values {selection values} {
    variable metrics
    set started [clock clicks -microseconds]
    set rows {}
    foreach {user user2 user3 user4} $values {
        lappend rows [list $user $user2 $user3 $user4]
    }
    dict incr metrics rows [expr {[clock clicks -microseconds] - $started}]
    set started [clock clicks -microseconds]
    try {
        $selection set {user user2 user3 user4} $rows
    } finally {
        dict incr metrics assignment [expr {[clock clicks -microseconds] - $started}]
        dict incr metrics assignmentCalls
    }
}

# Install diagnostic aliases, retaining original procedures in their own namespace.
# Undo a partial installation on failure; never replace pre-existing saved commands.
proc ::load_channel_profile::install {} {
    variable installed
    variable metrics
    if {[llength $installed]} { error "Profiler wrappers are already installed." }
    # Refuse stale copied instrumentation if the production assignment algorithm changes.
    set expected {
    set rows {}
    foreach {user user2 user3 user4} $values {
        lappend rows [list $user $user2 $user3 $user4]
    }
    $selection set {user user2 user3 user4} $rows
}
    if {[info body ::portable_load::set_user_channels_from_flat_values] ne $expected} {
        error "Row assignment changed; update the diagnostic profiler before measuring it."
    }
    set metrics [dict create validation 0 readInclusive 0 rows 0 assignment 0 \
        validationCalls 0 readCalls 0 assignmentCalls 0]
    try {
        foreach name {require_finite_numbers require_finite_channel_values read_binary set_user_channels_from_flat_values} {
            set original ::portable_load::$name
            set saved ::portable_load::profile_original_$name
            if {[llength [info commands $saved]]} { error "Saved profiling command already exists: $saved" }
            rename $original $saved
            lappend installed $name
            interp alias {} $original {} ::load_channel_profile::$name
        }
    } on error {message options} {
        uninstall
        return -options $options $message
    }
}

# Restore original production commands, including after a failed profiled load.
proc ::load_channel_profile::uninstall {} {
    variable installed
    foreach name [lreverse $installed] {
        set original ::portable_load::$name
        set saved ::portable_load::profile_original_$name
        if {[llength [info commands $original]]} { rename $original {} }
        rename $saved $original
    }
    set installed {}
}

# Verify dimensions, display frame, all channels on first/last atoms, coordinates,
# and cells at first/middle/last frames. Run outside timers and release selections.
proc profile_load_verify {result atoms frames} {
    set molid [dict get $result molecules m0]
    if {[molinfo $molid get {numatoms numframes frame}] ne [list $atoms $frames [expr {$frames / 2}]]} {
        error "Wrong profiled-load dimensions or selected frame."
    }
    set selection [atomselect $molid "index 0 [expr {$atoms - 1}]"]
    try {
        foreach frame [lsort -integer -unique [list 0 [expr {$frames / 2}] [expr {$frames - 1}]]] {
            $selection frame $frame
            foreach row [$selection get {index x user user2 user3 user4}] {
                lassign $row atom x user user2 user3 user4
                set expectedX [expr {$atom == 0 ? $frame / 8.0 : $atom % 100}]
                if {abs($x - $expectedX) > 1e-5} { error "Wrong profiled coordinates." }
                foreach value [list $user $user2 $user3 $user4] expected [list [expr {1.25 + $frame / 1000.0}] -2.5 3.75 -4.125] {
                    if {abs($value - $expected) > 1e-5} { error "Wrong profiled user channels." }
                }
            }
            molinfo $molid set frame $frame
            foreach value [molinfo $molid get {a b c alpha beta gamma}] expected [list [expr {100.0 + $frame / 1000.0}] 101 102 90 90 90] {
                if {abs($value - $expected) > 1e-5} { error "Wrong profiled cell." }
            }
        }
    } finally { $selection delete }
}

# Confirm aliases are gone and original procedure bodies are restored exactly.
proc profile_load_check_commands {bodies} {
    dict for {name body} $bodies {
        if {[llength [info commands ::portable_load::profile_original_$name]] ||
            [info body ::portable_load::$name] ne $body} {
            error "Production command was not restored: $name"
        }
    }
}

# Inject an infinity into the first dense payload and require the original DATA error.
# Restore the file and commands and check load failure releases molecules/selections.
proc profile_load_error_cleanup {directory bodies} {
    set path [file join $directory molecules m0 channels.bin]
    set file [open $path r+]
    fconfigure $file -translation binary
    set original [read $file 5]
    set selections [lsort [atomselect list]]
    try {
        seek $file 1 start
        puts -nonewline $file [binary format H* 0000807f]
        flush $file
        ::load_channel_profile::install
        try {
            set failed [catch {portable_load $directory -timing on -result dict} message options]
        } finally { ::load_channel_profile::uninstall }
        if {!$failed || [dict get $options -errorcode] ne {PORTABLE_SNAPSHOT DATA} ||
            ![string match {*Non-finite or invalid number*} $message]} {
            error "Profiled loader did not preserve invalid-value rejection."
        }
        if {[llength [molinfo list]] || [lsort [atomselect list]] ne $selections} {
            error "Failed profiled load leaked a molecule or selection."
        }
        profile_load_check_commands $bodies
    } finally {
        seek $file 0 start
        puts -nonewline $file $original
        close $file
    }
}

# Profile dense full loads and alternate them with unwrapped control loads.
# Warm-up, fixture setup, verification, alias installation/removal, and deletion are
# outside load timers. Write raw milliseconds and check sample/call-count coverage.
proc profile_load_main {results storage atoms frames repeats} {
    if {[file exists $results] || ![file isdirectory $storage]} {
        error "Use a new results directory and an existing storage directory."
    }
    foreach value [list $atoms $frames $repeats] {
        if {![string is integer -strict $value] || $value < 1} { error "Counts must be positive integers." }
    }
    if {[llength [molinfo list]]} { error "Run the profiler in a fresh VMD process." }
    file mkdir $results
    set file [file tempfile work [file join $storage .portable-load-profile.XXXXXX]]
    close $file
    file delete -- $work
    file mkdir $work
    set output [open [file join $results timings.tsv] w]
    set source {}
    try {
        set bodies {}
        foreach name {require_finite_numbers require_finite_channel_values read_binary set_user_channels_from_flat_values} {
            dict set bodies $name [info body ::portable_load::$name]
        }
        set source [benchmark_molecule $atoms $frames]
        benchmark_channels $source dense $atoms $frames
        set directory [file join $work configuration]
        portable_save $directory -all
        mol delete $source
        set source {}
        set metadata [open [file join $results environment.txt] w]
        try {
            puts $metadata "VMD: [vmdinfo version]; Tcl: [info patchlevel]"
            puts $metadata "Platform: $::tcl_platform(os) $::tcl_platform(osVersion) $::tcl_platform(machine)"
            puts $metadata "Revision: [exec git rev-parse HEAD]"
            puts $metadata "Storage: [file normalize $storage]; atoms: $atoms; frames: $frames; repetitions: $repeats"
            puts $metadata "Dense all-four-channel DCD fixture; text mode; one unprofiled warm-up; cached reads."
        } finally { close $metadata }
        puts $output [join {mode iteration atoms frames total wall userChannels validation readAndScan rowConstruction assignment otherChannelWork readCalls validationCalls assignmentCalls} \t]
        set result [portable_load $directory -result dict]
        try { profile_load_verify $result $atoms $frames } finally {
            foreach molid [dict values [dict get $result molecules]] { mol delete $molid }
        }
        for {set iteration 1} {$iteration <= $repeats} {incr iteration} {
            set modes [expr {$iteration % 2 ? {control profiled} : {profiled control}}]
            foreach mode $modes {
                set selections [lsort [atomselect list]]
                if {$mode eq "profiled"} { ::load_channel_profile::install }
                try {
                    set started [clock clicks -microseconds]
                    set result [portable_load $directory -timing on -result dict]
                    set wall [expr {([clock clicks -microseconds] - $started) / 1000.0}]
                } finally {
                    if {$mode eq "profiled"} { ::load_channel_profile::uninstall }
                }
                try {
                    set timings [dict get $result timings]
                    set row [list $mode $iteration $atoms $frames [dict get $timings total] $wall [dict get $timings userChannels]]
                    if {$mode eq "profiled"} {
                        set metrics $::load_channel_profile::metrics
                        foreach key {readCalls validationCalls} {
                            if {[dict get $metrics $key] != 2 * $frames} { error "Incomplete $key coverage." }
                        }
                        if {[dict get $metrics assignmentCalls] != $frames} { error "Incomplete assignment coverage." }
                        set validation [expr {[dict get $metrics validation] / 1000.0}]
                        set reads [expr {([dict get $metrics readInclusive] - [dict get $metrics validation]) / 1000.0}]
                        set rows [expr {[dict get $metrics rows] / 1000.0}]
                        set assignment [expr {[dict get $metrics assignment] / 1000.0}]
                        set other [expr {[dict get $timings userChannels] - $validation - $reads - $rows - $assignment}]
                        if {$other < -0.001} { error "Profile intervals overlap." }
                        lappend row $validation $reads $rows $assignment $other \
                            [dict get $metrics readCalls] [dict get $metrics validationCalls] [dict get $metrics assignmentCalls]
                    } else { lappend row NA NA NA NA NA NA NA NA }
                    profile_load_verify $result $atoms $frames
                    if {[lsort [atomselect list]] ne $selections} { error "Profiled load leaked selections." }
                    profile_load_check_commands $bodies
                    puts $output [join $row \t]
                    flush $output
                    puts "LOAD PROFILE $mode iteration=$iteration total=[dict get $timings total] ms channels=[dict get $timings userChannels] ms"
                    flush stdout
                } finally {
                    foreach molid [dict values [dict get $result molecules]] { mol delete $molid }
                }
                if {[llength [molinfo list]]} { error "Profile did not restore an empty workspace." }
            }
        }
        profile_load_error_cleanup $directory $bodies
        puts {PROFILE CHECK: corrupted-value rejection and exceptional cleanup passed}
    } finally {
        ::load_channel_profile::uninstall
        if {$source ne ""} { mol delete $source }
        mol delete all
        close $output
        file delete -force -- $work
    }
}

if {[catch {
    if {[llength $argv] != 5} { error "Expected resultsdir storagedir atoms frames repeats." }
    profile_load_main {*}$argv
} message options]} {
    puts stderr [dict get $options -errorinfo]
    puts {FAIL: dense load-channel profile}
    exit 1
}
puts {PASS: dense load-channel profile and cleanup checks}
quit

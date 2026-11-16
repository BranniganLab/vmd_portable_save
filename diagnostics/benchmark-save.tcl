# Run from the repository root in VMD text mode, without diagnostic execution traces.
# Arguments: new results directory, existing storage directory, atoms, frames, repeats.
source portable_save.tcl

# Return total regular-file bytes beneath a configuration directory.
proc benchmark_bytes {directory} {
    set bytes 0
    foreach path [glob -nocomplain -directory $directory *] {
        if {[file isdirectory $path]} {
            incr bytes [benchmark_bytes $path]
        } else {
            incr bytes [file size $path]
        }
    }
    return $bytes
}

# Create a synthetic trajectory with distinct coordinates and periodic cells per frame.
# Return its molecule ID; the caller must delete it after benchmarking.
proc benchmark_molecule {atoms frames} {
    set molid [mol new atoms $atoms]
    animate dup $molid
    set selection [atomselect $molid all frame 0]
    set first [atomselect $molid {index 0} frame 0]
    try {
        set coordinates {}
        for {set atom 0} {$atom < $atoms} {incr atom} {
            lappend coordinates [list [expr {$atom % 100}] [expr {($atom / 100) % 100}] [expr {$atom / 10000}]]
        }
        $selection set {x y z} $coordinates
        for {set frame 0} {$frame < $frames} {incr frame} {
            if {$frame > 0} { animate dup $molid }
            molinfo $molid set frame $frame
            $first frame $frame
            $first set x [expr {$frame / 8.0}]
            molinfo $molid set {a b c alpha beta gamma} [list [expr {100.0 + $frame / 1000.0}] 101 102 90 90 90]
        }
        mol addrep $molid
        mol modstyle 0 $molid Lines
        molinfo $molid set frame [expr {$frames / 2}]
    } finally {
        $first delete
        $selection delete
    }
    return $molid
}

# Set all four channels on 1% or 100% of atoms, with frame-varying values.
# The zero case uses VMD's untouched default channels. Called before any timed save.
proc benchmark_channels {molid pattern atoms frames} {
    if {$pattern eq "zero"} { return }
    set count [expr {$pattern eq "sparse" ? max(1, $atoms / 100) : $atoms}]
    set selection [atomselect $molid "index 0 to [expr {$count - 1}]"]
    try {
        for {set frame 0} {$frame < $frames} {incr frame} {
            $selection frame $frame
            $selection set {user user2 user3 user4} \
                [lrepeat $count [list [expr {1.25 + $frame / 1000.0}] -2.5 3.75 -4.125]]
        }
    } finally {
        $selection delete
    }
}

# Load one representative output per case and check dimensions, coordinates,
# user values, and cells at its first and last frames. Delete restored molecules.
proc benchmark_verify {directory pattern atoms frames displayed mode} {
    set loaded [portable_load $directory -result dict]
    set molid [dict get $loaded molecules m0]
    set selection [atomselect $molid {index 0}]
    try {
        set count [expr {$mode eq "all" ? $frames : 1}]
        if {[molinfo $molid get {numatoms numframes}] ne [list $atoms $count]} {
            error "Wrong dimensions after benchmark save."
        }
        foreach frame [list 0 [expr {$count - 1}]] {
            set original [expr {$mode eq "all" ? $frame : $displayed}]
            $selection frame $frame
            if {abs([lindex [$selection get x] 0] - $original / 8.0) > 1e-5} {
                error "Wrong coordinates after benchmark save."
            }
            set expected [expr {$pattern eq "zero" ? {0 0 0 0} : [list [expr {1.25 + $original / 1000.0}] -2.5 3.75 -4.125]}]
            foreach actual [lindex [$selection get {user user2 user3 user4}] 0] value $expected {
                if {abs($actual - $value) > 1e-5} { error "Wrong user channel after benchmark save." }
            }
            molinfo $molid set frame $frame
            if {abs([molinfo $molid get a] - (100.0 + $original / 1000.0)) > 1e-5} {
                error "Wrong cell after benchmark save."
            }
        }
    } finally {
        $selection delete
        mol delete $molid
    }
}

# Benchmark warm and measured saves, alternating current/all order between repeats.
# Write raw TSV timings; remove each temporary configuration after measurement.
# Validation is disabled for timed saves; round-trip checks run outside the timers.
proc benchmark_saves {results storage atoms frames repeats} {
    if {[file exists $results] || ![file isdirectory $storage]} {
        error "Use a new results directory and an existing storage directory."
    }
    foreach value [list $atoms $frames $repeats] {
        if {![string is integer -strict $value] || $value < 1} { error "Counts must be positive integers." }
    }
    file mkdir $results
    set channel [file tempfile work [file join $storage .portable-benchmark.XXXXXX]]
    close $channel
    file delete -- $work
    file mkdir $work
    set output [open [file join $results timings.tsv] w]
    set molid {}
    try {
        set metadata [open [file join $results environment.txt] w]
        try {
            puts $metadata "VMD: [vmdinfo version]; Tcl: [info patchlevel]"
            puts $metadata "Platform: $::tcl_platform(os) $::tcl_platform(osVersion) $::tcl_platform(machine)"
            puts $metadata "Storage: [file normalize $storage]"
            puts $metadata "Atoms: $atoms; frames: $frames; repetitions: $repeats; warmups: 1 per case"
            puts $metadata "Mode: text; validation: off; timing: on; sparse: 1% of atoms, all four channels"
            puts $metadata "Revision: [exec git rev-parse HEAD]"
        } finally { close $metadata }
        puts $output [join {pattern mode iteration atoms sourceFrames savedFrames bytes trajectory userChannels cells validationReference validation total wall} \t]
        set molid [benchmark_molecule $atoms $frames]
        set displayed [molinfo $molid get frame]
        foreach pattern {zero sparse dense} {
            puts "Preparing $pattern channels (outside timers)"
            flush stdout
            benchmark_channels $molid $pattern $atoms $frames
            for {set iteration 0} {$iteration <= $repeats} {incr iteration} {
                set modes [expr {$iteration % 2 ? {all current} : {current all}}]
                foreach mode $modes {
                    set directory [file join $work configuration]
                    set args [expr {$mode eq "all" ? {-all} : {}}]
                    set selections [lsort [atomselect list]]
                    set started [clock clicks -microseconds]
                    set result [portable_save $directory {*}$args -timing on -result dict]
                    set wall [expr {([clock clicks -microseconds] - $started) / 1000.0}]
                    if {[molinfo $molid get frame] != $displayed || [lsort [atomselect list]] ne $selections} {
                        error "Benchmark save changed frame or leaked a selection."
                    }
                    set bytes [benchmark_bytes $directory]
                    if {$iteration == 0} {
                        benchmark_verify $directory $pattern $atoms $frames $displayed $mode
                    } else {
                        set row [list $pattern $mode $iteration $atoms $frames [expr {$mode eq "all" ? $frames : 1}] $bytes]
                        foreach key {trajectory userChannels cells validationReference validation total} {
                            lappend row [dict get $result timings $key]
                        }
                        lappend row $wall
                        puts $output [join $row \t]
                        flush $output
                    }
                    puts "BENCHMARK $pattern $mode iteration=$iteration total=[dict get $result timings total] ms bytes=$bytes"
                    flush stdout
                    file delete -force -- $directory
                }
            }
        }
    } finally {
        if {$molid ne ""} { mol delete $molid }
        close $output
        file delete -force -- $work
    }
}

if {[catch {
    if {[llength $argv] != 5} { error "Expected resultsdir storagedir atoms frames repeats." }
    benchmark_saves {*}$argv
} message options]} {
    puts stderr [dict get $options -errorinfo]
    puts {FAIL: save benchmark}
    exit 1
}
puts {PASS: save benchmark and round-trip checks}
quit

# Run from the repository root in VMD text mode, without execution traces.
# Arguments: new results directory, existing storage directory, atoms, frames, repeats.
source portable_save.tcl
source diagnostics/benchmark-common.tcl

# Check a loaded result outside its timer, sampling coordinates, all user channels,
# selected and unselected atoms, cells, dimensions, and the displayed frame.
# Release every verification selection, including when an assertion fails.
proc benchmark_load_verify {result pattern mode atoms frames} {
    set molid [dict get $result molecules m0]
    set count [expr {$mode eq "all" ? $frames : 1}]
    set displayed [expr {$mode eq "all" ? $frames / 2 : 0}]
    if {[molinfo $molid get {numatoms numframes frame}] ne [list $atoms $count $displayed]} {
        error "Wrong loaded dimensions or displayed frame."
    }
    set populated [expr {$pattern eq "dense" ? $atoms : ($pattern eq "sparse" ? max(1, $atoms / 100) : 0)}]
    set indices [lsort -integer -unique [list 0 [expr {$atoms - 1}] [expr {max(0, $populated - 1)}] [expr {min($atoms - 1, $populated)}]]]
    set selection [atomselect $molid "index $indices"]
    try {
        foreach frame [lsort -integer -unique [list 0 [expr {$count / 2}] [expr {$count - 1}]]] {
            set original [expr {$mode eq "all" ? $frame : $frames / 2}]
            $selection frame $frame
            foreach row [$selection get {index x user user2 user3 user4}] {
                lassign $row atom x user user2 user3 user4
                set expectedX [expr {$atom == 0 ? $original / 8.0 : $atom % 100}]
                if {abs($x - $expectedX) > 1e-5} { error "Wrong loaded coordinates." }
                set expected [expr {$atom < $populated ? [list [expr {1.25 + $original / 1000.0}] -2.5 3.75 -4.125] : {0 0 0 0}}]
                foreach value [list $user $user2 $user3 $user4] wanted $expected {
                    if {abs($value - $wanted) > 1e-5} { error "Wrong loaded user channels." }
                }
            }
            molinfo $molid set frame $frame
            foreach value [molinfo $molid get {a b c alpha beta gamma}] wanted [list [expr {100.0 + $original / 1000.0}] 101 102 90 90 90] {
                if {abs($value - $wanted) > 1e-5} { error "Wrong loaded periodic cell." }
            }
        }
    } finally { $selection delete }
}

# Create matching save fixtures outside all load timers, then remove the source.
# Return case dictionaries containing path, pattern, mode, saved frames, and bytes.
proc benchmark_load_fixtures {work atoms frames} {
    set molid [benchmark_molecule $atoms $frames]
    set cases {}
    try {
        foreach pattern {zero sparse dense} {
            benchmark_channels $molid $pattern $atoms $frames
            foreach mode {current all} {
                set directory [file join $work $pattern-$mode]
                set args [expr {$mode eq "all" ? {-all} : {}}]
                portable_save $directory {*}$args
                lappend cases [dict create pattern $pattern mode $mode path $directory \
                    frames [expr {$mode eq "all" ? $frames : 1}] bytes [benchmark_bytes $directory]]
            }
        }
    } finally { mol delete $molid }
    return $cases
}

# Benchmark complete public loads into an empty workspace, with optional stage timers.
# Each case has one warm-up followed by the requested number of measured loads.
# Source/configuration setup, verification, and molecule deletion are outside timers.
# Remove temporary configurations and loaded molecules even on failure.
proc benchmark_loads {results storage atoms frames repeats} {
    if {[file exists $results] || ![file isdirectory $storage]} {
        error "Use a new results directory and an existing storage directory."
    }
    foreach value [list $atoms $frames $repeats] {
        if {![string is integer -strict $value] || $value < 1} { error "Counts must be positive integers." }
    }
    if {[llength [molinfo list]]} { error "Run the load benchmark in a fresh VMD process." }
    file mkdir $results
    set channel [file tempfile work [file join $storage .portable-load-benchmark.XXXXXX]]
    close $channel
    file delete -- $work
    file mkdir $work
    set output [open [file join $results timings.tsv] w]
    try {
        set metadata [open [file join $results environment.txt] w]
        try {
            puts $metadata "VMD: [vmdinfo version]; Tcl: [info patchlevel]"
            puts $metadata "Platform: $::tcl_platform(os) $::tcl_platform(osVersion) $::tcl_platform(machine)"
            puts $metadata "Storage: [file normalize $storage]"
            puts $metadata "Atoms: $atoms; source frames: $frames; repetitions: $repeats; warmups: 1 per case"
            puts $metadata "Mode: text; load timing: on; source deleted before loading; sparse: 1% of atoms"
            puts $metadata "Revision: [exec git rev-parse HEAD]"
            puts $metadata "Fixtures created immediately before loads; OS cache not flushed."
        } finally { close $metadata }
        puts "Preparing load fixtures (outside timers)"
        flush stdout
        set cases [benchmark_load_fixtures $work $atoms $frames]
        puts $output [join {pattern mode iteration atoms sourceFrames loadedFrames bytes preflight trajectory metadata userChannels cells appearance total wall} \t]
        for {set iteration 0} {$iteration <= $repeats} {incr iteration} {
            # Reverse the whole sequence every other repetition to vary case ordering.
            set order [expr {$iteration % 2 ? [lreverse $cases] : $cases}]
            foreach case $order {
                set pattern [dict get $case pattern]
                set mode [dict get $case mode]
                set selections [lsort [atomselect list]]
                set started [clock clicks -microseconds]
                set result [portable_load [dict get $case path] -timing on -result dict]
                set wall [expr {([clock clicks -microseconds] - $started) / 1000.0}]
                try {
                    if {[lsort [atomselect list]] ne $selections} { error "Load leaked a selection." }
                    benchmark_load_verify $result $pattern $mode $atoms $frames
                    if {$iteration > 0} {
                        set row [list $pattern $mode $iteration $atoms $frames [dict get $case frames] [dict get $case bytes]]
                        set sum 0.0
                        foreach key {preflight trajectory metadata userChannels cells appearance total} {
                            set value [dict get $result timings $key]
                            if {$key ne "total"} { set sum [expr {$sum + $value}] }
                            lappend row $value
                        }
                        if {$sum > [dict get $result timings total] + 0.001} { error "Stage timers overlap." }
                        lappend row $wall
                        puts $output [join $row \t]
                        flush $output
                    }
                    puts "LOAD BENCHMARK $pattern $mode iteration=$iteration total=[dict get $result timings total] ms"
                    flush stdout
                } finally {
                    foreach molid [dict values [dict get $result molecules]] { mol delete $molid }
                }
                if {[llength [molinfo list]] || [lsort [atomselect list]] ne $selections} {
                    error "Load benchmark did not restore an empty workspace."
                }
            }
        }
    } finally {
        close $output
        mol delete all
        file delete -force -- $work
    }
}

if {[catch {
    if {[llength $argv] != 5} { error "Expected resultsdir storagedir atoms frames repeats." }
    benchmark_loads {*}$argv
} message options]} {
    puts stderr [dict get $options -errorinfo]
    puts {FAIL: load benchmark}
    exit 1
}
puts {PASS: load benchmark and loaded-data checks}
quit

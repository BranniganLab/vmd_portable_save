# Run from the repository root in VMD text mode.
# Arguments: new results directory, optional atom count and timing repetitions.
# This tests candidate native queries without changing the saver.
source portable_save.tcl

# Fail with a readable message when an experimental invariant does not hold.
proc native_probe_require {condition message} {
    if {![uplevel 1 [list expr $condition]]} { error $message }
}

# Construct one invalid-value predicate for the supplied float-valued fields.
# Both methods deliberately include unordered comparisons (NaN) as invalid.
proc native_probe_expression {fields method} {
    set parts {}
    foreach field $fields {
        if {$method eq "subtract"} {
            lappend parts "(($field - $field) == 0)"
        } else {
            lappend parts "($field >= -3.4028234663852886e38 and $field <= 3.4028234663852886e38)"
        }
    }
    return "not ([join $parts { and }])"
}

# Refresh each per-channel selection and return the exact nonzero-field count.
# The caller owns these reusable selections and their cleanup.
proc native_probe_count {selections} {
    set count 0
    foreach selection $selections {
        $selection update
        incr count [$selection num]
    }
    return $count
}

# Validate natively, then stop counting once dense storage is inevitable.
# Return zero/sparse/dense; raise an error for nonfinite data.
# This prototype omits extraction and packing; it is not a production encoder.
proc native_probe_decision {invalid counters limit} {
    $invalid update
    if {[$invalid num]} { error "Nonfinite values detected by native query." }
    set count 0
    foreach selection $counters {
        $selection update
        incr count [$selection num]
        if {$count > $limit} { return dense }
    }
    return [expr {$count ? "sparse" : "zero"}]
}

# Measure the current Tcl validation and bounded counting, without binary packing.
# Input is an already extracted flat frame; return the same decision as the prototype.
proc native_probe_tcl_decision {values limit} {
    ::portable_snapshot::validate_user_channel_values $values probe
    set count 0
    foreach value $values {
        if {$value != 0.0} {
            incr count
            if {$count > $limit} { return dense }
        }
    }
    return [expr {$count ? "sparse" : "zero"}]
}

# Return the exact Tcl nonzero count for numeric input, independently of record size.
proc native_probe_tcl_count {values} {
    set count 0
    foreach value $values { if {$value != 0.0} { incr count } }
    return $count
}

# Check both predicates and all four counters on edge values and frame changes.
# Write correctness evidence, including whether this build accepts stored user NaN.
# Delete all selections and the molecule even if any check fails.
proc native_probe_edges {output} {
    set baseline [lsort [atomselect list]]
    set molid [mol new atoms 8]
    set selections {}
    try {
        animate dup $molid
        animate dup $molid
        set all [atomselect $molid all frame 0]
        lappend selections $all
        set one [atomselect $molid {index 7} frame 0]
        lappend selections $one
        set invalids {}
        foreach method {subtract bounds} {
            set selection [atomselect $molid [native_probe_expression {user user2 user3 user4} $method] frame 0]
            lappend selections $selection
            lappend invalids $selection
        }
        set counters {}
        foreach field {user user2 user3 user4} {
            set selection [atomselect $molid "$field != 0" frame 0]
            lappend selections $selection
            lappend counters $selection
        }
        binary scan [binary format i 0x7fc00000] r nan
        set nanAccepted 0
        foreach field {user user2 user3 user4} {
            foreach value [list 0 -0.0 1e-45 -1e-45 1e-30 -1e-30 \
                3.4028234663852886e38 -3.4028234663852886e38 Inf -Inf $nan] {
                $all set {user user2 user3 user4} [lrepeat 8 {0 0 0 0}]
                if {[catch {$one set $field [list $value]} message]} {
                    native_probe_require {$value eq "NaN"} "Unexpected setter rejection: $value ($message)"
                    puts $output "user-NaN-setter\t$field\trejected\t$message"
                    continue
                }
                if {$value eq "NaN"} { incr nanAccepted }
                set flat [concat {*}[$all get {user user2 user3 user4}]]
                set invalid [catch {::portable_snapshot::validate_user_channel_values $flat probe}]
                foreach selection $invalids method {subtract bounds} {
                    $selection update
                    native_probe_require {[$selection num] == $invalid} "Wrong $method validity for $field=$value"
                    set rejected [catch {native_probe_decision $selection $counters 15} decision]
                    native_probe_require {$rejected == $invalid} "Decision failed to reject invalid $field=$value"
                    if {!$invalid} {
                        native_probe_require {$decision eq [native_probe_tcl_decision $flat 15]} "Wrong edge record decision."
                    }
                }
                set expected [expr {$value in {Inf -Inf NaN} || $value != 0.0 ? 1 : 0}]
                native_probe_require {[native_probe_count $counters] == $expected} "Wrong count for $field=$value"
                puts $output "user-edge\t$field\t$value\tinvalid=$invalid count=$expected"
            }
        }
        $all set {user user2 user3 user4} [lrepeat 8 {0 0 0 0}]
        $all frame 1
        $all set {user user2 user3 user4} [lrepeat 8 {1 -2 0 0}]
        foreach frame {0 1 0 1} expected {0 16 0 16} {
            foreach selection [concat $invalids $counters] { $selection frame $frame }
            native_probe_require {[native_probe_count $counters] == $expected} "Counter did not follow frame $frame"
            foreach selection $invalids {
                $selection update
                native_probe_require {[$selection num] == 0} "Valid frame marked invalid."
            }
            puts $output "frame-update\t$frame\tcount=$expected\tpassed"
        }
        puts $output "user-NaN-setter\taccepted-cases\t$nanAccepted\t4 channels tested"
    } finally {
        foreach selection $selections { $selection delete }
        mol delete $molid
    }
    native_probe_require {[lsort [atomselect list]] eq $baseline} "Edge checks leaked selections."
}

# Load NaN and infinities directly into a native PDB beta field, bypassing Tcl setters.
# Verify the same float comparison engine handles stored unordered operands safely.
# This supplements, but does not claim to create, NaN in a user channel.
proc native_probe_stored_nan {directory output} {
    set path [file join $directory nonfinite.pdb]
    set channel [open $path w]
    try {
        set index 0
        foreach beta {0.00 nan inf -inf} {
            incr index
            puts $channel [format {ATOM  %5d  C   MOL A   1    %8.3f%8.3f%8.3f%6s%6s          C  } \
                $index $index 0.0 0.0 1.00 $beta]
        }
        puts $channel END
    } finally { close $channel }
    set molid {}
    set selections {}
    try {
        set molid [mol new $path type pdb waitfor all]
        set all [atomselect $molid all]
        lappend selections $all
        native_probe_require {[$all get beta] eq {0.0 NaN Inf -Inf}} "PDB reader did not preserve nonfinite beta values."
        foreach method {subtract bounds} {
            set selection [atomselect $molid [native_probe_expression {beta} $method]]
            lappend selections $selection
            native_probe_require {[$selection get index] eq {1 2 3}} "Stored-NaN validity check failed: $method"
            puts $output "stored-beta\t$method\tNaN Inf -Inf\tindices=1,2,3 passed"
        }
        set selection [atomselect $molid {beta != 0}]
        lappend selections $selection
        native_probe_require {[$selection num] == 3} "Stored-NaN nonzero count failed."
        puts $output "stored-beta\tnonzero\tNaN Inf -Inf\tcount=3 passed"
    } finally {
        foreach selection $selections { $selection delete }
        if {$molid ne ""} { mol delete $molid }
        file delete -- $path
    }
}

# Time valid zero/sparse/dense/one-channel/half-filled patterns with reusable selections.
# Write mean microseconds over repetitions for three independent timing batches.
# Tcl probes reuse extracted values; native probes read the live VMD arrays.
proc native_probe_timings {output atoms repetitions} {
    set baseline [lsort [atomselect list]]
    set molid [mol new atoms $atoms]
    set selections {}
    try {
        animate dup $molid
        set all [atomselect $molid all]
        lappend selections $all
        set invalids {}
        foreach method {subtract bounds} {
            set selection [atomselect $molid [native_probe_expression {user user2 user3 user4} $method]]
            lappend selections $selection
            dict set invalids $method $selection
        }
        set counters {}
        foreach field {user user2 user3 user4} {
            set selection [atomselect $molid "$field != 0"]
            lappend selections $selection
            lappend counters $selection
        }
        set limit [expr {(16 * $atoms - 5) / 8}]
        puts $output "pattern\tbatch\toperation\tmicroseconds\tatoms\trepetitions"
        foreach pattern {zero sparse dense oneChannel halfFilled} {
            switch -- $pattern {
                zero { set rows [lrepeat $atoms {0 0 0 0}] }
                sparse {
                    set count [expr {max(1, $atoms / 100)}]
                    set rows [concat [lrepeat $count {1.25 -2.5 3.75 -4.125}] [lrepeat [expr {$atoms - $count}] {0 0 0 0}]]
                }
                dense { set rows [lrepeat $atoms {1.25 -2.5 3.75 -4.125}] }
                oneChannel { set rows [lrepeat $atoms {1.25 0 0 0}] }
                halfFilled { set rows [lrepeat $atoms {1.25 -2.5 0 0}] }
            }
            $all set {user user2 user3 user4} $rows
            set values [concat {*}[$all get {user user2 user3 user4}]]
            set count [native_probe_tcl_count $values]
            native_probe_require {[native_probe_count $counters] == $count} "Wrong exact count: $pattern"
            set expected [native_probe_tcl_decision $values $limit]
            foreach invalid [dict values $invalids] {
                native_probe_require {[native_probe_decision $invalid $counters $limit] eq $expected} "Wrong record decision: $pattern"
            }
            set subtract [dict get $invalids subtract]
            set bounds [dict get $invalids bounds]
            set scripts [dict create \
                tclValidation {::portable_snapshot::validate_user_channel_values $values probe} \
                tclExactCount {native_probe_tcl_count $values} \
                tclDecision {native_probe_tcl_decision $values $limit} \
                nativeValidationSubtract {$subtract update; $subtract num} \
                nativeValidationBounds {$bounds update; $bounds num} \
                nativeExactCount {native_probe_count $counters} \
                nativeDecisionSubtract {native_probe_decision $subtract $counters $limit} \
                nativeDecisionBounds {native_probe_decision $bounds $counters $limit}]
            # Alternate probe order between batches to reduce fixed ordering effects.
            foreach batch {1 2 3} {
                set operations [dict keys $scripts]
                if {$batch == 2} { set operations [lreverse $operations] }
                foreach operation $operations {
                    set micros [lindex [time [dict get $scripts $operation] $repetitions] 0]
                    puts $output [join [list $pattern $batch $operation $micros $atoms $repetitions] \t]
                    flush $output
                }
            }
            puts "NATIVE PROBE $pattern count=$count record=$expected passed"
            flush stdout
        }
    } finally {
        foreach selection $selections { $selection delete }
        mol delete $molid
    }
    native_probe_require {[lsort [atomselect list]] eq $baseline} "Timing probes leaked selections."
}

# Raise an intentional error after query-pool allocation to test exceptional cleanup.
proc native_probe_forced_error {command operation} {
    error "Forced native probe failure."
}

# Verify timing-query selections are released when an operation raises an error.
# Remove the execution trace and temporary output even if the assertion fails.
proc native_probe_error_cleanup {directory evidence} {
    set baseline [lsort [atomselect list]]
    set path [file join $directory forced-error.tsv]
    set output [open $path w]
    trace add execution native_probe_count enter native_probe_forced_error
    try {
        set failed [catch {native_probe_timings $output 8 1} message]
        native_probe_require {$failed && $message eq "Forced native probe failure."} "Failure injection did not run."
        native_probe_require {[lsort [atomselect list]] eq $baseline} "Failed probe leaked selections."
        puts $evidence "forced-failure\tselection-cleanup\tpassed\ttrace removed in finally"
    } finally {
        trace remove execution native_probe_count enter native_probe_forced_error
        close $output
        file delete -- $path
    }
}

# Run correctness and performance experiments in a new results directory.
# Preserve the production saver; record tool/platform versions and probe limitations.
proc native_probe_main {directory atoms repetitions} {
    foreach value [list $atoms $repetitions] {
        if {![string is integer -strict $value] || $value < 1} { error "Counts must be positive integers." }
    }
    if {[file exists $directory]} { error "Use a new results directory." }
    file mkdir $directory
    set evidence [open [file join $directory correctness.tsv] w]
    try {
        native_probe_edges $evidence
        native_probe_stored_nan $directory $evidence
        native_probe_error_cleanup $directory $evidence
    } finally { close $evidence }
    set output [open [file join $directory timings.tsv] w]
    try { native_probe_timings $output $atoms $repetitions } finally { close $output }
    set output [open [file join $directory environment.txt] w]
    try {
        puts $output "VMD: [vmdinfo version]; Tcl: [info patchlevel]"
        puts $output "Platform: $::tcl_platform(os) $::tcl_platform(osVersion) $::tcl_platform(machine)"
        puts $output "Revision: [exec git rev-parse HEAD]"
        puts $output "Atoms: $atoms; timing repetitions per batch: $repetitions; batches: 3"
        puts $output "Text mode; no file I/O timed; saver unchanged."
        puts $output "NaN in user channels may be rejected by Tcl setter; stored beta NaN tests the native evaluator separately."
    } finally { close $output }
}

if {[catch {
    if {[llength $argv] == 1} { lappend argv 10000 100 }
    if {[llength $argv] != 3} { error "Expected new-resultsdir ?atoms repetitions?." }
    native_probe_main {*}$argv
} message options]} {
    puts stderr [dict get $options -errorinfo]
    puts {FAIL: native user-channel experiment}
    exit 1
}
puts {PASS: native user-channel experiment}
quit

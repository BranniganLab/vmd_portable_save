# Run from the repository root in VMD text mode with -e tests/load-timing.tcl.
source portable_save.tcl

# Fail if a condition in the caller's scope does not hold.
proc assert {condition} {
    if {![uplevel 1 [list expr $condition]]} { error "Assertion failed: $condition" }
}

# Force failure after a new molecule exists to test timed-load cleanup.
proc fail_timed_load {command operation} {
    error "Forced timed trajectory failure."
}

# Check boolean syntax, readable/structured timings, default output, and failure cleanup.
# Each successful load is deleted; fixture metadata must not acquire timing fields.
proc check_load_timings {root} {
    set molid [mol new tests/fixtures/three-atom.psf type psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd type dcd waitfor all molid $molid
    if {[molinfo $molid get numreps] == 0} { mol addrep $molid }
    set selection [atomselect $molid all frame 1]
    try { $selection set user4 {1 0 2} } finally { $selection delete }
    set path [file join $root configuration]
    portable_save $path -all
    mol delete $molid
    set selections [lsort [atomselect list]]
    foreach spelling {on true yes 1 ON off false no 0 OFF default} expected {1 1 1 1 1 0 0 0 0 0 0} {
        set args [expr {$spelling eq "default" ? {} : [list -timing $spelling]}]
        set result [portable_load $path {*}$args -result dict]
        set loaded [dict get $result molecules m0]
        try {
            assert {[dict exists $result timings] == $expected}
            if {$expected} {
                set timings [dict get $result timings]
                assert {[lsort [dict keys $timings]] eq [lsort {preflight trajectory metadata userChannels cells appearance total}]}
                set sum 0.0
                dict for {key value} $timings {
                    assert {[string is double -strict $value] && $value >= 0}
                    if {$key ne "total"} { set sum [expr {$sum + $value}] }
                }
                assert {[dict get $timings total] >= $sum - 0.001}
            }
            assert {[molinfo $loaded get numframes] == 3}
        } finally { mol delete $loaded }
        assert {[lsort [atomselect list]] eq $selections}
    }
    set message [portable_load $path -timing on]
    assert {[string match {*Load timings (seconds):*Trajectory reading:*User channels:*Periodic cells:*Total load:*} $message]}
    assert {[regexp {Total load: [0-9]+\.[0-9]$} $message]}
    mol delete all
    set message [portable_load $path]
    assert {![string match {*Load timings*} $message]}
    mol delete all
    foreach invalid {invalid 2 {}} {
        assert {[catch {portable_load $path -timing $invalid} message options]}
        assert {$message eq "Use -timing on or off.\nRun portable_load -help for usage."}
        assert {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    }
    assert {[catch {portable_load $path -list -timing on}]}
    assert {[catch {portable_load -view current -timing on} message]}
    assert {$message eq "Use -timing only when loading a bundle directory.\nRun portable_load -help for usage."}
    set before [molinfo list]
    set previousSession [::portable_session::current]
    trace add execution ::portable_load::load_trajectory enter fail_timed_load
    try {
        set failed [catch {portable_load $path -timing on} message]
    } finally {
        trace remove execution ::portable_load::load_trajectory enter fail_timed_load
    }
    assert {$failed && [string match {*Forced timed trajectory failure*} $message]}
    assert {[::portable_session::current] eq $previousSession}
    assert {[molinfo list] eq $before}
    assert {[lsort [atomselect list]] eq $selections}
    set manifest [::portable_load::read_data [file join $path manifest.tcldata]]
    assert {![dict exists $manifest timings]}
}

if {[catch {
    set channel [file tempfile root]
    close $channel
    file delete -- $root
    file mkdir $root
    try { check_load_timings $root } finally { file delete -force -- $root }
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts {PASS: optional load stage timings and failure cleanup}
quit

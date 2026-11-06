# Run one isolated check with capability checks and flushed operation markers.
puts "VMD version: [vmdinfo version]; Tcl version: [info patchlevel]"
flush stdout
if {[package vcompare [info patchlevel] 8.6] < 0} {
    puts {UNSUPPORTED: These checks and the tool require Tcl 8.6 (try, lmap, file tempfile).}
    exit 2
}
set test $::env(PORTABLE_TEST)
if {$test eq "load-views" && ![info exists ::env(VMD_TEST_VIEWMASTER)]} {
    set candidates {}
    foreach base [list $::env(VMDDIR) [file dirname [info nameofexecutable]]] {
        set candidates [concat $candidates [glob -nocomplain -directory $base \
            plugins/noarch/tcl/viewmaster*/viewmaster.tcl]]
    }
    if {[llength $candidates] == 0} {
        puts {UNSUPPORTED: ViewMaster was not found in this VMD installation.}
        exit 2
    }
    set ::env(VMD_TEST_VIEWMASTER) [lindex [lsort -dictionary $candidates] end]
}
source diagnostics/trace.tcl
# Report command names only, never large molecular arguments or return values.
proc test_operation {command operation} {
    set label "[lindex $command 0] [lindex $command 1]"
    if {[lrange $command 0 1] eq {mol delete}} {
        append label " molecule [lindex $command 2]"
    }
    puts "STEP: $label"
    flush stdout
}
# Mark completed deletions without logging molecular data or large return values.
proc test_operation_done {command code result operation} {
    if {[lrange $command 0 1] eq {mol delete}} {
        puts "STEP: mol delete molecule [lindex $command 2] returned (Tcl code $code)"
        flush stdout
    }
}
trace add execution mol leave test_operation_done
foreach command {mol animate} {
    trace add execution $command enter test_operation
}
::portable_diagnostics::start stdout
if {[catch {source [file join tests $test.tcl]} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts stderr {FAIL: Test returned without its PASS marker and exit.}
exit 1

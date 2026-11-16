# Isolated VMD validation process adapter and result classification.
namespace eval ::portable_snapshot {}

# Run the isolated VMD reader and require a success marker, clean status, and no
# crash text. Read the redirected log one line at a time and report the failure.
proc ::portable_snapshot::validate_trajectories {stage scratch} {
    variable loadSource
    variable validatorSource
    set logfile [file join $scratch validator.log]
    set failed [catch {
        exec [info nameofexecutable] -dispdev text -startup /dev/null -e $validatorSource \
            -args [file join [file dirname $loadSource] load-library.tcl] $stage $scratch > $logfile 2>@1
    } message]
    set passed 0
    set detail {}
    set crash {}
    if {[file exists $logfile]} {
        set channel [open $logfile r]
        try {
            while {[gets $channel line] >= 0} {
                if {$line eq "PORTABLE_VALIDATOR_PASS"} {
                    set passed 1
                } elseif {[string match {PORTABLE_VALIDATOR_FAIL *} $line]} {
                    set detail [string range $line 24 1047]
                } elseif {![string match {Info)*} $line] &&
                    [regexp -nocase {segmentation fault|core dumped|bus error|\maborted\M|max size for a Tcl value.*exceeded} $line]} {
                    set crash [string range $line 0 1023]
                }
            }
        } finally {
            close $channel
        }
    }
    if {$failed || !$passed || $detail ne "" || $crash ne ""} {
        if {$crash ne ""} {
            set detail $crash
        } elseif {$detail eq ""} {
            set detail [expr {$failed ? $message : "VMD exited without a validation result."}]
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT VALIDATION} \
            "Trajectory validation failed. $detail"
    }
}

# Optional Tk interface. Sourcing never requires a display.
namespace eval ::portable_ui {}

# Request cooperative cancellation without interrupting a native VMD writer.
proc ::portable_ui::cancel {} {
    set ::portable_common::cancel 1
    .portableProgress.status configure -text "Cancelling…"
    .portableProgress.cancel configure -state disabled
}

# Refresh elapsed time and progress at most ten times per second within each stage.
proc ::portable_ui::progress {label done total} {
    variable started
    variable last
    variable stage
    set now [clock milliseconds]
    if {$stage eq $label && $now-$last < 100} return
    set stage $label
    set last $now
    set w .portableProgress
    $w.status configure -text "$label    [expr {($now-$started)/1000}] s"
    if {$total} {
        $w.bar stop
        $w.bar configure -mode determinate -maximum $total -value $done
    } else {
        $w.bar configure -mode indeterminate
        $w.bar start
    }
    update
}

# Run a console command with a modal progress window and restore the previous grab.
proc ::portable_ui::run {parent command} {
    variable started
    variable last
    variable stage
    set started [clock milliseconds]
    set last 0
    set stage {}
    set previous [grab current $parent]
    set w [toplevel .portableProgress]
    wm title $w "Bundle progress"
    wm transient $w $parent
    wm protocol $w WM_DELETE_WINDOW ::portable_ui::cancel
    pack [ttk::label $w.status -text Preparing] [ttk::progressbar $w.bar -length 320] \
        [ttk::button $w.cancel -text Cancel -command ::portable_ui::cancel] -padx 18 -pady 8
    try {
        tkwait visibility $w
        grab $w
        set ::portable_common::observer ::portable_ui::progress
        return [{*}$command]
    } finally {
        set ::portable_common::observer {}
        destroy $w
        if {$previous ne "" && [winfo exists $previous]} {grab $previous}
    }
}

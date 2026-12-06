# Shared command utilities; sourcing defines helpers without VMD operations.
namespace eval ::portable_common {}

# Return standalone help or run the operation, adding a help hint to argument errors.
proc ::portable_common::run_command {command help operation arguments} {
    if {$arguments in {{} -help}} {
        return $help
    }
    variable busy
    variable cancel
    if {[info exists busy] && $busy} {error "Another bundle operation is running."}
    set busy 1
    set cancel 0
    try {
        {*}$operation {*}$arguments
    } trap {PORTABLE_SNAPSHOT ARGUMENT} {message options} {
        return -options $options "$message\nRun $command -help for usage."
    } finally {set busy 0}
}

# Raise a categorized tool error with the supplied message.
proc ::portable_common::fail {code message} {
    return -code error -errorcode [list PORTABLE_SNAPSHOT $code] $message
}

# Evaluate body in the caller; optionally accumulate elapsed microseconds in timingVar, including on error.
proc ::portable_common::timed {timingVar key body} {
    if {$timingVar eq ""} { return [uplevel 1 $body] }
    upvar 1 $timingVar timings
    set started [clock clicks -microseconds]
    try {
        uplevel 1 $body
    } finally {
        dict incr timings $key [expr {[clock clicks -microseconds] - $started}]
    }
}

# Parse directory and options against defaults; return directory/options/seen, rejecting invalid combinations.
proc ::portable_common::parse_options {arguments defaults} {
    set directory {}
    if {[llength $arguments] && ![string match -* [lindex $arguments 0]]} {
        set directory [lindex $arguments 0]
        set arguments [lrange $arguments 1 end]
    }
    set seen {}
    while {[llength $arguments]} {
        set option [lindex $arguments 0]
        set arguments [lrange $arguments 1 end]
        if {![dict exists $defaults $option] || $option in $seen} {
            fail ARGUMENT "Unknown or repeated option '$option'."
        }
        lappend seen $option
        if {$option in {-list -all -estimate -molecules}} {
            dict set defaults $option 1
        } else {
            if {![llength $arguments] || [string match -* [lindex $arguments 0]]} {
                fail ARGUMENT "Option $option requires a value."
            }
            dict set defaults $option [lindex $arguments 0]
            set arguments [lrange $arguments 1 end]
        }
    }
    if {[dict get $defaults -result] ni {message dict}} {
        fail ARGUMENT "Use -result message or dict."
    }
    if {[dict get $defaults -list]} {
        foreach option $seen {
            if {$option ni {-list -result}} {
                fail ARGUMENT "Use -list alone or with -result message or dict."
            }
        }
    }
    return [list $directory $defaults $seen]
}

# Return ordered catalog records for dict mode or readable ID/note lines for message mode.
proc ::portable_common::format_catalog {catalog format} {
    if {$format eq "dict"} {
        return $catalog
    }
    if {![llength $catalog]} {
        return "No views available."
    }
    set lines [list "Available views"]
    foreach entry $catalog {
        set line "  [dict get $entry id]"
        set note [dict get $entry note]
        if {$note ne ""} {
            append line " — [string map [list \n { } \r { } \t { }] $note]"
        }
        lappend lines $line
    }
    return [join $lines \n]
}

# Normalize a Tcl boolean option to 0/1; reject invalid input with its option name.
proc ::portable_common::boolean_option {option value} {
    if {![string is boolean -strict $value]} {
        fail ARGUMENT "Use $option on or off."
    }
    return [expr {$value ? 1 : 0}]
}

namespace eval ::portable_snapshot {}

# Open a new text or binary record, run the caller's writer, and close the channel.
proc ::portable_snapshot::with_record_file {path channelVar body {mode text}} {
    upvar 1 $channelVar channel
    set channel [open $path {WRONLY CREAT EXCL}]
    try {
        if {$mode eq "binary"} {
            fconfigure $channel -translation binary
        } else {
            fconfigure $channel -encoding utf-8 -translation lf
        }
        uplevel 1 $body
    } finally {
        close $channel
    }
}

# Evaluate body in the caller; optionally accumulate elapsed microseconds under key.
# timingVar names the caller's timing dictionary, or is empty to disable measurement.
# Preserve the body's result and errors, recording elapsed time even on failure.
proc ::portable_snapshot::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# Notify an optional UI at a rollback-safe boundary. Observers can request cancellation.
proc ::portable_common::progress {label {done 0} {total 0}} {
    variable observer
    variable cancel
    if {![info exists observer] || $observer eq ""} return
    {*}$observer $label $done $total
    if {$cancel} {fail CANCELLED "Operation cancelled."}
}

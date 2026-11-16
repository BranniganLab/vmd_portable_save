# Shared command utilities; sourcing defines helpers without VMD operations.
namespace eval ::portable_common {}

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
        if {$option in {-list -all}} {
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

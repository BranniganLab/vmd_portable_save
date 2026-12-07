# Shared command utilities; sourcing defines helpers without VMD operations.
namespace eval ::portable_common {}

# Return help for empty arguments or -help. Otherwise invoke operation with
# arguments and return its result, adding a command-specific hint to argument errors.
# Reject concurrent bundle operations, clear the cancellation flag before starting,
# and release the busy flag when the operation exits.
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

# Parse directory and options against defaults, returning directory/options/seen.
# Allow dash-prefixed text values for the listed options unless the value names a known option.
proc ::portable_common::parse_options {arguments defaults {textOptions {}}} {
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
        if {$option in {-list -all -estimate -molecules -fresh}} {
            dict set defaults $option 1
        } else {
            set value [lindex $arguments 0]
            if {![llength $arguments] ||
                ([string match -* $value] && ($option ni $textOptions || [dict exists $defaults $value]))} {
                fail ARGUMENT "Option $option requires a value."
            }
            dict set defaults $option $value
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

# Return current color assignments, named RGB values, scale settings, and ramp RGB values.
proc ::portable_common::capture_colors {} {
    set assignments {}
    foreach category [colorinfo categories] {
        foreach item [colorinfo category $category] {
            dict set assignments $category $item [colorinfo category $category $item]
        }
    }
    set rgb {}
    foreach name [colorinfo colors] {
        dict set rgb $name [colorinfo rgb $name]
    }
    set scale {}
    foreach setting {method midpoint min max} {
        dict set scale $setting [colorinfo scale $setting]
    }
    set ramp {}
    set limit [colorinfo max]
    for {set index [colorinfo num]} {$index < $limit} {incr index} {
        lappend ramp [colorinfo rgb $index]
    }
    return [dict create assignments $assignments rgb $rgb scale $scale ramp $ramp]
}

# Read global materials, display settings, lights, and selection macros.
# Accept nine legacy scalars or thirteen settings including emission RGB and power.
# Raise a capability error if VMD returns an unknown material settings layout.
# During rollback preparation, skip display or material settings that cannot be queried.
proc ::portable_common::capture_shared {{bestEffort 0}} {
    set materials {}
    set properties {ambient specular diffuse shininess mirror opacity outline outlinewidth transmode}
    foreach name [material list] {
        set values [material settings $name]
        if {[llength $values] ni {9 13}} {
            if {$bestEffort} continue
            return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} \
                "Unsupported VMD material settings layout for $name."
        }
        foreach property $properties value [lrange $values 0 8] {
            dict set materials $name $property $value
        }
        if {[llength $values] == 13} {
            dict set materials $name emission [lrange $values 9 11]
            dict set materials $name emissionpower [lindex $values 12]
        }
    }

    set display {}
    foreach setting {
        eyesep focallength height distance projection nearclip farclip
        depthcue cuestart cueend cuedensity cuemode shadows ambientocclusion
        aoambient aodirect dof dof_fnumber dof_focaldist backgroundgradient antialias
    } {
        if {[catch {display get $setting} value options]} {
            if {$bestEffort} continue
            return -options $options $value
        }
        dict set display $setting $value
    }
    foreach setting {stereo stereoswap culling rendermode fps} {
        if {[catch {display get $setting} value options]} {
            if {$bestEffort} continue
            return -options $options $value
        }
        dict set display $setting $value
    }
    foreach {setting query} {
        {stage location} {stage location} {stage size} {stage size} {stage panels} {stage panels}
        {label textsize} {label textsize} {label textthickness} {label textthickness}
        axes {axes location} size {display get size}
    } {
        if {[catch {{*}$query} value options]} {
            if {$bestEffort} continue
            return -options $options $value
        }
        dict set display $setting $value
    }
    set lights {}
    for {set i 0} {$i < [light num]} {incr i} {
        lassign [light $i status] enabled highlighted
        dict set lights $i [dict create enabled $enabled highlighted $highlighted \
            position [light $i pos]]
    }
    dict set display lights $lights

    set selectionMacros {}
    foreach name [atomselect macro] {
        dict set selectionMacros $name [atomselect macro $name]
    }
    return [dict create materials $materials display $display selectionMacros $selectionMacros]
}

# Compare live frame counts around animate delete, including abbreviated calls.
# Tcl supplies the result code and result on leave. Even a failed command can
# partially change a molecule. Increment generations and return IDs that lost frames.
proc ::portable_common::deleted_frames {command args} {
    variable deletionCounts
    set subcommand [lindex $command 1]
    if {$subcommand eq "" || [string first [string tolower $subcommand] delete] != 0} return
    set live [molinfo list]
    if {[lindex $args end] eq "enter"} {
        set counts {}
        foreach m $live {dict set counts $m [molinfo $m get numframes]}
        lappend deletionCounts $counts
        return
    }
    if {![info exists deletionCounts] || ![llength $deletionCounts]} return
    set counts [lindex $deletionCounts end]
    set deletionCounts [lrange $deletionCounts 0 end-1]
    set changed {}
    variable frameDeletions
    foreach m $live {
        if {[dict exists $counts $m] && [molinfo $m get numframes] < [dict get $counts $m]} {
            dict incr frameDeletions $m
            lappend changed $m
        }
    }
    return $changed
}

# Observe VMD's native deletion notification. Tcl animate deletes are already
# tracked by the execution trace, which is active while VMD logs the command.
proc ::portable_common::logged_frame_deletion {args} {
    variable deletionCounts
    variable frameDeletions
    if {[info exists deletionCounts] && [llength $deletionCounts]} return
    if {[regexp {^animate\s+delete\s+beg\s+(-?[0-9]+)\s+end\s+(-?[0-9]+)\s+skip\s+(-?[0-9]+)\s+([0-9]+)\s*$} \
        $::vmd_logfile -> first last stride molid]} {
        # VMD keeps offsets divisible by a positive stride. Stride 1 keeps
        # every frame, and a single-frame range keeps its only frame at offset 0.
        if {$last < $first || $stride == 1 || ($stride > 0 && $first == $last)} return
    } elseif {![regexp {^animate\s+delete\s+all\s+([0-9]+)\s*$} $::vmd_logfile -> molid]} {
        return
    }
    if {$molid ni [molinfo list]} return
    dict incr frameDeletions $molid
    if {[llength [info commands ::portable_snapshot::invalidate_frame_mappings]]} {
        ::portable_snapshot::invalidate_frame_mappings [list $molid]
    }
}

# Return the live frame count and deletion generation, including same-count reindexing.
proc ::portable_common::frame_state {m} {
    variable frameDeletions
    set generation 0
    if {[info exists frameDeletions] && [dict exists $frameDeletions $m]} {
        set generation [dict get $frameDeletions $m]
    }
    return [list [molinfo $m get numframes] $generation]
}

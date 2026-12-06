# Sum ordinary file lengths in a known bundle subtree without following links.
proc ::portable_snapshot::bytes_in {path} {
    if {![file exists $path]} {return 0}
    switch [file type $path] {
        file {return [file size $path]}
        directory {
            set n 0
            foreach f [directory_entries $path] {incr n [bytes_in $path/$f]}
            return $n
        }
        default {error "Unexpected link or device at $path"}
    }
}

# Return available destination bytes or an empty value on unsupported platforms.
proc ::portable_snapshot::free_bytes {path} {
    if {[catch {
        set line [lindex [split [exec df -Pk [file normalize $path]] \n] end]
        if {![regexp {\s([0-9]+)\s+[0-9]+%\s} $line -> blocks]} {error unavailable}
        expr {wide($blocks)*1024}
    } bytes]} {return {}}
    return $bytes
}

# Render decimal sizes consistently in the dialog and console.
proc ::portable_snapshot::human {n} {
    if {$n eq ""} {return Unknown}
    foreach unit {B KB MB GB TB PB} {
        if {$n < 1000} break
        set n [expr {$n/1000.0}]
    }
    return [format "%.3g %s" $n $unit]
}

# Estimate logical output, per-molecule final and write sizes, and peak space without reading coordinates.
# Structure text and sparse channels vary. Budget dense channels for the space warning.
proc ::portable_snapshot::estimate {path options seen} {
    variable loadSource
    lassign [plan_save $path $options $seen] s topology
    set existing 0
    if {$path ne "" && [file exists $path/manifest.tcldata]} {set existing [bytes_in $path]}
    set free [free_bytes [expr {$path eq "" ? [pwd] : [file dirname $path]}]]
    set write [expr {4096+[string bytelength $s]+8192*[llength [dict get $s catalog]]}]
    foreach f [concat [::portable_load::library_sources [file dirname $loadSource]] $loadSource] {incr write [file size $f]}
    set shared 0
    set extra 0
    set rows {}
    dict for {id e} [dict get $s molecules] {
        set m [dict get $e sourceMolid]
        set atoms [dict get $e atomCount]
        set frames [dict get $e sourceFrames]
        set count [llength $frames]
        set format [dict get [select_trajectory_export_format $m] format]
        if {[llength [frame_runs $frames]] > 1} {set format dcd}
        set stride [expr {$format eq "dcd" ? 12 : 48}]
        set n [expr {512+160*$atoms+$count*(129+$stride*$atoms)}]
        if {[dict exists $topology $id]} {incr n [file size [dict get $topology $id]]}
        incr extra [expr {(16+12*[dict get $options -validate])*$atoms*$count}]
        if {[llength [frame_runs $frames]] > 1} {incr extra [expr {12*$atoms*$count}]}
        incr write $n
        dict set rows $id [dict create live $m final $n write $n frames $count]
    }
    if {[dict exists $s preserved]} {
        dict for {id e} [dict get $s preserved] {
            set final [bytes_in [dict get $s origin root]/molecules/$id]
            set n $final
            if {[dict get $s link]} {incr shared $n; set n 0}
            incr write $n
            dict set rows $id [dict create live [dict get $s inherited $id live] final $final write $n frames [dict get $e frameCount]]
        }
    }
    set peak [expr {$write+$extra}]
    set warnings {}
    foreach d [dict get $s diagnostics] {lappend warnings [dict get $d message]}
    if {$free ne "" && $peak > $free} {lappend warnings "Available disk space may be insufficient."}
    return [dict create write $write existing $existing final [expr {$write+$shared}] free $free peak $peak molecules $rows warnings $warnings]
}

# Return the four requested summary lines followed by temporary space and caveats.
proc ::portable_snapshot::size_summary {estimate} {
    set lines {}
    foreach key {write existing final free peak} label {{Estimated data to write} {Existing bundle size} {Estimated bundle size after save} {Available disk space} {Estimated extra space including temporary files}} {
        lappend lines "$label    [human [dict get $estimate $key]]"
    }
    lappend lines "Approximate. Atom records, user values and filesystem copying can change these sizes."
    return [join [concat $lines [dict get $estimate warnings]] \n]
}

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

# Round display sizes to two significant figures, promoting units at the rounding boundary.
proc ::portable_snapshot::human {n} {
    if {$n eq ""} {return Unknown}
    foreach unit {B KB MB GB TB PB} {
        if {$n < 995} break
        set n [expr {$n/1000.0}]
    }
    if {$n >= 100} {set n [expr {10 * round($n / 10.0)}]}
    if {$n == 0 || $n >= 9.95 || $unit eq "B"} {return [format "%.0f %s" $n $unit]}
    return [format "%.1f %s" $n $unit]
}

# Estimate logical output, new writes and peak extra space without reading coordinate frames.
# Structure text and sparse channels vary. Budget dense channels for the space warning.
# An optional GUI capture avoids repeated capture and full source validation during edits.
proc ::portable_snapshot::estimate {path options seen {capture {}}} {
    variable loadSource
    # GUI estimates supply a capture and use lightweight source validation.
    set preview [expr {$capture ne ""}]
    lassign [plan_save $path $options $seen $capture $preview] s topology
    set existing 0
    if {$path ne "" && [file exists $path/manifest.tcldata]} {set existing [bytes_in $path]}
    set free [free_bytes [expr {$path eq "" ? [pwd] : [file dirname $path]}]]
    set write [expr {4096+[string bytelength $s]+8192*[llength [dict get $s catalog]]}]
    foreach f [concat [::portable_load::library_sources [file dirname $loadSource]] $loadSource] {incr write [file size $f]}
    set shared 0
    set extra 0
    set validationBytes 0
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
        incr extra [expr {16*$atoms*$count}]
        if {[dict get $options -validate]} {incr validationBytes [expr {12*$atoms*$count}]}
        if {[llength [frame_runs $frames]] > 1} {incr extra [expr {12*$atoms*$count}]}
        incr write $n
        dict set rows $id [dict create live $m write $n frames $count]
    }
    if {[dict exists $s preserved]} {
        dict for {id e} [dict get $s preserved] {
            set n [bytes_in [dict get $s origin root]/molecules/$id]
            if {[dict get $s link]} {incr shared $n; set n 0}
            incr write $n
            dict set rows $id [dict create live [dict get $s inherited $id live] write $n frames [dict get $e frameCount] preserved 1]
        }
    }
    set peak [expr {$write+$extra+$validationBytes}]
    set peakWithCopies [expr {$peak+$shared}]
    set warnings {}
    foreach d [dict get $s diagnostics] {lappend warnings [dict get $d message]}
    set spaceWarning {}
    if {$free ne "" && $peakWithCopies > $free} {
        set spaceWarning "Available disk space may be insufficient."
        if {$peak <= $free} {
            set spaceWarning "Available disk space may be insufficient if reused files have to be copied."
        }
        lappend warnings $spaceWarning
    }
    return [dict create write $write existing $existing final [expr {$write+$shared}] free $free peak $peak \
        peakWithCopies $peakWithCopies validationBytes $validationBytes molecules $rows diagnostics [dict get $s diagnostics] \
        spaceWarning $spaceWarning warnings $warnings partialSmoothing [dict get $s partialSmoothing]]
}

# Format the four size estimates shown together by both interfaces.
proc ::portable_snapshot::size_overview {estimate} {
    set lines {}
    foreach key {write existing final free} label {{Estimated data to write} {Existing bundle size} {Estimated bundle size after save} {Available disk space}} {
        lappend lines "$label    [human [dict get $estimate $key]]"
    }
    return [join $lines \n]
}

# Extend the size overview with peak temporary space and console diagnostics.
proc ::portable_snapshot::size_summary {estimate} {
    set lines [list [size_overview $estimate]]
    lappend lines "Estimated extra space including temporary files    [human [dict get $estimate peak]]"
    if {[dict get $estimate peakWithCopies] > [dict get $estimate peak]} {
        lappend lines "Estimated extra space if reused files must be copied    [human [dict get $estimate peakWithCopies]]"
    }
    lappend lines "Approximate. Atom records, user values and filesystem copying can change these sizes."
    return [join [concat $lines [dict get $estimate warnings]] \n]
}

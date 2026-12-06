# Associations are process-local and survive repeated sourcing.
namespace eval ::portable_snapshot {
    variable sessions
    variable latest
    variable stale
    if {![info exists stale]} {set stale {}}
    if {![info exists sessions]} {set sessions {}; set latest {}}
}

# Return a cheap change detector for immutable bundle files without reading trajectories.
proc ::portable_snapshot::signature {root} {
    set result {}
    foreach name [lsort [directory_entries $root]] {
        set path $root/$name
        file lstat $path st
        switch $st(type) {
            directory {dict set result $name [signature $path]}
            file {
                if {$name eq "manifest.tcldata"} {
                    dict set result $name [::portable_format::read_data $path]
                } else {
                    dict set result $name [list $st(dev) $st(ino) $st(size) $st(mtime)]
                }
            }
            default {error "Unexpected file type at $path"}
        }
    }
    return $result
}

# Compare live frame counts around animate delete, including abbreviated calls.
# Tcl supplies the result code and result on leave. Even a failed command can
# partially change a molecule, so invalidate only mappings that lost frames.
proc ::portable_snapshot::invalidate_deleted_frames {command args} {
    variable sessions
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
    variable frameDeletions
    foreach m $live {
        if {[dict exists $counts $m] && [molinfo $m get numframes] < [dict get $counts $m]} {
            dict incr frameDeletions $m
        }
    }
    dict for {root a} $sessions {
        dict for {id row} [dict get $a rows] {
            set m [dict get $row live]
            if {$m in $live && [dict exists $counts $m] && [molinfo $m get numframes] < [dict get $counts $m]} {
                dict set sessions $root rows $id frameMapInvalid 1
            }
        }
    }
}

# Record each planned export molecule's frame count and observed deletion generation.
proc ::portable_snapshot::export_frame_state {molecules} {
    variable frameDeletions
    if {![info exists frameDeletions]} {set frameDeletions {}}
    set state {}
    dict for {id entry} $molecules {
        set m [dict get $entry sourceMolid]
        if {$m ni [molinfo list]} {error "Molecule $m was removed during export."}
        set generation 0
        if {[dict exists $frameDeletions $m]} {set generation [dict get $frameDeletions $m]}
        dict set state $m [list [molinfo $m get numframes] $generation]
    }
    return $state
}

# Replace the earlier entry-only observer when re-sourcing in an active session.
proc ::portable_snapshot::watch_frame_deletions {} {
    if {![llength [info commands ::animate]]} return
    set hook ::portable_snapshot::invalidate_deleted_frames
    foreach trace [trace info execution ::animate] {
        lassign $trace operations callback
        if {$callback eq $hook} {trace remove execution ::animate $operations $hook}
    }
    trace add execution ::animate {enter leave} $hook
}

# Remember successful save/load identities, including the live frame at each stored index.
# For loads, compare the exact signature being registered with the preflight signature.
proc ::portable_snapshot::associate {root rows views {expected {}}} {
    variable sessions
    variable latest
    set root [file normalize $root]
    dict for {id row} $rows {
        set m [dict get $row live]
        if {$m ne "" && ![dict exists $row liveFrameCount]} {
            dict set rows $id liveFrameCount [molinfo $m get numframes]
        }
    }
    set current [signature $root]
    if {$expected ne "" && $current ne $expected} {
        error "The bundle changed during loading. Reload it before reusing molecular data."
    }
    dict set sessions $root [dict create root $root signature $current rows $rows views $views]
    variable stale
    dict unset stale $root
    set latest $root
}

# Remember an unsafe association until a successful save or load replaces it.
proc ::portable_snapshot::forget_bundle {root} {
    variable sessions
    variable latest
    variable stale
    dict set stale $root 1
    dict unset sessions $root
    if {$latest eq $root} {set latest {}}
}

# Register loaded frames in their new local order, independent of the original source indices.
# Pass the preflight signature to registration to detect concurrent replacement.
proc ::portable_snapshot::loaded {root manifest mapping {views {}} {expected {}}} {
    set rows {}
    dict for {id m} $mapping {
        set e [dict get $manifest molecules $id]
        dict set rows $id [dict create live $m frames [frame_indices [dict remove $e sourceFrames]]]
    }
    associate $root $rows $views $expected
    if {[llength [info commands ::portable_ui::forget]]} {::portable_ui::forget}
}

# Register newly written frames and preserve associations inherited during incremental saving.
proc ::portable_snapshot::saved {root scene} {
    set rows {}
    if {[dict exists $scene inherited]} {set rows [dict get $scene inherited]}
    dict for {id e} [dict get $scene molecules] {
        dict set rows $id [dict create live [dict get $e sourceMolid] frames [frame_indices $e]]
    }
    set views {}
    foreach id [dict keys [dict get $scene views]] {
        if {$id ne "current"} {dict set views $id $id}
    }
    associate $root $rows $views
}

# Resolve an associated destination, or the active source for an independent copy.
# Refuse stale identities and classify deleted molecules as bundle-only.
proc ::portable_snapshot::association {destination {copy 0}} {
    variable sessions
    variable latest
    set root [file normalize $destination]
    if {![dict exists $sessions $root] && $copy} {set root $latest}
    if {![dict exists $sessions $root]} {return {}}
    set a [dict get $sessions $root]
    if {[catch {signature $root} sig] || $sig ne [dict get $a signature]} {
        variable stale
        dict set stale $root 1
        dict unset sessions $root
        error "Bundle changed outside this session. Reload before reusing molecular data."
    }
    set live [molinfo list]
    dict for {id row} [dict get $a rows] {
        set m [dict get $row live]
        if {$m ni $live} {
            dict set a rows $id live {}
        } elseif {[dict exists $row liveFrameCount] && [molinfo $m get numframes] < [dict get $row liveFrameCount]} {
            dict set a rows $id frameMapInvalid 1
            dict set sessions $root rows $id frameMapInvalid 1
        }
    }
    return $a
}

# Forget deleted native views so a recycled numeric ID cannot inherit their associations.
proc ::portable_snapshot::forget_view {key} {
    variable sessions
    dict for {root a} $sessions {
        if {$key eq ""} {
            dict set sessions $root views {}
        } elseif {[regexp {^([0-9]+),mols$} $key -> n]} {
            dict unset sessions $root views viewmaster:$n
        }
    }
}

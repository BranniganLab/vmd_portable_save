# Associations are process-local and survive repeated sourcing.
namespace eval ::portable_snapshot {
    variable sessions
    variable latest
    variable stale
    if {![info exists stale]} {set stale {}}
    if {![info exists sessions]} {set sessions {}; set latest {}}
}

# Return the shared bundle signature for session and publication checks.
proc ::portable_snapshot::signature {root} {
    tailcall ::portable_format::signature $root
}

# Observe animate deletion and invalidate session mappings for affected molecules.
proc ::portable_snapshot::invalidate_deleted_frames {command args} {
    invalidate_frame_mappings [::portable_common::deleted_frames $command {*}$args]
}

# Invalidate reusable frame maps for molecules whose trajectory was reindexed.
proc ::portable_snapshot::invalidate_frame_mappings {changed} {
    variable sessions
    if {![llength $changed]} return
    dict for {root a} $sessions {
        dict for {id row} [dict get $a rows] {
            if {[dict get $row live] in $changed} {
                dict set sessions $root rows $id frameMapInvalid 1
            }
        }
    }
}

# Track every live frame mapping that publication will register, including reused data.
proc ::portable_snapshot::export_frame_state {scene} {
    set live {}
    dict for {id entry} [dict get $scene molecules] {
        lappend live [dict get $entry sourceMolid]
    }
    if {[dict exists $scene inherited]} {
        dict for {id row} [dict get $scene inherited] {
            set m [dict get $row live]
            if {$m ne ""} {lappend live $m}
        }
    }
    set state {}
    foreach m $live {
        if {$m ni [molinfo list]} {error "Molecule $m was removed during export."}
        dict set state $m [::portable_common::frame_state $m]
    }
    return $state
}

# Replace standalone or earlier integration observers without resetting deletion generations.
proc ::portable_snapshot::watch_frame_deletions {} {
    if {![llength [info commands ::animate]]} return
    set hook ::portable_snapshot::invalidate_deleted_frames
    foreach trace [trace info execution ::animate] {
        lassign $trace operations callback
        if {$callback eq $hook || $callback eq "::portable_common::deleted_frames"} {trace remove execution ::animate $operations $callback}
    }
    trace add execution ::animate {enter leave} $hook
    set logTrace {write ::portable_common::logged_frame_deletion}
    if {$logTrace ni [trace info variable ::vmd_logfile]} {
        trace add variable ::vmd_logfile {*}$logTrace
    }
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
        ::portable_common::fail DATA "The bundle changed during loading. Load it again."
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
    variable stale
    if {![dict exists $sessions $root] && ![dict exists $stale $root] && $copy} {set root $latest}
    if {[dict exists $sessions $root]} {
        set a [dict get $sessions $root]
        if {[catch {signature $root} sig] || $sig ne [dict get $a signature]} {
            dict set stale $root 1
            dict unset sessions $root
        }
    }
    if {[dict exists $stale $root]} {
        error "Bundle association is stale: $root. Reload it before updating it, or save the live scene to a new directory."
    }
    if {![dict exists $sessions $root]} {return {}}
    set live [molinfo list]
    dict for {id row} [dict get $a rows] {
        set m [dict get $row live]
        if {$m ni $live} {
            # Preserve the original identity only for matching thumbnail membership.
            if {$m ne ""} {dict set a rows $id formerLive $m}
            dict set a rows $id live {}
        } elseif {[dict exists $row liveFrameCount] && [molinfo $m get numframes] < [dict get $row liveFrameCount]} {
            dict set a rows $id frameMapInvalid 1
            dict set sessions $root rows $id frameMapInvalid 1
        }
    }
    return $a
}

# Forget native view links on deletion or explicit replacement. An empty key clears all links.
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

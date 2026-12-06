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

# Invalidate stored frame indices before VMD deletes frames from a live molecule.
# An omitted molecule ID targets the top molecule. Abbreviated animate subcommands are accepted.
proc ::portable_snapshot::invalidate_deleted_frames {command operation} {
    variable sessions
    set subcommand [lindex $command 1]
    if {$subcommand eq "" || ![string match ${subcommand}* delete]} return
    set target top
    foreach {key value} [lrange $command 2 end] {
        if {$key in {beg end skip}} continue
        set target $key
        break
    }
    if {$target eq "top"} {set target [molinfo top]}
    dict for {root a} $sessions {
        dict for {id row} [dict get $a rows] {
            if {[dict get $row live] eq $target} {
                dict set sessions $root rows $id frameMapInvalid 1
            }
        }
    }
}

# Install the frame deletion observer once when running in VMD.
proc ::portable_snapshot::watch_frame_deletions {} {
    set hook ::portable_snapshot::invalidate_deleted_frames
    if {[llength [info commands ::animate]] && [list enter $hook] ni [trace info execution ::animate]} {
        trace add execution ::animate enter $hook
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

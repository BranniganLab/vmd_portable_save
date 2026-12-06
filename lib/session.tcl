# Associations are process-local and survive repeated sourcing.
namespace eval ::portable_snapshot {
    variable sessions
    variable latest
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

# Remember successful save/load identities, including the live frame at each stored index.
proc ::portable_snapshot::associate {root rows views} {
    variable sessions
    variable latest
    set root [file normalize $root]
    dict set sessions $root [dict create root $root signature [signature $root] rows $rows views $views]
    set latest $root
}

# Discard an association after publication if registration could not complete.
proc ::portable_snapshot::forget_bundle {root} {
    variable sessions
    variable latest
    dict unset sessions $root
    if {$latest eq $root} {set latest {}}
}

# Register loaded frames in their new local order, independent of the original source indices.
proc ::portable_snapshot::loaded {root manifest mapping {views {}}} {
    set rows {}
    dict for {id m} $mapping {
        set e [dict get $manifest molecules $id]
        dict set rows $id [dict create live $m frames [frame_indices [dict remove $e sourceFrames]]]
    }
    associate $root $rows $views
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
        dict unset sessions $root
        error "Bundle changed outside this session. Reload before reusing molecular data."
    }
    set live [molinfo list]
    dict for {id row} [dict get $a rows] {
        if {[dict get $row live] ni $live} {dict set a rows $id live {}}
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

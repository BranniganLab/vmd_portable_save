# Translate local molecule keys without overwriting entries when two IDs swap.
proc ::portable_snapshot::rekey {records names} {
    set out {}
    dict for {id value} $records {dict set out [dict get $names $id] $value}
    return $out
}

# Preserve associated IDs and reserve deleted IDs while assigning new molecules.
proc ::portable_snapshot::align_ids {scene rows} {
    set live {}
    dict for {id row} $rows {dict set live [dict get $row live] $id}
    set names {}
    set n 0
    dict for {id entry} [dict get $scene molecules] {
        set m [dict get $entry sourceMolid]
        if {[dict exists $live $m]} {
            dict set names $id [dict get $live $m]
        } else {
            while {[dict exists $rows m$n]} {incr n}
            dict set names $id m$n
            incr n
        }
    }
    dict set scene molecules [rekey [dict get $scene molecules] $names]
    dict for {v view} [dict get $scene views] {
        dict set scene views $v molecules [rekey [dict get $view molecules] $names]
    }
    if {[dict exists $scene shared graphics]} {
        dict set scene shared graphics [rekey [dict get $scene shared graphics] $names]
    }
    if {[dict exists $scene shared labels]} {
        set labels {}
        foreach label [dict get $scene shared labels] {
            set refs {}
            foreach ref [dict get $label atoms] {
                lassign $ref id atom
                lappend refs [list [dict get $names $id] $atom]
            }
            lappend labels [dict replace $label atoms $refs]
        }
        dict set scene shared labels $labels
    }
    return $scene
}

# Map live frames into an immutable trajectory. Reject missing frames before writing.
proc ::portable_snapshot::reuse_frames {sceneVar id row old} {
    upvar 1 $sceneVar s
    set m [dict get $row live]
    if {[dict exists $row frameMapInvalid]} {
        return -code error -errorcode [list PORTABLE_SNAPSHOT MISSING_FRAME $m] \
            "Frames were removed from molecule $m. Export its data again to preserve the correct view frames."
    }
    if {[dict get $s molecules $id atomCount] != [dict get $old atomCount]} {
        error "Atom count changed for molecule $m. Export its data again."
    }
    map_view_frames s $id [dict get $row frames]
    dict unset s molecules $id
}

# Read only the records needed to estimate retained molecules and affected views.
# The association already checked the manifest and inventory signature. Publication
# always validates the full bundle independently of these preview records.
proc ::portable_snapshot::preview_records {association} {
    set manifest [dict get $association signature manifest.tcldata]
    set result [dict create manifest $manifest]
    dict for {id row} [dict get $association rows] {
        if {[dict get $row live] ne ""} continue
        set root [dict get $association root]
        set index 0
        foreach entry [dict get $manifest views] {
            set path [::portable_format::resolve_configuration_file $root [dict get $entry file] views/v$index.tcldata]
            dict set result views [dict get $entry id] [::portable_format::read_data $path]
            incr index
        }
        set path [::portable_format::resolve_configuration_file $root [dict get $manifest shared] shared.tcldata]
        dict set result shared [::portable_format::read_data $path]
        break
    }
    return $result
}

# Restore labels involving unloaded retained molecules when every referenced atom
# survives. Live labels take precedence over stored labels on the same atoms.
proc ::portable_snapshot::retain_labels {sceneVar old} {
    upvar 1 $sceneVar scene
    if {![dict exists $old shared labels] || ![dict exists $scene preserved]} return
    set shared [dict get $scene shared]
    set molecules [dict merge [dict get $scene molecules] [dict get $scene preserved]]
    set seen {}
    if {[dict exists $shared labels]} {
        foreach label [dict get $shared labels] {
            dict set seen [dict get $label category] [dict get $label atoms] 1
        }
    }
    foreach label [dict get $old shared labels] {
        set category [dict get $label category]
        set atoms [dict get $label atoms]
        if {[dict exists $seen $category $atoms]} continue
        set retained 0
        foreach ref $atoms {
            lassign $ref id atom
            if {![dict exists $molecules $id] || $atom >= [dict get $molecules $id atomCount]} {
                set retained 0
                break
            }
            if {[dict exists $scene inherited $id] && [dict get $scene inherited $id live] eq ""} {
                set retained 1
            }
        }
        if {$retained} {
            dict lappend shared labels $label
            dict set seen $category $atoms 1
        }
    }
    dict set scene shared $shared
}

# Merge associated records into a live capture. Only interactive previews may
# skip molecular validation. Only newly exported molecules remain in molecules.
proc ::portable_snapshot::plan_incremental {s destination options seen {preview 0}} {
    set reuse [dict get $options -reuse]
    set retain [dict get $options -retain]
    set remove [dict get $options -remove]
    set requested [concat $reuse $retain $remove]
    set source [dict get $options -from]
    if {$source eq ""} {set source $destination}
    set a [association $source [expr {[llength $requested] && [dict get $options -from] eq ""}]]
    if {$a eq "" && ([llength $requested] || [dict get $options -from] ne "")} {
        error "Save or load the source bundle in this session before reusing its data."
    }
    foreach k {title description} {dict set s $k [dict get $options -$k]}
    if {$a eq ""} {return $s}
    set root [dict get $a root]
    if {$preview} {set old [preview_records $a]} else {set old [validate_configuration_records $root]}
    set manifest [dict get $old manifest]
    foreach k {title description} {
        if {"-$k" ni $seen && [dict exists $manifest metadata $k]} {dict set s $k [dict get $manifest metadata $k]}
    }
    set rows [dict get $a rows]
    set s [align_ids $s $rows]
    dict set s origin $a
    dict set s link [expr {$root eq [file normalize $destination]}]
    set handled {}
    dict for {id row} $rows {
        set m [dict get $row live]
        set entry [dict get $manifest molecules $id]
        if {$m ne ""} {
            if {[dict exists $s molecules $id]} {
                if {$m ni $reuse} continue
                reuse_frames s $id $row $entry
            } else {
                dict lappend s diagnostics [dict create code RETAINED subject $id action warn \
                    message "Kept saved data for molecule $m, which is outside the exported views."]
            }
            if {$m in $reuse} {lappend handled $m}
        } else {
            if {$id in $retain} {lappend handled $id}
            if {$id in $remove} {
                if {$id in $retain} {error "Cannot both retain and remove $id"}
                lappend handled $id
            }
            dict for {v original} [dict get $a views] {
                if {![dict exists $s views $v] || ![dict exists $old views $original molecules $id]} continue
                if {$id in $remove} {
                    dict set s invalidThumb $v 1
                    dict lappend s diagnostics [dict create code REMOVED subject $v action warn message "Removed $id from $v."]
                } else {
                    dict set s views $v molecules $id [dict get $old views $original molecules $id]
                }
            }
            if {$id in $remove} continue
            if {[dict exists $old shared graphics $id]} {
                dict set s shared graphics $id [dict get $old shared graphics $id]
            }
        }
        if {[dict get $manifest version] == 2 && [dict get $entry atomCount]} {
            dict set entry channelsEncoding dense
        }
        dict set s inherited $id $row
        dict set s preserved $id $entry
    }
    retain_labels s $old
    if {[lsort $handled] ne [lsort $requested]} {error "Invalid or repeated molecule action. Check portable_save -molecules."}
    dict for {v view} [dict get $s views] {
        set visible 0
        dict for {id state} [dict get $view molecules] {if {[dict get $state displayed]} {set visible 1}}
        if {!$visible} {dict lappend s diagnostics [dict create code EMPTY subject $v action warn message "View $v has no visible molecules. Kept the view."]}
    }
    return $s
}

# Stage immutable validated files. Independent copies must never share writable inodes.
proc ::portable_snapshot::stage_preserved {stage scene} {
    if {![dict exists $scene preserved]} {return {}}
    set root [dict get $scene origin root]
    dict for {id entry} [dict get $scene preserved] {
        if {![dict get $entry atomCount]} continue
        ::portable_common::progress "Preserving molecule $id"
        set folder $root/molecules/$id
        file mkdir $stage/molecules/$id
        foreach name [directory_entries $folder] {
            set target $stage/molecules/$id/$name
            if {[dict get $scene link] && ![catch {file link -hard $target $folder/$name}]} continue
            file copy -- $folder/$name $target
        }
    }
    return [dict get $scene preserved]
}

# Build the same export plan for estimation and publication without modifying the destination.
# A supplied GUI capture selects lightweight preview planning only.
proc ::portable_snapshot::plan_save {destination options seen {s {}}} {
    set preview [expr {$s ne ""}]
    if {!$preview} {set s [capture_views [dict get $options -views]]}
    set s [plan_incremental $s $destination $options $seen $preview]
    set s [select_export_frames $s $options $seen]
    set paths [plan_topology s $options]
    return [list $s $paths]
}

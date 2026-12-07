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
        if {[dict get $row live] ne "" && [dict get $manifest molecules $id atomCount]} continue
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

# Collect saved macro definitions in dependency order. Quoted selection values
# are literals. Match whole unquoted tokens against the stored macro dictionary.
# Reject conflicting live definitions and cycles before publishing either version.
proc ::portable_snapshot::retain_macros {selection stored live neededVar {ancestors {}}} {
    upvar 1 $neededVar needed
    foreach name [regexp -all -inline {"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^()\s"']+} $selection] {
        if {![dict exists $stored $name] || [dict exists $needed $name]} continue
        if {$name in $ancestors} {error "Circular retained selection macro '$name'."}
        set definition [dict get $stored $name]
        if {[dict exists $live $name] && [dict get $live $name] ne $definition} {
            error "Retained selection macro '$name' differs from the live definition. Rename the live macro or restore the stored definition before saving."
        }
        retain_macros $definition $stored $live needed [linsert $ancestors end $name]
        dict set needed $name $definition
    }
}

# Return whether the live material satisfies each stored property. Treat
# equivalent numeric spellings alike, including the emission RGB components.
proc ::portable_snapshot::material_matches {stored live} {
    dict for {property value} $stored {
        if {![dict exists $live $property]} {return 0}
        set actual [dict get $live $property]
        if {$actual eq $value} continue
        if {$property eq "emission"} {
            if {[llength $value] != [llength $actual]} {return 0}
            foreach wanted $value component $actual {
                if {$wanted != $component} {return 0}
            }
        } elseif {$value != $actual} {
            return 0
        }
    }
    return 1
}

# Carry forward materials used by retained representations and graphics and
# macros used by their selections. Shared names must resolve consistently.
proc ::portable_snapshot::retain_dependencies {sceneVar old id} {
    upvar 1 $sceneVar scene
    set stored [dict get $old shared]
    set live [dict get $scene shared selectionMacros]
    set needed {}
    set materials {}
    dict for {v view} [dict get $scene views] {
        if {![dict exists $view molecules $id]} continue
        foreach rep [dict get $view molecules $id reps] {
            lappend materials [dict get $rep material]
            retain_macros [dict get $rep selection] [dict get $stored selectionMacros] $live needed
        }
    }
    if {[dict exists $stored graphics $id]} {
        foreach command [dict get $stored graphics $id] {
            if {[lindex $command 0] eq "material"} {lappend materials [lindex $command 1]}
        }
    }
    foreach name [lsort -unique $materials] {
        if {![dict exists $stored materials $name]} {
            if {[dict exists $scene shared materials $name]} continue
            error "Retained molecule $id needs unavailable material '$name'."
        }
        set definition [dict get $stored materials $name]
        if {[dict exists $scene shared materials $name]} {
            if {![material_matches $definition [dict get $scene shared materials $name]]} {
                error "Retained material '$name' differs from the live definition. Rename the live material or restore the stored definition before saving."
            }
        } else {
            dict set scene shared materials $name $definition
        }
    }
    dict set scene shared selectionMacros [dict merge $needed $live]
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
    # An explicit copy source must not bypass a detected change at the destination.
    if {[file normalize $source] ne [file normalize $destination]} {association $destination}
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
                if {![dict get $entry atomCount]} {
                    retain_dependencies s $old $id
                    dict set s shared graphics $id [dict get $old shared graphics $id]
                }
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
            retain_dependencies s $old $id
            if {[dict exists $old shared graphics $id]} {
                dict set s shared graphics $id [dict get $old shared graphics $id]
            }
        }
        if {[dict get $manifest version] == 2 && [dict get $entry atomCount]} {
            if {[dict get $entry frameCount] == 0} {
                dict set entry channelsEncoding zero
                dict unset entry channels
            } else {
                dict set entry channelsEncoding dense
            }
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

# Stage immutable validated files, skipping legacy empty channels removed from
# the manifest. Independent copies must never share writable inodes.
proc ::portable_snapshot::stage_preserved {stage scene} {
    if {![dict exists $scene preserved]} {return {}}
    set root [dict get $scene origin root]
    dict for {id entry} [dict get $scene preserved] {
        if {![dict get $entry atomCount]} continue
        ::portable_common::progress "Preserving molecule $id"
        set folder $root/molecules/$id
        file mkdir $stage/molecules/$id
        foreach name [directory_entries $folder] {
            if {$name eq "channels.bin" && ![dict exists $entry channels]} continue
            set target $stage/molecules/$id/$name
            if {[dict get $scene link] && ![catch {file link -hard $target $folder/$name}]} continue
            file copy -- $folder/$name $target
        }
    }
    return [dict get $scene preserved]
}

# Report whether a visible smoothed representation will have only part of its live trajectory.
proc ::portable_snapshot::partial_smoothing {scene} {
    set partial {}
    dict for {id entry} [dict get $scene molecules] {
        if {[llength [dict get $entry sourceFrames]] < [dict get $entry frameCount]} {
            dict set partial $id 1
        }
    }
    if {[dict exists $scene preserved]} {
        dict for {id entry} [dict get $scene preserved] {
            set molid [dict get $scene inherited $id live]
            if {$molid ne "" && [dict get $entry frameCount] < [molinfo $molid get numframes]} {
                dict set partial $id 1
            }
        }
    }
    dict for {view record} [dict get $scene views] {
        dict for {id state} [dict get $record molecules] {
            if {![dict exists $partial $id] || ![dict get $state displayed]} continue
            foreach rep [dict get $state reps] {
                if {[dict get $rep enabled] && [dict get $rep smoothing] > 0} {return 1}
            }
        }
    }
    return 0
}

# Return {scene topologyPaths} without writing to the destination.
# The scene's molecules are fresh exports. Optional preserved records reference
# saved molecular data, and inherited records map those entries to live molecules.
# Pass a precomputed capture to avoid recapturing views. Preview mode reads only
# the source records needed for an estimate, while saving validates the full source.
proc ::portable_snapshot::plan_save {destination options seen {capture {}} {preview 0}} {
    if {$capture eq ""} {set capture [capture_views [dict get $options -views]]}
    set scene [plan_incremental $capture $destination $options $seen $preview]
    set scene [select_export_frames $scene $options $seen]
    set paths [plan_topology scene $options $preview]
    dict set scene partialSmoothing [partial_smoothing $scene]
    return [list $scene $paths]
}

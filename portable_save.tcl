# Scene capture and molecular record export for portable snapshots.
namespace eval ::portable_snapshot {
    variable restoreSource [file join [file dirname [file normalize [info script]]] restore.tcl]
}

# Return inclusion metadata, current view, shared settings, and omission diagnostics.
# Read the live VMD scene without changing it. Unsupported rep dependencies raise an error.
proc ::portable_snapshot::capture_current {} {
    set snapshot [capture_views current]
    dict set snapshot view [dict get $snapshot views current]
    return [dict remove $snapshot catalog views]
}

# Read live molecule state keyed by VMD ID, including hidden states needed for a view union.
proc ::portable_snapshot::capture_live {} {
    set viewMolecules {}
    set diagnostics {}
    set planeCount [mol clipplane num]
    foreach molid [molinfo list] {
        lassign [molinfo $molid get {
            numatoms displayed fixed active frame numreps numvolumedata
        }] atomCount displayed fixed active frame repCount volumeCount

        if {[llength [graphics $molid list]]} {
            lappend diagnostics [omission GRAPHICS $molid "Custom graphics on molecule $molid"]
        }
        if {$volumeCount > 0} {
            lappend diagnostics [omission VOLUME $molid "Volumetric data on molecule $molid"]
        }
        if {$atomCount == 0 && $volumeCount == 0} {
            continue
        }
        set reps {}
        for {set rep 0} {$rep < $repCount} {incr rep} {
            lappend reps [capture_rep $molid $rep [mol showrep $molid $rep] $planeCount]
        }
        set transforms [molinfo $molid get {
            rotate_matrix center_matrix scale_matrix global_matrix
        }]
        dict set viewMolecules $molid [dict create displayed $displayed fixed $fixed \
            active $active frame $frame transforms $transforms reps $reps]
    }

    foreach category {Atoms Bonds Angles Dihedrals Springs} {
        if {[llength [label list $category]]} {
            lappend diagnostics [omission LABELS $category "Measurement labels in $category"]
        }
    }

    return [dict create molecules $viewMolecules colors [capture_colors] diagnostics $diagnostics]
}

# Build an omission diagnostic from a code, affected subject, and description.
proc ::portable_snapshot::omission {code subject description} {
    return [dict create code $code subject $subject action omit \
        message "$description omitted from the snapshot."]
}

# Read one indexed rep using its known visibility and the available plane count.
proc ::portable_snapshot::capture_rep {molid rep enabled planeCount} {
    lassign [molinfo $molid get [list [list rep $rep] [list selection $rep] \
        [list color $rep] [list material $rep]]] style selection coloring material

    set planes {}
    for {set plane 0} {$plane < $planeCount} {incr plane} {
        foreach property {center normal color status} {
            dict set planes $plane $property [mol clipplane $property $plane $rep $molid]
        }
    }
    return [dict create style $style selection $selection color $coloring material $material \
        enabled $enabled periodicDirections [mol showperiodic $molid $rep] \
        periodicImages [mol numperiodic $molid $rep] selectionUpdate [mol selupdate $rep $molid] \
        colorUpdate [mol colupdate $rep $molid] scaleRange [mol scaleminmax $molid $rep] \
        smoothing [mol smoothrep $molid $rep] drawFrames [mol drawframes $molid $rep] \
        clipPlanes $planes]
}

# Reject a retained representation that needs excluded molecular data.
proc ::portable_snapshot::check_rep_dependency {molid rep style coloring} {
    if {[string tolower [lindex $style 0]] in {isosurface volumeslice volumesurface fieldlines orbital} ||
        [string tolower [lindex $coloring 0]] eq "volume"} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} \
            "Molecule $molid representation $rep ($style, $coloring) requires excluded volumetric or orbital data."
    }
}

# Return current color assignments, named RGB values, and color scale settings.
proc ::portable_snapshot::capture_colors {} {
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
    return [dict create assignments $assignments rgb $rgb scale $scale]
}

# Read global materials, display settings, lights, and selection macros.
# Raise a capability error if VMD returns an unknown material settings layout.
proc ::portable_snapshot::capture_shared {} {
    set materials {}
    set properties {ambient specular diffuse shininess mirror opacity outline outlinewidth transmode}
    foreach name [material list] {
        set values [material settings $name]
        if {[llength $values] != [llength $properties]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} \
                "Unsupported VMD material settings layout for $name."
        }
        foreach property $properties value $values {
            dict set materials $name $property $value
        }
    }

    set display {}
    foreach setting {
        eyesep focallength height distance projection nearclip farclip
        depthcue cuestart cueend cuedensity cuemode shadows ambientocclusion
        aoambient aodirect dof dof_fnumber dof_focaldist backgroundgradient antialias
    } {
        dict set display $setting [display get $setting]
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

# Write molecular records into a private staging directory with no molecules entry.
# Return manifest-ready molecule metadata. Remove the new subtree on export failure.
proc ::portable_snapshot::export_molecules {stage molecules} {
    set root [file join $stage molecules]
    if {![file isdirectory $stage] || ![catch {file lstat $root info}]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} \
            "Export requires an existing private staging directory without a molecules entry: $stage"
    }
    dict for {id entry} $molecules {
        if {![regexp {^m(0|[1-9][0-9]*)$} $id]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DATA} "Invalid molecule ID: $id"
        }
    }

    set manifest {}
    if {[dict size $molecules] == 0} {
        return $manifest
    }
    try {
        file mkdir $root
        dict for {id entry} $molecules {
            set folder [file join $root $id]
            file mkdir $folder
            export_molecule $folder $entry
            set record [dict remove $entry sourceMolid]
            foreach field {atoms bonds frames cells} {
                dict set record $field molecules/$id/$field.tcldata
            }
            dict set manifest $id $record
        }
    } on error {message options} {
        if {[catch {file delete -force -- $root} cleanup]} {
            append message "\nCould not remove staged molecular data: $cleanup"
        }
        return -options $options $message
    }
    return $manifest
}

# Open a new UTF-8 record file, run the caller's writer with its channel, then close it.
proc ::portable_snapshot::with_record_file {path channelVar body} {
    upvar 1 $channelVar channel
    set channel [open $path {WRONLY CREAT EXCL}]
    try {
        fconfigure $channel -encoding utf-8 -translation lf
        uplevel 1 $body
    } finally {
        close $channel
    }
}

# Export one captured molecule in atom and frame order. Always release the selection
# and restore the original active frame after querying frame-local cell values.
proc ::portable_snapshot::export_molecule {folder entry} {
    set molid [dict get $entry sourceMolid]
    set atomCount [dict get $entry atomCount]
    set frameCount [dict get $entry frameCount]
    lassign [molinfo $molid get {numatoms numframes frame}] liveAtoms liveFrames originalFrame
    if {$liveAtoms != $atomCount || $liveFrames != $frameCount} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DATA} \
            "Atom or frame count changed for molecule $molid since scene capture."
    }
    set atomFields {name type element atomicnumber resname resid insertion chain segname altloc occupancy beta mass charge radius}
    set cellFields {a b c alpha beta gamma}
    set selection [atomselect $molid all]
    try {
        with_record_file [file join $folder atoms.tcldata] atoms {
            puts $atoms [dict create fields $atomFields rows [$selection get $atomFields]]
        }
        with_record_file [file join $folder bonds.tcldata] bonds {
            set rows {}
            foreach neighbors [$selection getbonds] orders [$selection getbondorders] \
                types [$selection getbondtypes] {
                set row {}
                foreach neighbor $neighbors order $orders type $types {
                    lappend row [list $neighbor $order $type]
                }
                lappend rows $row
            }
            puts $bonds $rows
        }
        with_record_file [file join $folder frames.tcldata] frames {
            with_record_file [file join $folder cells.tcldata] cells {
                for {set frame 0} {$frame < $frameCount} {incr frame} {
                    $selection frame $frame
                    puts $frames [$selection get {x y z user user2 user3 user4}]
                    if {$frame != [molinfo $molid get frame]} {
                        molinfo $molid set frame $frame
                    }
                    puts $cells [molinfo $molid get $cellFields]
                }
            }
        }
    } finally {
        try {
            if {[molinfo $molid get frame] != $originalFrame} {
                molinfo $molid set frame $originalFrame
            }
        } finally {
            $selection delete
        }
    }
}

# Stage a current-only capture using the same writer as multi-view exports.
proc ::portable_snapshot::stage_current {stage snapshot {topologyPaths {}}} {
    dict set snapshot catalog {{id current note {}}}
    dict set snapshot views current [dict get $snapshot view]
    stage_views $stage $snapshot $topologyPaths
}

# Write an ordered view catalog in an empty private stage. Optional topology paths are
# keyed by bundle-local molecule ID. The caller owns cleanup and publication.
proc ::portable_snapshot::stage_views {stage snapshot {topologyPaths {}}} {
    variable restoreSource
    if {![file isdirectory $stage] || [llength [lsearch -all -inline -not -regexp \
        [glob -nocomplain -tails -directory $stage * .*] {^\.\.?$}]]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} \
            "Expected an empty private staging directory: $stage"
    }
    set included [dict get $snapshot molecules]
    set topologyTypes {}
    dict for {id path} $topologyPaths {
        switch -nocase -- [file extension $path] {
            .psf {set type psf}
            .prmtop - .parm7 {set type parm7}
            .tpr {set type tpr}
            default {
                return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                    "Unsupported topology file extension for $id: $path"
            }
        }
        dict set topologyTypes $id $type
        if {![dict exists $included $id] || ![file isfile $path] || ![file readable $path]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DATA} "Invalid topology file for $id: $path"
        }
    }
    set molecules [export_molecules $stage $included]
    dict for {id path} $topologyPaths {
        set type [dict get $topologyTypes $id]
        set relative molecules/$id/structure.$type
        file copy -- $path [file join $stage $relative]
        dict set molecules $id topology [dict create type $type file $relative]
    }
    file mkdir [file join $stage views]
    set catalog {}
    set index 0
    foreach entry [dict get $snapshot catalog] {
        set id [dict get $entry id]
        set relative views/v$index.tcldata
        with_record_file [file join $stage $relative] channel {
            puts $channel [dict get $snapshot views $id]
        }
        dict set entry file $relative
        lappend catalog $entry
        incr index
    }
    with_record_file [file join $stage shared.tcldata] channel {
        puts $channel [dict get $snapshot shared]
    }
    with_record_file [file join $stage manifest.tcldata] channel {
        puts $channel [dict create owner portable-vmd-snapshot version 1 initialView [dict get [lindex $catalog 0] id] \
            molecules $molecules views $catalog \
            shared shared.tcldata diagnostics [dict get $snapshot diagnostics]]
    }
    file copy -- $restoreSource [file join $stage restore.tcl]
}

# Remember the exact VMD IDs for a view saved while this adapter is watching.
proc ::portable_snapshot::remember_view_slots {command code result operation} {
    variable viewSlots
    if {$code == 0 && [info exists ::ViewMaster::current_view]} {
        set id $::ViewMaster::current_view
        if {[info exists ::ViewMaster::states($id,frames)]} {
            dict set viewSlots $id [molinfo list]
        }
    }
}

# Drop identity evidence when positional records are replaced or removed.
proc ::portable_snapshot::invalidate_view_slots {arrayName key operation} {
    variable viewSlots
    if {$key eq ""} {
        set viewSlots {}
    } elseif {[regexp {^([^,]+),(mols|reps|frames)$} $key -> id]} {
        dict unset viewSlots $id
    }
}

# Observe saves and positional record changes without modifying ViewMaster data.
proc ::portable_snapshot::watch_viewmaster {} {
    variable viewSlots
    if {![info exists viewSlots]} {
        set viewSlots {}
    }
    if {[package provide ViewMaster] ne "2.6" ||
        ![llength [info commands ::ViewMaster::do_save]]} {
        return
    }
    set saveHook ::portable_snapshot::remember_view_slots
    if {[list leave $saveHook] ni [trace info execution ::ViewMaster::do_save]} {
        trace add execution ::ViewMaster::do_save leave $saveHook
    }
    set invalidationHook ::portable_snapshot::invalidate_view_slots
    if {[list {write unset} $invalidationHook] ni [trace info variable ::ViewMaster::states]} {
        trace add variable ::ViewMaster::states {write unset} $invalidationHook
    }
}

# Return the live view and the initialized ViewMaster catalog, in display order.
proc ::portable_save_views {} {
    ::portable_snapshot::watch_viewmaster
    set catalog {{id current note {}}}
    if {![info exists ::ViewMaster::viewlist]} {
        return $catalog
    }
    if {[package provide ViewMaster] ne "2.6"} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} "Unsupported ViewMaster catalog version."
    }
    foreach id $::ViewMaster::viewlist {
        set note {}
        if {[info exists ::ViewMaster::states($id,note)]} {
            set note $::ViewMaster::states($id,note)
        }
        lappend catalog [dict create id viewmaster:$id note $note]
    }
    return $catalog
}

# Decode ViewMaster 2.6's list of key/value pairs into a dictionary.
proc ::portable_snapshot::viewmaster_dict {pairs} {
    set result {}
    foreach pair $pairs {
        lassign $pair key value
        if {[llength $pair] != 2 || [dict exists $result $key]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT DATA} "Malformed ViewMaster record."
        }
        dict set result $key $value
    }
    return $result
}

# Convert a saved view's colors, molecule state and reps into VMD-ID keyed state.
# Refuse to guess the association when the saved slots lack recorded IDs.
proc ::portable_snapshot::capture_saved {id} {
    variable viewSlots
    set saved [string range $id [string length viewmaster:] end]
    upvar #0 ::ViewMaster::states states
    if {![dict exists $viewSlots $saved] || [dict get $viewSlots $saved] ne [molinfo list]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
            "Molecule associations for $id are unverified. Interactive mapping is pending."
    }
    set slots [dict get $viewSlots $saved]
    foreach field {mols reps frames} {
        if {![info exists states($saved,$field)] || [llength $states($saved,$field)] != [llength $slots]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Inconsistent molecule slots in $id."
        }
    }
    set diagnostics {}
    set molecules {}
    foreach molid $slots mol $states($saved,mols) reps $states($saved,reps) frame $states($saved,frames) {
        set state [viewmaster_dict $mol]
        set outputReps {}
        foreach rep $reps {
            set rep [viewmaster_dict $rep]
            set item [dict create clipPlanes unavailable]
            foreach {key field} {
                style rep selection selection color color material material enabled showrep
                periodicDirections showperiodic periodicImages numperiodic selectionUpdate selupdate
                colorUpdate colupdate scaleRange scaleminmax smoothing smoothrep drawFrames drawframes
            } {
                dict set item $key [dict get $rep $field]
            }
            lappend outputReps $item
        }
        if {[molinfo $molid get numframes] == 0 && $frame == 0} {
            # ViewMaster represents a structure-only molecule's frame as zero.
            set frame -1
        }
        dict set molecules $molid [dict create displayed [dict get $state displayed] fixed [dict get $state fixed] \
            active [dict get $state active] transforms [dict get $state views] frame $frame reps $outputReps]
    }

    set assignments {}
    foreach {category item color} $states($saved,colors) {
        dict set assignments $category $item $color
    }
    set colors [dict create assignments $assignments rgb $states($saved,colordefs) scale $states($saved,colorscale)]
    if {[dict size $molecules]} {
        lappend diagnostics [omission CLIPPING_UNAVAILABLE $id "Historical clipping for $id"]
    }
    if {[info exists states($saved,graphics)] && [string trim [join $states($saved,graphics)]] ne ""} {
        lappend diagnostics [omission GRAPHICS $id "Historical graphics for $id"]
    }
    return [dict create molecules $molecules colors $colors diagnostics $diagnostics]
}

# Capture requested views in request order and assign bundle-local IDs to their union.
proc ::portable_snapshot::capture_views {{request current}} {
    set available {}
    if {$request eq "current"} {
        set catalog {{id current note {}}}
    } else {
        set catalog [portable_save_views]
    }
    foreach entry $catalog {
        dict set available [dict get $entry id] $entry
    }
    if {$request eq "all"} {
        set request [dict keys $available]
    } elseif {![llength $request] || ($request ne "current" && "current" in $request)} {
        return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} "Use current, all, or a list of saved view IDs."
    }
    set selected {}
    foreach id $request {
        if {![dict exists $available $id]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                "Unknown view '$id'. Available views: [dict keys $available]."
        }
        dict set selected $id [dict get $available $id]
    }

    set molecules {}
    set localIDs {}
    set rawViews {}
    set diagnostics {}
    foreach id [dict keys $selected] {
        if {$id eq "current"} {
            set raw [capture_live]
        } else {
            set raw [capture_saved $id]
        }
        dict set rawViews $id $raw
        lappend diagnostics {*}[dict get $raw diagnostics]
        dict for {molid state} [dict get $raw molecules] {
            if {![dict get $state displayed] || [dict exists $localIDs $molid]} {
                continue
            }
            foreach rep [dict get $state reps] {
                if {[dict get $rep enabled]} {
                    lassign [molinfo $molid get {name numatoms numframes}] name atomCount frameCount
                    if {$atomCount > 0} {
                        set localID m[dict size $molecules]
                        dict set localIDs $molid $localID
                        dict set molecules $localID [dict create sourceMolid $molid name $name \
                            atomCount $atomCount frameCount $frameCount]
                    } else {
                        check_rep_dependency $molid 0 [dict get $rep style] [dict get $rep color]
                    }
                    break
                }
            }
        }
    }

    set views {}
    dict for {id raw} $rawViews {
        set states {}
        dict for {molid state} [dict get $raw molecules] {
            if {![dict exists $localIDs $molid]} {
                continue
            }
            set localID [dict get $localIDs $molid]
            set count [dict get $molecules $localID frameCount]
            set frame [dict get $state frame]
            if {($count == 0 && $frame != -1) || ($count > 0 && ($frame < 0 || $frame >= $count))} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                    "Unavailable frame $frame for molecule $molid in $id."
            }
            set index 0
            foreach rep [dict get $state reps] {
                check_rep_dependency $molid $index [dict get $rep style] [dict get $rep color]
                incr index
            }
            dict set states $localID $state
        }
        dict set views $id [dict create molecules $states colors [dict get $raw colors]]
    }
    return [dict create molecules $molecules views $views catalog [dict values $selected] \
        shared [capture_shared] diagnostics $diagnostics]
}

::portable_snapshot::watch_viewmaster

# Scene capture and molecular record export for portable snapshots.
namespace eval ::portable_snapshot {
    variable restoreSource [file join [file dirname [file normalize [info script]]] restore.tcl]
}

# Return inclusion metadata, current view, shared settings, and omission diagnostics.
# Read the live VMD scene without changing it. Unsupported rep dependencies raise an error.
proc ::portable_snapshot::capture_current {} {
    set molecules {}
    set viewMolecules {}
    set diagnostics {}
    set planeCount [mol clipplane num]
    foreach molid [molinfo list] {
        lassign [molinfo $molid get {
            name numatoms numframes displayed fixed active frame numreps numvolumedata
        }] name atomCount frameCount displayed fixed active frame repCount volumeCount

        if {[llength [graphics $molid list]]} {
            lappend diagnostics [omission GRAPHICS $molid "Custom graphics on molecule $molid"]
        }
        if {$volumeCount > 0} {
            lappend diagnostics [omission VOLUME $molid "Volumetric data on molecule $molid"]
        }
        if {!$displayed} {
            continue
        }
        set visibility {}
        for {set rep 0} {$rep < $repCount} {incr rep} {
            lappend visibility [mol showrep $molid $rep]
        }
        if {1 ni $visibility} {
            continue
        }

        # Check all reps on an included molecule, even hidden ones.
        set reps {}
        for {set rep 0} {$rep < $repCount} {incr rep} {
            lappend reps [capture_rep $molid $rep [lindex $visibility $rep] $planeCount]
        }
        if {$atomCount == 0} {
            continue
        }
        set id m[dict size $molecules]
        dict set molecules $id [dict create sourceMolid $molid name $name \
            atomCount $atomCount frameCount $frameCount]
        set transforms [molinfo $molid get {
            rotate_matrix center_matrix scale_matrix global_matrix
        }]
        dict set viewMolecules $id [dict create displayed $displayed fixed $fixed \
            active $active frame $frame transforms $transforms reps $reps]
    }

    foreach category {Atoms Bonds Angles Dihedrals Springs} {
        if {[llength [label list $category]]} {
            lappend diagnostics [omission LABELS $category "Measurement labels in $category"]
        }
    }

    return [dict create molecules $molecules \
        view [dict create molecules $viewMolecules colors [capture_colors]] \
        shared [capture_shared] diagnostics $diagnostics]
}

# Build an omission diagnostic from a code, affected subject, and description.
proc ::portable_snapshot::omission {code subject description} {
    return [dict create code $code subject $subject action omit \
        message "$description omitted from the snapshot."]
}

# Read one indexed rep using its known visibility and the available plane count.
# Raise a capability error if the rep depends on excluded volumetric or orbital data.
proc ::portable_snapshot::capture_rep {molid rep enabled planeCount} {
    lassign [molinfo $molid get [list [list rep $rep] [list selection $rep] \
        [list color $rep] [list material $rep]]] style selection coloring material
    if {[string tolower [lindex $style 0]] in {isosurface volumeslice volumesurface fieldlines orbital} ||
        [string tolower [lindex $coloring 0]] eq "volume"} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} \
            "Molecule $molid representation $rep ($style, $coloring) requires excluded volumetric or orbital data."
    }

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

# Write a single-view bundle in an empty private stage. Optional topology paths are
# keyed by bundle-local molecule ID. The caller owns cleanup and publication.
proc ::portable_snapshot::stage_current {stage snapshot {topologyPaths {}}} {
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
    with_record_file [file join $stage views v0.tcldata] channel {
        puts $channel [dict get $snapshot view]
    }
    with_record_file [file join $stage shared.tcldata] channel {
        puts $channel [dict get $snapshot shared]
    }
    with_record_file [file join $stage manifest.tcldata] channel {
        puts $channel [dict create owner portable-vmd-snapshot version 1 initialView current \
            molecules $molecules views {{id current note {} file views/v0.tcldata}} \
            shared shared.tcldata diagnostics [dict get $snapshot diagnostics]]
    }
    file copy -- $restoreSource [file join $stage restore.tcl]
}

# Read-only scene capture. Bundle publication is added in later checkpoints.
namespace eval ::portable_snapshot {}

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

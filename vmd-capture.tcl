# VMD scene capture and topology-source resolution adapter.
namespace eval ::portable_snapshot {}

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
        message "$description omitted from the full configuration."]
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

# Resolve requested topology sources to bundle-local IDs before writing any files.
proc ::portable_snapshot::resolve_topology_paths {snapshot psfs topology} {
    set ids {}
    dict for {id entry} [dict get $snapshot molecules] {
        dict set ids [dict get $entry sourceMolid] $id
    }
    set result {}
    foreach {mapping allowed} [list $psfs {psf} $topology {psf parm7 tpr}] {
        dict for {molid path} $mapping {
            if {![dict exists $ids $molid] || [dict exists $result [dict get $ids $molid]]} {
                return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                    "Topology assignment for molecule $molid is repeated or outside the export set."
            }
            if {$path eq "auto"} {
                set candidates {}
                lassign [molinfo $molid get {filename filetype}] paths types
                foreach candidate $paths type $types {
                    if {$type in $allowed && [file isfile $candidate] && [file readable $candidate]} {
                        lappend candidates [file normalize $candidate]
                    }
                }
                set candidates [lsort -unique $candidates]
                if {[llength $candidates] == 1} {
                    set path [lindex $candidates 0]
                } elseif {[llength [info commands ::tk_getOpenFile]]} {
                    set path [tk_getOpenFile -title "Choose topology for molecule $molid" \
                        -filetypes [list [list {Topology files} {.psf .parm7 .prmtop .tpr}]]]
                    if {$path eq ""} {
                        return -code error -errorcode {PORTABLE_SNAPSHOT CANCELLED} "Topology selection cancelled."
                    }
                } else {
                    return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                        "Cannot identify a topology for molecule $molid. Supply an explicit absolute path."
                }
            }
            if {[file pathtype $path] ne "absolute" ||
                ($allowed eq "psf" && [string tolower [file extension $path]] ne ".psf")} {
                return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} "Invalid topology path for molecule $molid: $path"
            }
            dict set result [dict get $ids $molid] $path
        }
    }
    return $result
}

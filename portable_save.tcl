source [file join [file dirname [file normalize [info script]]] portable_common.tcl]
# Scene capture and molecular record export for portable snapshots.
namespace eval ::portable_snapshot {
    variable loadSource [file join [file dirname [file normalize [info script]]] load.tcl]
    variable validatorSource [file join [file dirname $loadSource] validate-trajectory.tcl]
}

# Select a format from VMD's loaded-file types and return it with any fallback explanation.
# Prefer trajectory inputs over coordinate formats commonly loaded as structures.
proc ::portable_snapshot::trajectory_format {molid} {
    set trajectories {}
    set coordinates {}
    foreach type [lindex [molinfo $molid get filetype] 0] {
        set type [string tolower $type]
        switch -exact -- $type {
            {} - psf - parm - parm7 - prmtop - tpr - top { continue }
            pdb - gro - mol2 - cif - mmcif - pqr - bgf - cor {
                lappend coordinates $type
            }
            default { lappend trajectories $type }
        }
    }
    if {[llength $trajectories] == 0} {
        set trajectories $coordinates
    }
    set formats [lsort -unique $trajectories]
    switch [llength $formats] {
        0 { return [dict create format dcd fallback {Selected DCD because no source trajectory format was found.}] }
        1 { return [dict create format [lindex $formats 0] fallback {}] }
        default {
            return [dict create format dcd fallback "Selected DCD because source formats are mixed ([join $formats {, }])."]
        }
    }
}

# Write the inclusive first/last range at positive stride skip; last -1 means the final frame.
# Return format, fallback explanation, filename, and frame count. On writer failure,
# remove partial output and report the molecule and format. Zero frames need no file.
proc ::portable_snapshot::export_trajectory {folder molid {first 0} {last -1} {skip 1}} {
    set result [trajectory_format $molid]
    set format [dict get $result format]
    set count [molinfo $molid get numframes]
    if {$last == -1} { set last [expr {$count - 1}] }
    set count [expr {$count == 0 ? 0 : ($last - $first) / $skip + 1}]
    dict set result frameCount $count
    dict set result file {}
    if {$count == 0} {
        return $result
    }
    set name trajectory.$format
    set path [file join $folder $name]
    if {![file isdirectory $folder] || ![catch {file lstat $path existing}]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} \
            "Cannot create the $format trajectory for molecule $molid at $path."
    }
    try {
        set written [animate write $format $path beg $first end $last skip $skip waitfor all $molid]
        if {$written ne $count || ![file isfile $path] || [file size $path] == 0} {
            error "The writer did not produce the requested $count frames (reported $written)."
        }
    } on error {message} {
        file delete -- $path
        return -code error -errorcode {PORTABLE_SNAPSHOT TRAJECTORY} \
            "Could not export molecule $molid as $format. $message"
    }
    dict set result file $name
    return $result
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

# Evaluate body in the caller; optionally accumulate elapsed microseconds under key.
# timingVar names the caller's timing dictionary, or is empty to disable measurement.
# Preserve the body's result and errors, recording elapsed time even on failure.
proc ::portable_snapshot::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# Write molecular records into a private staging directory with no molecules entry.
# Return manifest-ready metadata and optionally write reference coordinates to scratch.
# Enable framedUserChannels to stage the new user-channel layout for internal use.
# Honor each entry's optional exportRange and report the exported frame count.
# Remove the new molecule subtree on export failure. The caller owns scratch cleanup.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::export_molecules {stage molecules {scratch {}} {framedUserChannels 0} {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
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
            if {$scratch ne "" && [dict get $entry frameCount] > 0} {
                timed $timingTarget validationReference {
                    capture_coordinates [file join $scratch $id.bin] $entry
                }
            }
            set exported [export_molecule $folder $entry $framedUserChannels $timingTarget]
            set trajectory [dict get $exported trajectory]
            set record [dict remove $entry sourceMolid exportRange exportSkip]
            dict set record frameCount [dict get $trajectory frameCount]
            foreach field {atoms bonds} {
                dict set record $field molecules/$id/$field.tcldata
            }
            dict set record cells molecules/$id/cells.bin
            if {$framedUserChannels} {
                dict set record channelsEncoding [dict get $exported channelsEncoding]
            }
            if {[dict get $exported channelsEncoding] ne "zero"} {
                dict set record channels molecules/$id/channels.bin
            }
            if {[dict get $trajectory file] ne ""} {
                dict set trajectory file molecules/$id/[dict get $trajectory file]
            }
            dict set record trajectory [dict remove $trajectory frameCount]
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

# Open a new text or binary record, run the caller's writer, and close the channel.
proc ::portable_snapshot::with_record_file {path channelVar body {mode text}} {
    upvar 1 $channelVar channel
    set channel [open $path {WRONLY CREAT EXCL}]
    try {
        if {$mode eq "binary"} {
            fconfigure $channel -translation binary
        } else {
            fconfigure $channel -encoding utf-8 -translation lf
        }
        uplevel 1 $body
    } finally {
        close $channel
    }
}

# Return inclusive live frame bounds; zero-frame entries return 0 -1.
# Honor an optional exportRange supplied by the save command.
proc ::portable_snapshot::export_frame_range {entry} {
    if {[dict get $entry frameCount] == 0} { return {0 -1} }
    if {[dict exists $entry exportRange]} { return [dict get $entry exportRange] }
    return [list 0 [expr {[dict get $entry frameCount] - 1}]]
}

# Return the entry's positive export stride, defaulting to every frame.
proc ::portable_snapshot::export_frame_skip {entry} {
    if {[dict exists $entry exportSkip]} { return [dict get $entry exportSkip] }
    return 1
}

# Stream live coordinates in frame and atom order to a private float32 reference.
# Honor entry exportRange when present. Leave the active frame unchanged and
# release the selection even on I/O failure.
proc ::portable_snapshot::capture_coordinates {path entry} {
    set molid [dict get $entry sourceMolid]
    set selection [atomselect $molid all]
    try {
        with_record_file $path channel {
            lassign [export_frame_range $entry] first last
            set skip [export_frame_skip $entry]
            for {set frame $first} {$frame <= $last} {incr frame $skip} {
                $selection frame $frame
                foreach row [$selection get {x y z}] {
                    ::portable_load::numbers $row 3 "molecule $molid coordinates, frame $frame"
                    puts -nonewline $channel [binary format r3 $row]
                }
            }
        } binary
    } finally {
        $selection delete
    }
}

# Validate a flat list of user-channel values in one Tcl error boundary.
# abs requires numeric input and rejects NaN; the comparison also rejects infinities.
# Report the offending value with the same DATA error as the general validator.
proc ::portable_snapshot::validate_user_channel_values {values subject} {
    set value {}
    if {[catch {
        foreach value $values {
            if {!(abs($value) < Inf)} { error nonfinite }
        }
    }]} {
        ::portable_common::fail DATA "Non-finite or invalid number in $subject: $value."
    }
}

# Encode atom-ordered four-channel rows, rejecting malformed or nonfinite values.
# Validate the flattened frame once; count only until dense encoding is inevitable.
# Allocate sparse index/value lists only if the complete record will be sparse.
proc ::portable_snapshot::encode_user_channel_frame {rows subject} {
    foreach row $rows {
        if {[llength $row] != 4} {
            ::portable_common::fail DATA "Wrong record width in $subject."
        }
    }
    set dense [concat {*}$rows]
    validate_user_channel_values $dense $subject
    set width [llength $dense]
    set limit [expr {$width <= 0x100000000 ? (4 * $width - 5) / 8 : -1}]
    set count 0
    foreach value $dense {
        if {$value != 0.0} {
            incr count
            if {$count > $limit} { return [binary format cr* 2 $dense] }
        }
    }
    if {!$count} { return [binary format c 0] }
    set indices {}
    set values {}
    set index 0
    foreach value $dense {
        if {$value != 0.0} {
            lappend indices $index
            lappend values $value
        }
        incr index
    }
    return [binary format cii*r* 1 $count $indices $values]
}

# Encode selected nonzero atoms as a sparse frame, retaining original atom indices.
# selection must yield atoms in index order and fit the sparse uint32/size limits
# checked by the caller. Validate all four values per selected atom; reject nonfinite
# values. Zero fields are omitted, and an empty record uses the zero tag.
# validated is internal: set only after a native check of all four fields in this
# same frame; otherwise the default retains Tcl validation for every selected row.
proc ::portable_snapshot::encode_sparse_user_channel_frame {selection subject {validated 0}} {
    set indices {}
    set values {}
    foreach row [$selection get {index user user2 user3 user4}] {
        set atom [lindex $row 0]
        set channels [lrange $row 1 end]
        if {!$validated} { ::portable_load::numbers $channels 4 $subject }
        set index [expr {4 * $atom}]
        foreach value $channels {
            if {$value != 0.0} {
                lappend indices $index
                lappend values $value
            }
            incr index
        }
    }
    if {![llength $indices]} { return [binary format c 0] }
    return [binary format cii*r* 1 [llength $indices] $indices $values]
}

# Encode one nonzero live frame using caller-owned reusable native queries.
# selection is all atoms; nonzero is its updated nonzero-atom subset. queries holds
# the invalid predicate then four per-field counters, all for the same molecule.
# Validate every field before bounded counting. Invalid data uses the general Tcl
# encoder for its existing detailed error. Valid data skips Tcl validation/counting.
# The caller owns all selections and must release them even if this procedure fails.
proc ::portable_snapshot::encode_native_user_channel_frame {selection nonzero queries atoms frame subject} {
    set invalid [lindex $queries 0]
    $invalid frame $frame
    $invalid update
    if {[$invalid num]} {
        return [encode_user_channel_frame [$selection get {user user2 user3 user4}] $subject]
    }
    set limit [expr {$atoms <= 0x40000000 ? (16 * $atoms - 5) / 8 : -1}]
    set count 0
    foreach counter [lrange $queries 1 end] {
        $counter frame $frame
        $counter update
        incr count [$counter num]
        if {$count > $limit} {
            return [binary format cr* 2 [concat {*}[$selection get {user user2 user3 user4}]]]
        }
    }
    if {!$count} { return [binary format c 0] }
    return [encode_sparse_user_channel_frame $nonzero $subject 1]
}

# Export one molecule and return its trajectory and user-channel encoding metadata.
# If framedUserChannels is enabled, omit channels.bin for an all-zero molecule.
# Honor entry exportRange when present; otherwise export every frame.
# Detect zero frames inside VMD; extract only selected atoms when at most 25%
# have values and even their worst-case sparse record is smaller than dense.
# Lazily allocate native validation/counter queries for full-frame processing.
# Release all selections and restore the original active frame even on failure.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::export_molecule {folder entry framedUserChannels {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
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
    set nonzero {}
    set channelQueries {}
    try {
        if {$framedUserChannels && $frameCount > 0} {
            set nonzero [atomselect $molid {
                not (user == 0 and user2 == 0 and user3 == 0 and user4 == 0)
            }]
        }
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
        lassign [export_frame_range $entry] first last
        set skip [export_frame_skip $entry]
        set trajectory [timed $timingTarget trajectory {
            export_trajectory $folder $molid $first $last $skip
        }]
        set channelsPath [file join $folder channels.bin]
        set hasUserValues 0
        with_record_file $channelsPath channels {
            with_record_file [file join $folder cells.bin] cells {
                lassign [export_frame_range $entry] first last
                for {set frame $first} {$frame <= $last} {incr frame $skip} {
                    timed $timingTarget userChannels {
                        $selection frame $frame
                        set subject "molecule $molid user channels, frame $frame"
                        if {$framedUserChannels} {
                            $nonzero frame $frame
                            $nonzero update
                            set nonzeroAtoms [$nonzero num]
                            if {$nonzeroAtoms == 0} {
                                set encoded [binary format c 0]
                            } elseif {$atomCount <= 0x40000000 && $nonzeroAtoms <= $atomCount / 4 &&
                                5 + 32 * $nonzeroAtoms < 1 + 16 * $atomCount} {
                                # At most four nonzero fields per selected atom. Use the
                                # subset only when it guarantees a smaller sparse record.
                                set encoded [encode_sparse_user_channel_frame $nonzero $subject]
                            } else {
                                if {![llength $channelQueries]} {
                                    lappend channelQueries [atomselect $molid {
                                        not ((user - user) == 0 and (user2 - user2) == 0 and
                                            (user3 - user3) == 0 and (user4 - user4) == 0)
                                    } frame $frame]
                                    foreach field {user user2 user3 user4} {
                                        lappend channelQueries [atomselect $molid "$field != 0" frame $frame]
                                    }
                                }
                                set encoded [encode_native_user_channel_frame \
                                    $selection $nonzero $channelQueries $atomCount $frame $subject]
                            }
                            # Only the zero record consists of a tag with no payload.
                            if {[string length $encoded] > 1} {
                                set hasUserValues 1
                            }
                            puts -nonewline $channels $encoded
                            unset encoded
                        } else {
                            set rows [$selection get {user user2 user3 user4}]
                            foreach row $rows {
                                ::portable_load::numbers $row 4 $subject
                                puts -nonewline $channels [binary format r4 $row]
                            }
                            unset rows
                        }
                    }
                    timed $timingTarget cells {
                        if {$frame != [molinfo $molid get frame]} {
                            molinfo $molid set frame $frame
                        }
                        set cell [molinfo $molid get $cellFields]
                        ::portable_load::numbers $cell 6 "molecule $molid periodic cell, frame $frame"
                        puts -nonewline $cells [binary format q6 $cell]
                    }
                }
            } binary
        } binary
        set encoding dense
        if {$framedUserChannels} {
            set encoding framed-v1
            if {!$hasUserValues} {
                file delete -- $channelsPath
                set encoding zero
            }
        }
        return [dict create trajectory $trajectory channelsEncoding $encoding]
    } finally {
        try {
            if {[molinfo $molid get frame] != $originalFrame} {
                molinfo $molid set frame $originalFrame
            }
        } finally {
            try {
                foreach query $channelQueries { $query delete }
            } finally {
                try {
                    if {$nonzero ne ""} { $nonzero delete }
                } finally {
                    $selection delete
                }
            }
        }
    }
}

# Stage a current-only capture using the same writer as multi-view exports.
proc ::portable_snapshot::stage_current {stage snapshot {topologyPaths {}}} {
    dict set snapshot catalog {{id current note {}}}
    dict set snapshot views current [dict get $snapshot view]
    stage_views $stage $snapshot $topologyPaths
}

# Write a private stage and return diagnostics. Run trajectory readback when validate is 1.
# Remove scratch coordinates and logs even on failure. The caller owns the stage.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::stage_views {stage snapshot {topologyPaths {}} {validate 0} {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    if {!$validate} {
        return [write_stage $stage $snapshot $topologyPaths {} $timingTarget]
    }
    set channel [file tempfile scratch [file join [file dirname $stage] .portable-validation.XXXXXX]]
    try {
        close $channel
        file delete -- $scratch
        file mkdir $scratch
        set diagnostics [write_stage $stage $snapshot $topologyPaths $scratch $timingTarget]
        timed $timingTarget validation { validate_trajectories $stage $scratch }
        return $diagnostics
    } finally {
        file delete -force -- $scratch
    }
}

# Write a self-contained loader by embedding shared utilities before repository load code.
# Read trusted sources as UTF-8; output failures propagate to staging cleanup.
proc ::portable_snapshot::write_loader {path} {
    variable loadSource
    with_record_file $path output {
        foreach sourcePath [list [file join [file dirname $loadSource] portable_common.tcl] $loadSource] {
            set input [open $sourcePath r]
            try {
                fconfigure $input -encoding utf-8 -translation lf
                puts $output [read $input]
            } finally {
                close $input
            }
        }
    }
}

# Write a complete configuration in an empty private stage. Capture validation
# references if scratch names a directory. Optional topology paths are keyed by configuration molecule ID.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::write_stage {stage snapshot topologyPaths scratch {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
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
    set molecules [export_molecules $stage $included $scratch 1 $timingTarget]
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
    set diagnostics [dict get $snapshot diagnostics]
    dict for {id entry} $molecules {
        set trajectory [dict get $entry trajectory]
        set fallback [dict get $trajectory fallback]
        if {$fallback ne "" && [dict get $trajectory file] ne ""} {
            lappend diagnostics [dict create code TRAJECTORY_FORMAT subject $id action fallback \
                message "Molecule $id ([dict get $entry name]). $fallback"]
        }
    }
    with_record_file [file join $stage manifest.tcldata] channel {
        puts $channel [dict create owner portable-vmd-snapshot version 3 initialView [dict get [lindex $catalog 0] id] \
            molecules $molecules views $catalog \
            shared shared.tcldata diagnostics $diagnostics]
    }
    write_loader [file join $stage load.tcl]
    return $diagnostics
}

# Run the isolated VMD reader and require a success marker, clean status, and no
# crash text. Read the redirected log one line at a time and report the failure.
proc ::portable_snapshot::validate_trajectories {stage scratch} {
    variable loadSource
    variable validatorSource
    set logfile [file join $scratch validator.log]
    set failed [catch {
        exec [info nameofexecutable] -dispdev text -startup /dev/null -e $validatorSource \
            -args $loadSource $stage $scratch > $logfile 2>@1
    } message]
    set passed 0
    set detail {}
    set crash {}
    if {[file exists $logfile]} {
        set channel [open $logfile r]
        try {
            while {[gets $channel line] >= 0} {
                if {$line eq "PORTABLE_VALIDATOR_PASS"} {
                    set passed 1
                } elseif {[string match {PORTABLE_VALIDATOR_FAIL *} $line]} {
                    set detail [string range $line 24 1047]
                } elseif {![string match {Info)*} $line] &&
                    [regexp -nocase {segmentation fault|core dumped|bus error|\maborted\M|max size for a Tcl value.*exceeded} $line]} {
                    set crash [string range $line 0 1023]
                }
            }
        } finally {
            close $channel
        }
    }
    if {$failed || !$passed || $detail ne "" || $crash ne ""} {
        if {$crash ne ""} {
            set detail $crash
        } elseif {$detail eq ""} {
            set detail [expr {$failed ? $message : "VMD exited without a validation result."}]
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT VALIDATION} \
            "Trajectory validation failed. $detail"
    }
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

# Align complete views to the live molecule order before ViewMaster processes a change.
# Incomplete entries cannot supply slots. Colors, notes and thumbnails are global to a view.
proc ::portable_snapshot::update_viewmaster_slots {command operation} {
    set live [molinfo list]
    set previous $::ViewMaster::oldlist
    if {$live eq $previous} {
        return
    }
    if {![llength $::ViewMaster::viewlist]} {
        set ::ViewMaster::oldlist $live
        return
    }
    upvar #0 ::ViewMaster::states states
    set additions {}
    foreach molid $live {
        if {$molid in $previous} {
            continue
        }
        foreach field {mols reps frames graphics} reader {save_molecules save_reps save_frames save_graphics} {
            dict set additions $field [::ViewMaster::$reader]
        }
        break
    }
    foreach id $::ViewMaster::viewlist {
        if {![info exists states($id,mols)] || ![info exists states($id,reps)] ||
            ![info exists states($id,frames)] ||
            [llength $states($id,mols)] != [llength $previous] ||
            [llength $states($id,reps)] != [llength $previous] ||
            [llength $states($id,frames)] != [llength $previous]} {
            continue
        }
        foreach field {mols reps frames graphics} {
            if {![info exists states($id,$field)]} {
                continue
            }
            set slots {}
            set index 0
            foreach molid $live {
                set oldIndex [lsearch -exact $previous $molid]
                if {$oldIndex >= 0} {
                    lappend slots [lindex $states($id,$field) $oldIndex]
                } else {
                    lappend slots [lindex [dict get $additions $field] $index]
                }
                incr index
            }
            set states($id,$field) $slots
        }
    }
    # The native callback now sees the reconciled order and has no slots to edit.
    set ::ViewMaster::oldlist $live
}

# Observe saves and keep ViewMaster 2.6 positional records aligned on molecule changes.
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
    set updateHook ::portable_snapshot::update_viewmaster_slots
    if {[list enter $updateHook] ni [trace info execution ::ViewMaster::update_molecules]} {
        trace add execution ::ViewMaster::update_molecules enter $updateHook
    }
}

# Return the live view followed by ViewMaster views with all required fields, in display order.
proc ::portable_snapshot::list_views {} {
    ::portable_snapshot::watch_viewmaster
    set catalog {{id current note {}}}
    if {![info exists ::ViewMaster::viewlist]} {
        return $catalog
    }
    if {[package provide ViewMaster] ne "2.6"} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CAPABILITY} "Unsupported ViewMaster catalog version."
    }
    foreach id $::ViewMaster::viewlist {
        # ViewMaster can add an ID before a failed save leaves its data incomplete.
        if {![info exists ::ViewMaster::states($id,mols)] ||
            ![info exists ::ViewMaster::states($id,reps)] ||
            ![info exists ::ViewMaster::states($id,frames)] ||
            ![info exists ::ViewMaster::states($id,colors)] ||
            ![info exists ::ViewMaster::states($id,colordefs)] ||
            ![info exists ::ViewMaster::states($id,colorscale)]} {
            continue
        }
        set note {}
        if {[info exists ::ViewMaster::states($id,note)]} {
            set note $::ViewMaster::states($id,note)
        }
        lappend catalog [dict create id viewmaster:$id note $note]
    }
    return $catalog
}

# Preserve the original listing command for existing callers.
proc ::portable_save_views {} {
    return [::portable_snapshot::list_views]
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

# Convert saved colors, molecule state and reps using verified or confirmed molecule IDs.
proc ::portable_snapshot::capture_saved {id} {
    variable viewSlots
    set saved [string range $id [string length viewmaster:] end]
    upvar #0 ::ViewMaster::states states
    foreach field {mols reps frames} {
        if {![info exists states($saved,$field)]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Missing $field slots in $id."
        }
        set records($field) $states($saved,$field)
    }
    set count [llength $records(mols)]
    if {[llength $records(reps)] != $count || [llength $records(frames)] != $count} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Inconsistent molecule slots in $id."
    }
    set live [molinfo list]
    if {[dict exists $viewSlots $saved] && [dict get $viewSlots $saved] eq $live && [llength $live] == $count} {
        set slots $live
    } elseif {$count > 0} {
        set slots [resolve_mapping $id $records(reps) $records(frames) $live]
        foreach field {mols reps frames} {
            if {![info exists states($saved,$field)] || $states($saved,$field) ne $records($field)} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Saved slots changed while mapping $id. Retry the capture."
            }
        }
    } else {
        set slots {}
    }
    set diagnostics {}
    set molecules {}
    foreach molid $slots mol $records(mols) reps $records(reps) frame $records(frames) {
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
        set catalog [list_views]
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


# Resolve unverified slots interactively, then verify the accepted mapping against live data.
proc ::portable_snapshot::resolve_mapping {id reps frames live} {
    foreach command {toplevel ttk::combobox grab tkwait} {
        if {![llength [info commands ::$command]]} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                "Molecule associations for $id are unverified. The mapping dialog requires graphical VMD with Tk."
        }
    }
    set slots [mapping_dialog $id $reps $frames $live]
    if {$slots eq ""} {
        return -code error -errorcode {PORTABLE_SNAPSHOT CANCELLED} "Molecule mapping cancelled for $id."
    }
    validate_mapping $id $reps $frames $live $slots
    return $slots
}

# Check one-to-one molecule assignments, saved frames, and every saved selection.
# Empty atom selections are valid. Selection checks do not establish identity.
proc ::portable_snapshot::validate_mapping {id reps frames live slots} {
    if {$live ne [molinfo list]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
            "The loaded molecule list changed while mapping $id. Cancel and retry."
    }
    if {[llength $slots] != [llength $frames]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Choose a molecule for every slot in $id."
    }
    set seen {}
    set index 0
    foreach molid $slots frame $frames slotReps $reps {
        incr index
        if {$molid eq "" || $molid ni $live} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Choose a loaded molecule for slot $index in $id."
        }
        if {$molid in $seen} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "Molecule $molid is assigned more than once in $id."
        }
        lappend seen $molid
        set count [molinfo $molid get numframes]
        if {![string is integer -strict $frame] ||
            ($count == 0 && $frame ni {-1 0}) || ($count > 0 && ($frame < 0 || $frame >= $count))} {
            return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                "Slot $index in $id requires frame $frame, which molecule $molid does not have."
        }
        foreach rep $slotReps {
            set expression [dict get [viewmaster_dict $rep] selection]
            if {[catch {atomselect $molid $expression frame [expr {max(0, $frame)}]} selection]} {
                return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} \
                    "Slot $index in $id has an invalid selection for molecule $molid: $expression ($selection)"
            }
            $selection delete
        }
    }
}

# Show one slot's saved style and selection details, and load its current choice.
proc ::portable_snapshot::show_mapping_slot {window reps frames} {
    variable mappingChoices
    set index [lindex [$window.slots curselection] 0]
    if {$index eq ""} {
        return
    }
    set details "Slot [expr {$index + 1}], saved frame [lindex $frames $index]"
    foreach record [lindex $reps $index] {
        set rep [viewmaster_dict $record]
        append details "\n[dict get $rep rep]\nSelection: [dict get $rep selection]"
    }
    $window.details configure -state normal
    $window.details delete 1.0 end
    $window.details insert end $details
    $window.details configure -state disabled
    set choice [lindex $mappingChoices $index]
    if {$choice eq ""} {
        set choice "Select a loaded molecule…"
    }
    $window.choice set $choice
}

# Store the user's choice for the selected slot and show its assignment in the list.
proc ::portable_snapshot::choose_mapping_slot {window} {
    variable mappingChoices
    set index [lindex [$window.slots curselection] 0]
    if {$index eq ""} {
        return
    }
    set choice [$window.choice get]
    lset mappingChoices $index $choice
    $window.slots delete $index
    $window.slots insert $index "Slot [expr {$index + 1}] → $choice"
    $window.slots selection set $index
    $window.error configure -text {}
}

# Validate the proposed assignments. Keep the dialog open on error.
proc ::portable_snapshot::confirm_mapping {window id reps frames live labels} {
    variable mappingChoices
    variable mappingResult
    set slots {}
    foreach choice $mappingChoices {
        lappend slots [lindex $live [lsearch -exact $labels $choice]]
    }
    if {[catch {validate_mapping $id $reps $frames $live $slots} message]} {
        $window.error configure -text $message
        return
    }
    set mappingResult $slots
    destroy $window
}

# Prompt for explicit mappings and return the accepted IDs, or an empty list on cancel.
proc ::portable_snapshot::mapping_dialog {id reps frames live} {
    variable mappingChoices
    variable mappingResult
    set window .portableSnapshotMapping
    if {[info exists mappingResult] || [winfo exists $window]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT MAPPING} "A molecule mapping dialog is already open."
    }
    set mappingChoices [lrepeat [llength $frames] {}]
    set mappingResult {}
    set labels {}
    foreach molid $live {
        lappend labels "$molid: [lindex [molinfo $molid get name] 0]"
    }
    try {
        toplevel $window
        wm title $window "Match molecules for saved view"
        ttk::label $window.help -wraplength 420 -justify left -text \
            "To export $id, match each saved molecule to the corresponding molecule loaded in VMD. The original matches could not be verified."
        ttk::label $window.savedLabel -text "Saved molecules"
        ttk::label $window.detailsLabel -text "Selected molecule in the saved view"
        ttk::label $window.choiceLabel -text "Match to a loaded molecule (ID and name)"
        listbox $window.slots -height [expr {min(6, [llength $frames])}] -width 20 -exportselection 0 \
            -yscrollcommand [list $window.scroll set]
        ttk::scrollbar $window.scroll -orient vertical -command [list $window.slots yview]
        text $window.details -height 3 -width 34 -wrap word -state disabled \
            -yscrollcommand [list $window.detailScroll set]
        ttk::scrollbar $window.detailScroll -orient vertical -command [list $window.details yview]
        ttk::combobox $window.choice -state readonly -width 30 -values $labels
        ttk::label $window.error -wraplength 560
        ttk::button $window.confirm -text Confirm -command \
            [list [namespace current]::confirm_mapping $window $id $reps $frames $live $labels]
        ttk::button $window.cancel -text Cancel -command [list destroy $window]
        grid $window.help -row 0 -column 0 -columnspan 4 -sticky w -padx 8 -pady 8
        grid $window.savedLabel -row 1 -column 0 -sticky w -padx 8
        grid $window.detailsLabel -row 1 -column 2 -columnspan 2 -sticky w -padx 8
        grid $window.slots -row 2 -column 0 -rowspan 3 -sticky nsew -padx {8 0}
        grid $window.scroll -row 2 -column 1 -rowspan 3 -sticky ns
        grid $window.details -row 2 -column 2 -sticky nsew -padx {8 0}
        grid $window.detailScroll -row 2 -column 3 -sticky ns
        grid $window.choiceLabel -row 3 -column 2 -columnspan 2 -sticky w -padx 8 -pady {6 0}
        grid $window.choice -row 4 -column 2 -columnspan 2 -sticky ew -padx 8
        grid $window.error -row 5 -column 0 -columnspan 4 -sticky w -padx 8
        grid $window.cancel -row 6 -column 0 -sticky w -padx 8 -pady 8
        grid $window.confirm -row 6 -column 2 -columnspan 2 -sticky e -padx 8 -pady 8
        grid columnconfigure $window 2 -weight 1
        grid rowconfigure $window 2 -weight 1
        for {set index 1} {$index <= [llength $frames]} {incr index} {
            $window.slots insert end "Slot $index (unmatched)"
        }
        bind $window.slots <<ListboxSelect>> [list [namespace current]::show_mapping_slot $window $reps $frames]
        bind $window.choice <<ComboboxSelected>> [list [namespace current]::choose_mapping_slot $window]
        bind $window <Escape> [list destroy $window]
        $window.slots selection set 0
        show_mapping_slot $window $reps $frames
        set previousGrab [grab current $window]
        if {$previousGrab ne ""} {
            set grabStatus [grab status $previousGrab]
        }
        update idletasks
        grab $window
        focus $window.slots
        tkwait window $window
        return $mappingResult
    } finally {
        if {[winfo exists $window]} {
            destroy $window
        }
        if {[info exists grabStatus] && [winfo exists $previousGrab]} {
            if {$grabStatus eq "global"} {
                grab -global $previousGrab
            } else {
                grab $previousGrab
            }
        }
        unset mappingChoices mappingResult
    }
}

::portable_snapshot::watch_viewmaster

# List real entries, including dotfiles, in a destination or staging directory.
proc ::portable_snapshot::directory_entries {path} {
    tailcall ::portable_load::directory_entries $path
}

# Read a bundle through the repository validator without executing destination code.
proc ::portable_snapshot::validate_stage {directory} {
    variable loadSource
    # Evaluate the trusted repository code with the staged location passed separately.
    set portable_load_preflight_only 1
    set portable_load_validation_root $directory
    return [source $loadSource]
}

# Accept absent or empty destinations, or an exact recognized bundle with overwrite enabled.
proc ::portable_snapshot::check_destination {path overwrite} {
    if {[catch {file type $path} type options]} {
        if {[lrange [dict get $options -errorcode] 0 1] eq {POSIX ENOENT}} {
            return 0
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot inspect $path: $type"
    }
    if {$type eq "directory" && ![llength [directory_entries $path]]} {
        return 1
    }
    if {$type eq "directory" && $overwrite} {
        if {![catch {validate_stage $path} reason options]} {
            return 1
        }
        if {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VERSION}} {
            set reason "Choose a new destination. $reason"
        }
    } else {
        set reason "Existing contents require an explicitly authorized configuration replacement."
    }
    return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot replace $path. $reason"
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

# Publish a validated stage using same-parent renames, rolling back a displaced destination.
proc ::portable_snapshot::publish {stage destination exists} {
    set backup {}
    if {$exists} {
        set backup ${stage}.previous
        file rename -- $destination $backup
    }
    try {
        if {![catch {file type $destination}]} {
            error "The destination appeared during publication: $destination"
        }
        file rename -- $stage $destination
    } on error {message options} {
        if {$backup ne ""} {
            if {![catch {file type $destination}]} {
                append message "\nPrevious full configuration is at $backup. The destination is occupied."
            } elseif {[catch {file rename -- $backup $destination} rollback]} {
                append message "\nPrevious full configuration is at $backup. Rollback failed: $rollback"
            }
        }
        return -options $options $message
    }
    if {$backup ne "" && [catch {file delete -force -- $backup} message]} {
        return [list [dict create code BACKUP_RETAINED subject $backup action warn message $message]]
    }
    return {}
}

# Parse save options with the shared loader parser; reject conflicting frame selectors.
# Return directory/options/seen. -all is a switch; other frame options take values.
# Normalize Tcl booleans for -overwrite, -validate, and -timing to 0 or 1.
proc ::portable_snapshot::parse_save_options {arguments} {
    set parsed [::portable_common::parse_options $arguments \
        [dict create -list 0 -views current -overwrite 0 -validate 0 -timing 0 -all 0 -frame now -beg 0 -end last -skip 1 -psf {} -topology {} -result message]]
    lassign $parsed directory options seen
    if {("-all" in $seen && ("-frame" in $seen || "-beg" in $seen || "-end" in $seen)) ||
        ("-frame" in $seen && ("-beg" in $seen || "-end" in $seen))} {
        ::portable_common::fail ARGUMENT "Use -all, -frame now|index, or -beg first -end last."
    }
    foreach option {-overwrite -validate -timing} {
        set value [dict get $options $option]
        dict set options $option [::portable_common::boolean_option $option $value]
    }
    return [list $directory $options $seen]
}

# Select an inclusive export range per molecule and remap saved view frames.
# -frame now uses each molecule's displayed frame; explicit indices must be in range.
# Views select the nearest retained frame (ties go to the later frame). Do not change VMD.
proc ::portable_snapshot::select_export_frames {configuration options seen} {
    set mode [dict get $options -frame]
    if {"-frame" ni $seen && ("-all" in $seen || "-beg" in $seen || "-end" in $seen || "-skip" in $seen)} {
        set mode all
    }
    set first [dict get $options -beg]
    set last [dict get $options -end]
    set skip [dict get $options -skip]
    if {![string is integer -strict $skip] || $skip < 1} {
        ::portable_common::fail ARGUMENT "Use -skip with a positive integer stride."
    }
    if {$mode ni {all now} && (![string is integer -strict $mode] || $mode < 0)} {
        ::portable_common::fail ARGUMENT "Use -frame now or -frame with a nonnegative index."
    }
    if {![string is integer -strict $first] || $first < 0 ||
        ($last ne "last" && (![string is integer -strict $last] || $last < $first))} {
        ::portable_common::fail ARGUMENT "Use -beg first -end last with nonnegative inclusive indices (or -end last)."
    }
    if {"-frame" in $seen && ("-beg" in $seen || "-end" in $seen) && $mode ne "all"} {
        ::portable_common::fail ARGUMENT "Use -all, -frame now|index, or -beg first -end last."
    }
    dict for {id entry} [dict get $configuration molecules] {
        set count [dict get $entry frameCount]
        set start $first
        set stop [expr {$last eq "last" ? $count - 1 : $last}]
        if {$mode ne "all"} {
            set start [expr {$mode eq "now" ? [molinfo [dict get $entry sourceMolid] get frame] : $mode}]
            set stop $start
        }
        if {$count == 0} {
            set start 0
            set stop -1
        } elseif {$start < 0 || $start >= $count || $stop >= $count || $stop < $start} {
            ::portable_common::fail ARGUMENT "Frame selection is outside molecule [dict get $entry sourceMolid]'s $count frames."
        }
        dict set configuration molecules $id exportRange [list $start $stop]
        dict set configuration molecules $id exportSkip $skip
        dict for {view state} [dict get $configuration views] {
            if {[dict exists $state molecules $id]} {
                set frame [dict get $state molecules $id frame]
                dict set configuration views $view molecules $id frame \
                    [expr {$count == 0 ? -1 : max(0, min(($stop - $start) / $skip, ($frame - $start + $skip / 2) / $skip))}]
            }
        }
    }
    return $configuration
}

# Capture and publish a full configuration, returning a readable confirmation.
# Default to each molecule's displayed frame (-frame now).
# Use -all for all frames, -frame index for one frame, or -beg/-end for a range.
# Use -skip with a positive stride (default 1) to subsample the selected range.
# Use -validate on to verify the staged trajectory before publication.
# Use -timing on to append stage timings in milliseconds; -result dict returns them
# under timings, alongside directory, views, and diagnostics.
proc ::portable_save {args} {
    lassign [::portable_snapshot::parse_save_options $args] directory options seen
    if {[dict get $options -list]} {
        if {$directory ne ""} {
            ::portable_common::fail ARGUMENT "Use portable_save -list without an output directory."
        }
        return [::portable_common::format_catalog [::portable_snapshot::list_views] [dict get $options -result]]
    }
    if {$directory eq ""} {
        ::portable_common::fail ARGUMENT "Provide outputdir, or use portable_save -list."
    }
    set overwrite [dict get $options -overwrite]
    set validate [dict get $options -validate]
    set timing [dict get $options -timing]
    set timingTarget {}
    if {$timing} {
        set started [clock clicks -microseconds]
        set timings [dict create trajectory 0 userChannels 0 cells 0 validationReference 0 validation 0]
        set timingTarget timings
    }
    # Normalize the parent without following a final destination symlink.
    set parent [file normalize [file dirname $directory]]
    set tail [file tail $directory]
    if {$tail in {. .. {}} || ![file isdirectory $parent]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Expected a configuration directory name in an existing parent directory."
    }
    set destination [file join $parent $tail]
    ::portable_snapshot::check_destination $destination $overwrite
    set snapshot [::portable_snapshot::capture_views [dict get $options -views]]
    set snapshot [::portable_snapshot::select_export_frames $snapshot $options $seen]
    set topology [::portable_snapshot::resolve_topology_paths $snapshot \
        [dict get $options -psf] [dict get $options -topology]]
    set lock [file join $parent .$tail.portable-save.lock]
    if {[catch {open $lock {WRONLY CREAT EXCL}} channel]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot acquire destination lock $lock: $channel"
    }
    try {
        close $channel
        set channel [file tempfile stage [file join $parent .$tail.stage.XXXXXX]]
        close $channel
        file delete -- $stage
        file mkdir $stage
        set diagnostics [::portable_snapshot::stage_views $stage $snapshot $topology $validate $timingTarget]
        set exists [::portable_snapshot::check_destination $destination $overwrite]
        set diagnostics [concat $diagnostics \
            [::portable_snapshot::publish $stage $destination $exists]]
    } on error {message options} {
        if {[lindex [dict get $options -errorcode] 0] eq "PORTABLE_SNAPSHOT"} {
            return -options $options $message
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT IO} "Cannot save $destination: $message"
    } finally {
        if {[info exists stage]} {
            file delete -force -- $stage
        }
        file delete -- $lock
    }
    set views [dict keys [dict get $snapshot views]]
    set result [dict create directory $destination views $views diagnostics $diagnostics]
    if {$timing} {
        dict set timings total [expr {[clock clicks -microseconds] - $started}]
        dict for {key microseconds} $timings {
            dict set timings $key [expr {$microseconds / 1000.0}]
        }
        dict set result timings $timings
    }
    if {[dict get $options -result] eq "dict"} { return $result }
    if {$views eq "current"} {
        set message "Saved current view to $destination"
    } else {
        set message "Saved views [join $views {, }] to $destination"
    }
    foreach diagnostic $diagnostics {
        append message "\n[dict get $diagnostic message]"
    }
    if {$timing} {
        append message "\nSave timings (milliseconds):"
        foreach key {trajectory userChannels cells validationReference validation total} label {
            {Trajectory writing} {User channels} {Periodic cells}
            {Validation reference capture} {Validation process} {Total save}
        } {
            append message [format "\n  %s: %.3f" $label [dict get $timings $key]]
        }
    }
    return $message
}

# Register the snapshot loader without loading a snapshot during tool setup.
proc ::portable_snapshot::register_loader {} {
    variable loadSource
    set portable_load_library_only 1
    source $loadSource
}

::portable_snapshot::register_loader

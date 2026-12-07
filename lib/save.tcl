# VMD scene capture and topology-source resolution adapter.
namespace eval ::portable_snapshot {}

# Return inclusion metadata, current view, shared settings, and omission diagnostics.
# Read the live VMD scene without changing it and report omitted content.
proc ::portable_snapshot::capture_current_configuration {} {
    set snapshot [capture_views current]
    dict set snapshot view [dict get $snapshot views current]
    return [dict remove $snapshot catalog views]
}

# Read live molecule state keyed by VMD ID, including hidden states needed for a view union.
proc ::portable_snapshot::capture_live_view {} {
    set viewMolecules {}
    set diagnostics {}
    set planeCount [mol clipplane num]
    foreach molid [molinfo list] {
        lassign [molinfo $molid get {
            numatoms displayed fixed active frame numreps numvolumedata
        }] atomCount displayed fixed active frame repCount volumeCount

        if {$atomCount == 0 && $volumeCount == 0 && ![llength [graphics $molid list]]} {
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

    return [dict create molecules $viewMolecules colors [capture_colors] diagnostics $diagnostics]
}

# Decode graphics info as data, recovering text verbatim and resolving material IDs by name.
proc ::portable_snapshot::capture_graphics_command {info materials} {
    if {[string match {text *} $info]} {
        if {![regexp {^text (\{[^\}]*\}) \{(.*)\} size (\S+) thickness (\S+)\s*$} \
            $info -> position text size thickness]} {
            error "Unrecognized graphics text record."
        }
        return [list text [lindex $position 0] $text size $size thickness $thickness]
    }
    switch -- [lindex $info 0] {
        material {
            set index [lindex $info 1]
            if {![string is integer -strict $index] || $index < 0 || $index >= [llength $materials]} {
                error "Unavailable graphics material."
            }
            return [list material [lindex $materials $index]]
        }
        pickpoint {
            # VMD reports the generated pick tag but assigns it automatically on creation.
            return [lrange $info 0 1]
        }
    }
    return $info
}

# Return replayable graphics in draw order and append omissions for unsupported records.
proc ::portable_snapshot::capture_graphics {molid materials diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    set commands {}
    foreach index [graphics $molid list] {
        set info {}
        if {[catch {
            set info [graphics $molid info $index]
            set command [capture_graphics_command $info $materials]
            ::portable_format::validate_graphics_command $command graphics
        }]} {
            set subject "molecule $molid graphics $index"
            if {[regexp {^(color|materials?)\s} $info]} {
                lappend diagnostics [omission GRAPHICS $subject "Custom graphics on molecule $molid with unsupported styling at item $index"]
                return {}
            }
            lappend diagnostics [omission GRAPHICS $subject "Unsupported graphics item $index on molecule $molid"]
            continue
        }
        lappend commands $command
    }
    return $commands
}

# Read a fallback view state for a shared scene object absent from a historical view.
proc ::portable_snapshot::capture_object_state {molid} {
    lassign [molinfo $molid get {displayed fixed active frame}] displayed fixed active frame
    set transforms [molinfo $molid get {rotate_matrix center_matrix scale_matrix global_matrix}]
    return [dict create displayed $displayed fixed $fixed active $active frame $frame \
        transforms $transforms reps {}]
}

# Read shared labels in category order, retaining their live molecule and atom IDs.
proc ::portable_snapshot::capture_labels {} {
    set labels {}
    foreach category {Atoms Bonds Angles Dihedrals} {
        set index 0
        foreach entry [label list $category] {
            set record [dict create category $category atoms [lrange $entry 0 end-2] \
                visibility [lindex $entry end] offset [label textoffset $category $index]]
            if {$category eq "Atoms"} {
                dict set record format [label textformat $category $index]
            }
            lappend labels $record
            incr index
        }
    }
    return $labels
}

# Build an omission diagnostic from a code, affected subject, and description.
proc ::portable_snapshot::omission {code subject description} {
    return [dict create code $code subject $subject action omit \
        message "$description omitted from the scene."]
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

# Return whether a representation's style or coloring requires excluded data.
proc ::portable_snapshot::rep_requires_volume_or_orbitals {rep} {
    set style [string tolower [lindex [dict get $rep style] 0]]
    set coloring [string tolower [lindex [dict get $rep color] 0]]
    return [expr {$style in {isosurface volumeslice volumesurface fieldlines orbital} ||
        $coloring eq "volume"}]
}

# Capture color state for a saved view.
proc ::portable_snapshot::capture_colors {} {
    return [::portable_common::capture_colors]
}

# Capture shared appearance and selection macros for saving.
proc ::portable_snapshot::capture_shared {} {
    return [::portable_common::capture_shared]
}

# Return the bundle topology type for a supported extension, or an empty string.
proc ::portable_snapshot::topology_file_type {path} {
    switch -nocase -- [file extension $path] {
        .psf {return psf}
        .prmtop - .parm7 {return parm7}
        .tpr {return tpr}
        default {return {}}
    }
}

# Return distinct readable paths whose VMD type and filename agree on an allowed topology.
proc ::portable_snapshot::topologies {m allowed} {
    lassign [molinfo $m get {filename filetype}] paths types
    set found {}
    foreach path $paths type $types {
        if {$type in $allowed && [topology_file_type $path] eq $type &&
            [file isfile $path] && [file readable $path]} {
            lappend found [file normalize $path]
        }
    }
    return [lsort -unique $found]
}

# Plan topology for the scene variable named by sceneVar using parsed save
# options. Explicit assignments take priority. Append ambiguity diagnostics to
# the caller's scene and return a dict of bundle molecule IDs to paths.
# Raise PORTABLE_SNAPSHOT ARGUMENT for conflicting, repeated or out-of-scope assignments.
# Skip PSF content checks during interactive estimates only.
proc ::portable_snapshot::plan_topology {sceneVar options {preview 0}} {
    upvar 1 $sceneVar scene
    set psfs [dict get $options -psf]
    set choices [dict get $options -topology]
    dict for {id e} [dict get $scene molecules] {
        set m [dict get $e sourceMolid]
        if {[dict exists $choices $m]} {
            if {[dict get $choices $m] eq "none"} {
                if {[dict exists $psfs $m]} {
                    ::portable_common::fail ARGUMENT "Conflicting topology options for molecule $m."
                }
                dict unset choices $m
            }
        } elseif {[dict get $options -autotopology] && ![dict exists $psfs $m] && [dict get $e atomCount]} {
            set paths [topologies $m {psf parm7 tpr}]
            if {[llength $paths] == 1} {
                set path [lindex $paths 0]
                if {!$preview && [topology_file_type $path] eq "psf"} {
                    set selection [atomselect $m all]
                    try {set identities [$selection get {name resname resid segname}]} finally {$selection delete}
                    if {[catch {::portable_format::validate_psf_identities $path $identities [dict get $e atomCount]} reason]} {
                        dict lappend scene diagnostics [dict create code TOPOLOGY action warn \
                            message "Skipped automatic PSF for molecule $m. $reason"]
                        continue
                    }
                }
                dict set choices $m $path
            }
            if {[llength $paths] > 1} {
                dict lappend scene diagnostics [dict create code AMBIGUOUS action warn message "Multiple topology files for molecule $m. None included."]
            }
        }
    }
    return [resolve_topology_paths $scene $psfs $choices]
}

# Resolve requested topology sources to bundle-local IDs before writing any files.
proc ::portable_snapshot::resolve_topology_paths {snapshot psfs topology} {
    set ids {}
    dict for {id entry} [dict get $snapshot molecules] {
        if {[dict get $entry atomCount] > 0} {
            dict set ids [dict get $entry sourceMolid] $id
        }
    }
    set result {}
    foreach {mapping allowed} [list $psfs {psf} $topology {psf parm7 tpr}] {
        dict for {molid path} $mapping {
            if {![dict exists $ids $molid] || [dict exists $result [dict get $ids $molid]]} {
                return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                    "Topology assignment for molecule $molid is repeated or outside the export set."
            }
            if {$path eq "auto"} {
                set candidates [topologies $molid $allowed]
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

# VMD molecular export adapter, including unchanged channel encoding loops.
namespace eval ::portable_snapshot {}

# Select a format from VMD's loaded-file types and return it with any fallback explanation.
# Prefer trajectory inputs over coordinate formats commonly loaded as structures.
# Select DCD for read-only XTC/TRR sources and report the conversion.
proc ::portable_snapshot::select_trajectory_export_format {molid} {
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
        1 {
            set format [lindex $formats 0]
            if {$format in {xtc trr}} {
                return [dict create format dcd fallback "Selected DCD because VMD supports reading, but not writing, $format trajectories."]
            }
            return [dict create format $format fallback {}]
        }
        default {
            return [dict create format dcd fallback "Selected DCD because source formats are mixed ([join $formats {, }])."]
        }
    }
}

# Write the inclusive first/last range at positive stride skip; last -1 means the final frame.
# Return format, fallback explanation, filename, and frame count. On writer failure,
# remove partial output and report the molecule and format. Zero frames need no file.
proc ::portable_snapshot::export_trajectory {folder molid {first 0} {last -1} {skip 1}} {
    set result [select_trajectory_export_format $molid]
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

# Write molecular records into a private staging directory with no molecules entry.
# Return manifest-ready metadata and optionally write reference coordinates to scratch.
# Enable framedUserChannels to stage the new user-channel layout for internal use.
# Use frame_indices for each entry, preferring sourceFrames when present.
# Report the exported frame count.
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
        dict for {id entry} $molecules {
            if {[dict get $entry atomCount] == 0} {
                dict set manifest $id [dict filter $entry key name atomCount frameCount]
                continue
            }
            ::portable_common::progress "Writing molecule $id" [dict size $manifest] [dict size $molecules]
            set folder [file join $root $id]
            file mkdir $folder
            if {$scratch ne "" && [dict get $entry frameCount] > 0} {
                timed $timingTarget validationReference {
                    write_coordinate_reference [file join $scratch $id.bin] $entry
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
# Use frame_indices, which prefers sourceFrames when present. Leave the active
# frame unchanged and release the selection even on I/O failure.
proc ::portable_snapshot::write_coordinate_reference {path entry} {
    set molid [dict get $entry sourceMolid]
    set selection [atomselect $molid all]
    try {
        with_record_file $path channel {
            foreach frame [frame_indices $entry] {
                $selection frame $frame
                foreach row [$selection get {x y z}] {
                    ::portable_load::require_finite_numbers $row 3 "molecule $molid coordinates, frame $frame"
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
        if {!$validated} { ::portable_load::require_finite_numbers $channels 4 $subject }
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
# Use frame_indices for the trajectory, channels and cells, preferring sourceFrames when present.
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
        set trajectory [timed $timingTarget trajectory {
            write_selected_trajectory $folder $entry
        }]
        set channelsPath [file join $folder channels.bin]
        set hasUserValues 0
        with_record_file $channelsPath channels {
            with_record_file [file join $folder cells.bin] cells {
                set done 0
                foreach frame [frame_indices $entry] {
                    ::portable_common::progress "Writing frame data for molecule $molid" [incr done] [dict get $trajectory frameCount]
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
                                ::portable_load::require_finite_numbers $row 4 $subject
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
                        ::portable_load::require_finite_numbers $cell 6 "molecule $molid periodic cell, frame $frame"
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

# Save application workflow: frame selection, staging, and capture-to-publication orchestration.
namespace eval ::portable_snapshot {}

# Stage a current-only capture using the same writer as multi-view exports.
proc ::portable_snapshot::stage_current {stage snapshot {topologyPaths {}}} {
    dict set snapshot catalog {{id current note {}}}
    dict set snapshot views current [dict get $snapshot view]
    write_and_verify_staged_configuration $stage $snapshot $topologyPaths
}

# Write a private stage and return diagnostics. Run trajectory readback when validate is 1.
# Remove scratch coordinates and logs even on failure. The caller owns the stage.
# If timingVar is supplied, accumulate stage durations in the caller's dictionary.
proc ::portable_snapshot::write_and_verify_staged_configuration {stage snapshot {topologyPaths {}} {validate 0} {timingVar {}}} {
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
        ::portable_common::progress "Validating trajectories"
        timed $timingTarget validation { run_coordinate_verification $stage $scratch }
        return $diagnostics
    } finally {
        file delete -force -- $scratch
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
        set type [topology_file_type $path]
        if {$type eq ""} {
            return -code error -errorcode {PORTABLE_SNAPSHOT ARGUMENT} \
                "Unsupported topology file extension for $id: $path"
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
    set kept [stage_preserved $stage $snapshot]
    set skippedValidation {}
    if {$scratch ne ""} {
        dict for {id entry} $kept {
            if {![dict get $entry frameCount]} continue
            close [open $scratch/$id.reused w]
            lappend skippedValidation $id
        }
    }
    set molecules [dict merge $molecules $kept]
    file mkdir [file join $stage views]
    set catalog {}
    set index 0
    set openingPhoto {}
    if {[dict exists $snapshot openingPhoto]} {set openingPhoto [dict get $snapshot openingPhoto]}
    set reportViewMasterClipping 0
    foreach entry [dict get $snapshot catalog] {
        set id [dict get $entry id]
        set view [dict get $snapshot views $id]
        if {$id ne "current" && !$reportViewMasterClipping} {
            foreach state [dict values [dict get $view molecules]] {
                set clipping [lmap rep [dict get $state reps] {dict get $rep clipPlanes}]
                if {"unavailable" in $clipping} {
                    set reportViewMasterClipping 1
                    break
                }
            }
        }
        set relative views/v$index.tcldata
        with_record_file [file join $stage $relative] channel {
            puts $channel $view
        }
        if {![dict exists $snapshot invalidThumb $id]} {
            set entry [::portable_viewmaster::store_thumbnail $stage $index $entry $openingPhoto]
        }
        dict set entry file $relative
        lappend catalog $entry
        incr index
    }
    with_record_file [file join $stage shared.tcldata] channel {
        puts $channel [dict get $snapshot shared]
    }
    set diagnostics [dict get $snapshot diagnostics]
    if {[llength $skippedValidation]} {
        lappend diagnostics [dict create code REUSED_TRAJECTORIES_UNVERIFIED subject $skippedValidation action warn \
            message "Coordinate readback skipped for reused trajectories: [join $skippedValidation {, }]."]
    }
    if {$reportViewMasterClipping} {
        lappend diagnostics [dict create code CLIPPING_UNAVAILABLE subject ViewMaster action omit \
            message "ViewMaster does not record clipping planes in saved views. Clipping settings are preserved for the current display when included."]
    }
    dict for {id entry} $molecules {
        if {![dict exists $entry trajectory]} {
            continue
        }
        set trajectory [dict get $entry trajectory]
        set fallback [dict get $trajectory fallback]
        if {$fallback ne "" && [dict get $trajectory file] ne ""} {
            lappend diagnostics [dict create code TRAJECTORY_FORMAT subject $id action fallback \
                message "Molecule $id ([dict get $entry name]). $fallback"]
        }
    }
    with_record_file [file join $stage manifest.tcldata] channel {
        puts $channel [dict create owner portable-vmd-snapshot version 4 metadata [dict merge {title {} description {}} [dict filter $snapshot key title description]] initialView [dict get [lindex $catalog 0] id] \
            molecules $molecules views $catalog \
            shared shared.tcldata diagnostics $diagnostics]
    }
    write_loader [file join $stage load.tcl]
    return $diagnostics
}

# Capture, stage, optionally validate, and publish using parsed save options and seen flags.
# Return structured results; preserve existing timing, cleanup, and publication behavior.
# An optional approval contains the destination signature captured before confirmation.
proc ::portable_snapshot::save_configuration {directory options seen {approval {}}} {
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
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Expected a bundle directory name in an existing parent directory."
    }
    set destination [file join $parent $tail]
    set lock [file join $parent .$tail.portable-save.lock]
    if {[catch {open $lock {WRONLY CREAT EXCL}} channel]} {
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot acquire destination lock $lock: $channel"
    }
    set openingPhoto {}
    try {
        close $channel
        set exists [check_destination $destination $overwrite]
        set previous [expr {$exists ? [signature $destination] : {}}]
        if {$approval ne "" && $previous ne [dict get $approval signature]} {
            ::portable_common::fail DESTINATION "The destination changed after confirmation. Review it and try again."
        }
        # A topology chooser can run callbacks after view and reuse frames are planned.
        set beforePlanning {}
        foreach molid [molinfo list] {
            dict set beforePlanning $molid [::portable_common::frame_state $molid]
        }
        set capture [capture_views [dict get $options -views] openingPhoto]
        lassign [plan_save $destination $options $seen $capture] snapshot topology
        dict set snapshot openingPhoto $openingPhoto
        set frameState [export_frame_state $snapshot]
        dict for {molid state} $frameState {
            if {![dict exists $beforePlanning $molid] || [dict get $beforePlanning $molid] ne $state} {
                error "Live trajectory frames changed during save planning. Save again once the trajectories are stable."
            }
        }
        set channel [file tempfile stage [file join $parent .$tail.stage.XXXXXX]]
        close $channel
        file delete -- $stage
        file mkdir $stage
        set diagnostics [::portable_snapshot::write_and_verify_staged_configuration $stage $snapshot $topology $validate $timingTarget]
        ::portable_common::progress "Publishing bundle"
        if {[export_frame_state $snapshot] ne $frameState} {
            error "Live trajectory frames changed during export. Save again once the trajectories are stable."
        }
        validate_configuration_records $stage
        if {[dict exists $snapshot origin]} {
            set a [dict get $snapshot origin]
            if {[signature [dict get $a root]] ne [dict get $a signature]} {error "Source bundle changed during save."}
        }
        if {[expr {[file isdirectory $destination] ? [signature $destination] : {}}] ne $previous} {error "Destination changed during save."}
        set exists [::portable_snapshot::check_destination $destination $overwrite]
        set diagnostics [concat $diagnostics \
            [::portable_snapshot::publish $stage $destination $exists]]
        if {[dict exists $snapshot invalidThumb]} {
            ::portable_viewmaster::invalidate_thumbnails [dict keys [dict get $snapshot invalidThumb]]
        }
        if {[catch {saved $destination $snapshot} reason]} {
            forget_bundle $destination
            lappend diagnostics [dict create code ASSOCIATION action warn \
                message "Bundle saved, but reuse could not be registered for this session: $reason"]
        }
    } on error {message options} {
        set failure $message
        set failureOptions $options
        if {[lindex [dict get $options -errorcode] 0] ne "PORTABLE_SNAPSHOT"} {
            set failure "Cannot save $destination: $message"
            dict set failureOptions -errorcode {PORTABLE_SNAPSHOT IO}
        }
    } finally {
        if {$openingPhoto ne ""} {catch {image delete $openingPhoto}}
        set cleanup {}
        if {[info exists stage] && [catch {file delete -force -- $stage} reason]} {
            lappend cleanup "Could not remove staging directory $stage. $reason"
        }
        if {[catch {file delete -- $lock} reason]} {
            lappend cleanup "Could not remove destination lock $lock. $reason"
        }
    }
    if {[info exists failureOptions]} {
        if {[llength $cleanup]} {append failure "\n" [join $cleanup \n]}
        return -options $failureOptions $failure
    }
    foreach warning $cleanup {
        lappend diagnostics [dict create code CLEANUP action warn message $warning]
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
    return $result
}

# Capture requested views in order and assign bundle-local IDs to their union.
# If photoVar is supplied, return an optional opening thumbnail in that caller
# variable. The caller owns the image even if later view capture fails.
proc ::portable_snapshot::capture_views {{request current} {photoVar {}}} {
    if {$photoVar ne ""} {upvar 1 $photoVar openingPhoto}
    set available {}
    if {$request eq "current"} {
        set catalog {{id current note {}}}
    } else {
        set catalog [::portable_viewmaster::catalog]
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
    set reportedVolumes {}
    foreach id [dict keys $selected] {
        if {$id eq "current"} {
            if {$photoVar ne ""} {set openingPhoto [::portable_viewmaster::capture_live_thumbnail]}
            set raw [capture_live_view]
        } else {
            set raw [::portable_viewmaster::capture_saved $id]
        }
        lappend diagnostics {*}[dict get $raw diagnostics]
        dict for {molid state} [dict get $raw molecules] {
            lassign [molinfo $molid get {name numatoms numframes numvolumedata}] name atomCount frameCount volumeCount
            if {$volumeCount > 0 && ![dict exists $reportedVolumes $molid]} {
                lappend diagnostics [omission VOLUME $molid "Volumetric data on molecule $molid ($name)"]
                dict set reportedVolumes $molid 1
            }
            set reps {}
            set enabled 0
            set index -1
            foreach rep [dict get $state reps] {
                incr index
                if {[dict get $rep enabled]} {
                    set enabled 1
                }
                if {[rep_requires_volume_or_orbitals $rep]} {
                    set subject "$id molecule $molid representation $index"
                    set style [dict get $rep style]
                    set coloring [dict get $rep color]
                    lappend diagnostics [omission REP_DEPENDENCY $subject \
                        "Volumetric or orbital representation $index ($style, $coloring) on molecule $molid ($name) in view $id"]
                    continue
                }
                lappend reps $rep
            }
            dict set raw molecules $molid reps $reps
            if {$atomCount > 0 && [dict get $state displayed] && $enabled && ![dict exists $localIDs $molid]} {
                set localID m[dict size $molecules]
                dict set localIDs $molid $localID
                dict set molecules $localID [dict create sourceMolid $molid name $name \
                    atomCount $atomCount frameCount $frameCount]
            }
        }
        dict set rawViews $id $raw
    }

    set labels {}
    set objectStates {}
    set liveMolecules [molinfo list]
    foreach record [capture_labels] {
        foreach ref [dict get $record atoms] {
            set molid [lindex $ref 0]
            if {$molid ni $liveMolecules} {
                set category [dict get $record category]
                lappend diagnostics [omission LABELS $category "$category label referencing deleted molecule $molid"]
                break
            }
        }
        if {$molid ni $liveMolecules} {
            continue
        }
        set refs {}
        foreach ref [dict get $record atoms] {
            lassign $ref molid atom
            if {![dict exists $localIDs $molid]} {
                lassign [molinfo $molid get {name numatoms numframes}] name atomCount frameCount
                set localID m[dict size $molecules]
                dict set localIDs $molid $localID
                dict set molecules $localID [dict create sourceMolid $molid name $name \
                    atomCount $atomCount frameCount $frameCount]
            }
            set localID [dict get $localIDs $molid]
            lappend refs [list $localID $atom]
            if {![dict exists $objectStates $localID]} {
                dict set objectStates $localID [capture_object_state $molid]
            }
        }
        dict set record atoms $refs
        lappend labels $record
    }
    if {[llength [label list Springs]]} {
        lappend diagnostics [omission LABELS Springs "Spring labels"]
    }

    set graphics {}
    set materials [material list]
    foreach molid $liveMolecules {
        set commands [capture_graphics $molid $materials diagnostics]
        if {![llength $commands]} {
            continue
        }
        if {![dict exists $localIDs $molid]} {
            lassign [molinfo $molid get {name numatoms numframes}] name atomCount frameCount
            set localID m[dict size $molecules]
            dict set localIDs $molid $localID
            dict set molecules $localID [dict create sourceMolid $molid name $name \
                atomCount $atomCount frameCount $frameCount]
        }
        set localID [dict get $localIDs $molid]
        dict set graphics $localID $commands
        if {![dict exists $objectStates $localID]} {
            dict set objectStates $localID [capture_object_state $molid]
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
            if {[dict get $molecules $localID atomCount] == 0} {
                dict set state reps {}
            }
            dict set states $localID $state
        }
        dict set views $id [dict create molecules [dict merge $objectStates $states] colors [dict get $raw colors]]
    }
    set shared [capture_shared]
    if {[llength $labels]} {
        dict set shared labels $labels
    }
    if {[dict size $graphics]} {
        dict set shared graphics $graphics
    }
    return [dict create molecules $molecules views $views catalog [dict values $selected] \
        shared $shared diagnostics $diagnostics]
}

# List real entries, including dotfiles, in a destination or staging directory.
proc ::portable_snapshot::directory_entries {path} {
    tailcall ::portable_format::directory_entries $path
}

# Validate a configuration through the format module without sourcing loader code.
proc ::portable_snapshot::validate_configuration_records {directory} {
    return [::portable_format::validate_configuration_records $directory [list ::portable_load::require_reader]]
}

# Accept absent or empty destinations, or an exact recognized configuration with
# overwrite enabled. Reject other paths with a destination error and save guidance.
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
        if {![catch {validate_configuration_records $path} reason options]} {
            return 1
        }
        if {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VERSION}} {
            set reason "Choose a new destination. $reason"
        }
    } else {
        if {$type eq "directory"} {
            set reason "This directory already contains files. portable_save needs the path of the bundle directory to create, including its new name, rather than just its parent directory. Choose a new directory inside this one, for example: [list portable_save [file join $path figure_4]]. To intentionally replace a previously saved scene, use -overwrite on; only recognized bundle directories containing exactly the expected files can be replaced."
        } else {
            set reason "This path already exists and is not a directory. Choose a new bundle directory name in an existing parent directory."
        }
    }
    return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot replace $path. $reason"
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
                append message "\nPrevious bundle is at $backup. The destination is occupied."
            } elseif {[catch {file rename -- $backup $destination} rollback]} {
                append message "\nPrevious bundle is at $backup. Rollback failed: $rollback"
            }
        }
        return -options $options $message
    }
    if {$backup ne "" && [catch {file delete -force -- $backup} message]} {
        return [list [dict create code BACKUP_RETAINED subject $backup action warn message $message]]
    }
    return {}
}

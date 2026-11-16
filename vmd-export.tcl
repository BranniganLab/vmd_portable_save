# VMD molecular export adapter, including unchanged channel encoding loops.
namespace eval ::portable_snapshot {}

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

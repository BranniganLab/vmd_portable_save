# Configuration layout, records, and schema validation; no VMD commands.
namespace eval ::portable_format {}

# Raise a format error using the shared category contract.
proc ::portable_format::fail {code message} {
    tailcall ::portable_common::fail $code $message
}

# Check a record's dictionary shape and required keys.
proc ::portable_format::require_keys {value keys subject} {
    if {[catch {dict size $value} count] || 2 * $count != [llength $value]} {
        fail DATA "Invalid or duplicate dictionary keys in $subject."
    }
    foreach key $keys {
        if {![dict exists $value $key]} {
            fail DATA "Missing $key in $subject."
        }
    }
}

# Resolve an exact layout reference and reject missing files and symlinks.
proc ::portable_format::resolve_configuration_file {root path expected} {
    if {$path ne $expected} {
        fail DATA "Unexpected file reference '$path'; expected $expected."
    }
    set target $root
    foreach part [split $path /] {
        set target [file join $target $part]
        if {[catch {file type $target} type] || $type eq "link"} {
            fail DATA "Missing file or symbolic link in $path."
        }
    }
    if {$type ne "file" || ![file readable $target]} {
        fail DATA "Cannot read $path."
    }
    return $target
}

# Read a UTF-8 record without evaluating it.
proc ::portable_format::read_data {path} {
    set channel [open $path r]
    try {
        fconfigure $channel -encoding utf-8 -translation lf
        return [string trimright [read $channel] \n]
    } finally {
        close $channel
    }
}

# Require a fixed-width list of finite numbers.
proc ::portable_format::require_finite_numbers {values width subject} {
    if {[llength $values] != $width} {
        fail DATA "Wrong record width in $subject."
    }
    foreach value $values {
        if {![string is double -strict $value] || [catch {expr {abs($value) < Inf}} finite] || !$finite} {
            fail DATA "Non-finite or invalid number in $subject: $value."
        }
    }
}

# Check the PSF atom table against the bundle atom rows before VMD loads it.
proc ::portable_format::validate_psf_atom_order {path atoms count} {
    set identities [lmap row $atoms {
        list [lindex $row 0] [lindex $row 4] [lindex $row 5] [lindex $row 8]
    }]
    validate_psf_identities $path $identities $count
}

# Verify the PSF count and ordered name, resname, resid and segname identities.
proc ::portable_format::validate_psf_identities {path identities count} {
    set data [read_data $path]
    if {![regexp -line {^\s*PSF(?:\s|$)} $data] ||
        ![regexp -line -indices {^[ \t]*([0-9]+)[ \t]+!NATOM[^\n]*} $data header size] ||
        [string range $data {*}$size] != $count} {
        fail DATA "Invalid PSF header or atom count in $path."
    }
    set start [expr {[lindex $header 1] + 2}]
    set lines [split [string range $data $start end] \n]
    set index 0
    foreach identity $identities {
        incr index
        set fields [regexp -all -inline {\S+} [lindex $lines [expr {$index - 1}]]]
        lassign $fields serial seg resid resname name
        if {[llength $fields] < 8 || $serial ne $index || [list $name $resname $resid $seg] ne $identity} {
            fail DATA "PSF atom $index does not match captured atom order in $path."
        }
        require_finite_numbers [lrange $fields 6 7] 2 "PSF atom $index in $path"
    }
}

# Validate topology and file metadata for the given configuration version.
# Return resolved paths without reading trajectories. Optional readerCheck is a trusted
# command prefix called with format, molecule ID, and trajectory/topology at the original check points.
proc ::portable_format::validate_molecule_records {root id entry {version 2} {readerCheck {}}} {
    require_keys $entry {name atomCount frameCount} $id
    set count [dict get $entry atomCount]
    set frameCount [dict get $entry frameCount]
    if {$count eq "0" && $frameCount eq "0" && [dict size $entry] == 3} {
        return [dict create entry $entry]
    }
    require_keys $entry {atoms bonds trajectory cells} $id
    if {![string is integer -strict $count] || $count <= 0 ||
        ![string is integer -strict $frameCount] || $frameCount < 0} {
        fail DATA "Invalid atom or frame count for $id."
    }
    set data {}
    foreach field {atoms bonds} {
        set path [dict get $entry $field]
        dict set data $field [read_data [resolve_configuration_file $root $path molecules/$id/$field.tcldata]]
    }
    set atoms [dict get $data atoms]
    require_keys $atoms {fields rows} "$id atoms"
    set fields {name type element atomicnumber resname resid insertion chain segname altloc occupancy beta mass charge radius}
    if {[lrange [dict get $atoms fields] 0 end] ne $fields ||
        [llength [dict get $atoms rows]] != $count || [llength [dict get $data bonds]] != $count} {
        fail DATA "Invalid atom or bond table for $id."
    }
    foreach row [dict get $atoms rows] {
        if {[llength $row] != [llength $fields]} {
            fail DATA "Invalid atom row width for $id."
        }
        require_finite_numbers [lrange $row 10 14] 5 "$id atoms"
        if {![string is integer -strict [lindex $row 3]] || ![string is integer -strict [lindex $row 5]]} {
            fail DATA "Invalid atomic number or residue ID for $id."
        }
        if {[string trim [lindex $row 6]] ne ""} {
            fail CAPABILITY "Non-default insertion codes cannot be loaded for $id."
        }
    }
    set edges {}
    set atom 0
    foreach row [dict get $data bonds] {
        foreach triple $row {
            lassign $triple neighbor order type
            if {[llength $triple] != 3 || ![string is integer -strict $neighbor] ||
                $neighbor < 0 || $neighbor >= $count || $neighbor == $atom ||
                [dict exists $edges $atom $neighbor]} {
                fail DATA "Invalid bond on atom $atom for $id."
            }
            require_finite_numbers [list $order] 1 "$id bond order"
            dict set edges $atom $neighbor [list $order $type]
        }
        incr atom
    }
    dict for {atom neighbors} $edges {
        dict for {neighbor bond} $neighbors {
            if {![dict exists $edges $neighbor $atom] || [dict get $edges $neighbor $atom] ne $bond} {
                fail DATA "Nonreciprocal bond on atom $atom for $id."
            }
        }
    }
    set trajectory [dict get $entry trajectory]
    require_keys $trajectory {format file} "$id trajectory"
    set format [dict get $trajectory format]
    set path [dict get $trajectory file]
    if {![regexp {^[a-z0-9][a-z0-9_+-]*$} $format] || ($frameCount == 0 && $path ne "")} {
        fail DATA "Invalid trajectory reference for $id."
    }
    if {$frameCount > 0} {
        set path [resolve_configuration_file $root $path molecules/$id/trajectory.$format]
        if {[file size $path] == 0} {
            fail DATA "Empty $format trajectory for $id."
        }
        if {$readerCheck ne ""} {
            {*}$readerCheck $format $id trajectory
        }
        dict set data trajectory [dict create format $format file $path]
    }
    set encoding dense
    if {$version in {3 4}} {
        require_keys $entry {channelsEncoding} $id
        set encoding [dict get $entry channelsEncoding]
        if {($encoding ni {zero framed-v1} && !($version == 4 && $encoding eq "dense")) || ($frameCount == 0 && $encoding ne "zero")} {
            fail DATA "Invalid user-channel encoding for $id."
        }
    }
    dict set data channelsEncoding $encoding
    if {$encoding eq "zero"} {
        if {[dict exists $entry channels]} {
            fail DATA "Unexpected channel file reference for all-zero molecule $id."
        }
    } else {
        require_keys $entry {channels} $id
        set path [resolve_configuration_file $root [dict get $entry channels] molecules/$id/channels.bin]
        set size [file size $path]
        set denseSize [expr {16 * $count * $frameCount}]
        if {($encoding eq "dense" && $size != $denseSize) ||
            ($encoding eq "framed-v1" && ($size < $frameCount || $size > $denseSize + $frameCount))} {
            fail DATA "Wrong binary record size in $id channels."
        }
        dict set data channels $path
    }
    set path [resolve_configuration_file $root [dict get $entry cells] molecules/$id/cells.bin]
    if {[file size $path] != 48 * $frameCount} {
        fail DATA "Wrong binary record count in $id cells."
    }
    dict set data cells $path
    dict set data entry $entry
    if {[dict exists $entry topology]} {
        set topology [dict get $entry topology]
        require_keys $topology {type file} "$id topology"
        set type [dict get $topology type]
        if {$type ni {psf parm7 tpr}} {
            fail DATA "Unsupported bundled topology type '$type' for $id."
        }
        set path [resolve_configuration_file $root [dict get $topology file] molecules/$id/structure.$type]
        if {$readerCheck ne ""} {
            {*}$readerCheck $type $id topology
        }
        if {$type eq "psf"} {
            validate_psf_atom_order $path [dict get $atoms rows] $count
        }
        dict set data topology [dict create type $type file $path]
    }
    return $data
}

# List real entries including dotfiles, excluding the directory navigation entries.
proc ::portable_format::directory_entries {path} {
    return [lsort -unique [lsearch -all -inline -not -regexp \
        [glob -nocomplain -tails -directory $path * .*] {^\.\.?$}]]
}

# Return a cheap change detector for immutable bundle files without reading trajectories.
proc ::portable_format::signature {root} {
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

# Check a directory against the exact layout declared by validated manifest data.
proc ::portable_format::check_inventory {directory manifest} {
    set top {manifest.tcldata load.tcl shared.tcldata views}
    set molecules [dict get $manifest molecules]
    set atomMolecules {}
    dict for {id entry} $molecules {
        if {[dict get $entry atomCount] > 0} {
            lappend atomMolecules $id
        }
    }
    if {[llength $atomMolecules]} {
        lappend top molecules
        if {[directory_entries [file join $directory molecules]] ne [lsort $atomMolecules]} {
            fail DATA "Unexpected entries in the molecules directory."
        }
    }
    if {[directory_entries $directory] ne [lsort $top] ||
        [file type [file join $directory load.tcl]] ne "file"} {
        fail DATA "Unexpected bundle contents or invalid load entrypoint."
    }
    set views {}
    foreach entry [dict get $manifest views] {
        lappend views [file tail [dict get $entry file]]
        if {[dict exists $entry thumbnail] && [file exists $directory/[dict get $entry thumbnail]]} {
            lappend views [file tail [dict get $entry thumbnail]]
        }
    }
    if {[directory_entries [file join $directory views]] ne [lsort $views]} {
        fail DATA "Unexpected entries in the views directory."
    }
    dict for {id entry} $molecules {
        if {[dict get $entry atomCount] == 0} {
            continue
        }
        set folder [file join $directory molecules $id]
        set files {atoms.tcldata bonds.tcldata cells.bin}
        if {[dict exists $entry channels]} {
            lappend files channels.bin
        }
        if {[dict get $entry trajectory file] ne ""} {
            lappend files [file tail [dict get $entry trajectory file]]
        }
        if {[dict exists $entry topology]} {
            lappend files [file tail [dict get $entry topology file]]
        }
        if {[directory_entries $folder] ne [lsort $files]} {
            fail DATA "Unexpected files for molecule $id."
        }
    }
}

# Read the manifest and check its owner and supported version.
proc ::portable_format::read_manifest {root} {
    set manifest [read_data [resolve_configuration_file $root manifest.tcldata manifest.tcldata]]
    require_keys $manifest {owner version} manifest
    if {[dict get $manifest owner] ne "portable-vmd-snapshot"} {
        fail DATA "Unsupported bundle owner in manifest.tcldata."
    }
    set version [dict get $manifest version]
    if {$version eq "1"} {
        fail VERSION "Version 1 bundles require their included loader. Open the bundle with that loader before saving again."
    }
    if {$version ni {2 3 4}} {
        fail VERSION "Unsupported bundle version $version. Expected version 2, 3 or 4."
    }
    return $manifest
}

# Combine existing title and description metadata into one editable note.
proc ::portable_format::bundle_note {manifest} {
    set paragraphs {}
    foreach key {title description} {
        if {[dict exists $manifest metadata $key] && [dict get $manifest metadata $key] ne ""} {
            lappend paragraphs [dict get $manifest metadata $key]
        }
    }
    return [join $paragraphs \n\n]
}

# Return display metadata and validated optional thumbnail paths without reading molecular data.
proc ::portable_format::bundle_preview {root} {
    set manifest [read_manifest $root]
    set views {}
    set index 0
    foreach entry [dict get $manifest views] {
        set view [dict filter $entry key id note]
        if {[dict exists $entry thumbnail] && ![catch {
            resolve_configuration_file $root [dict get $entry thumbnail] views/v$index.png
        } path]} {
            dict set view thumbnailPath $path
        }
        lappend views $view
        incr index
    }
    set initialView [dict get $manifest initialView]
    return [dict create note [bundle_note $manifest] molecules [dict get $manifest molecules] views $views initialView $initialView]
}

# Preflight the ordered view catalog, molecule files, and all frame references.
# Optional readerCheck is passed to molecular validation for environment capability checks.
proc ::portable_format::validate_configuration_records {root {readerCheck {}}} {
    set manifest [read_manifest $root]
    set version [dict get $manifest version]
    if {$version == 4 && [dict exists $manifest metadata]} {
        require_keys [dict get $manifest metadata] {title description} metadata
    }
    require_keys $manifest {initialView molecules views shared diagnostics} manifest
    set catalog {}
    set views {}
    set index 0
    foreach entry [dict get $manifest views] {
        require_keys $entry {id note file} manifest-view
        set id [dict get $entry id]
        if {$id eq "" || [dict exists $views $id]} {
            fail DATA "Empty or duplicate view ID '$id'."
        }
        set view [read_data [resolve_configuration_file $root [dict get $entry file] views/v$index.tcldata]]
        if {[dict exists $entry thumbnail]} {
            set thumb [dict get $entry thumbnail]
            if {$version != 4 || $thumb ne "views/v$index.png"} {fail DATA "Invalid thumbnail for $id."}
            if {[file exists $root/$thumb] && [file type $root/$thumb] ne "file"} {fail DATA "Unsafe thumbnail for $id."}
        }
        dict set views $id $view
        lappend catalog [dict remove $entry file]
        incr index
    }
    if {![llength $catalog] || [dict get [lindex $catalog 0] id] ne [dict get $manifest initialView]} {
        fail DATA "The first catalog view must be the initial view."
    }
    set shared [read_data [resolve_configuration_file $root [dict get $manifest shared] shared.tcldata]]
    require_keys $shared {materials display selectionMacros} shared
    validate_material_records [dict get $shared materials]
    set molecules {}
    require_keys [dict get $manifest molecules] {} manifest-molecules
    dict for {id entry} [dict get $manifest molecules] {
        if {![regexp {^m(0|[1-9][0-9]*)$} $id]} {
            fail DATA "Invalid molecule ID: $id."
        }
        if {[dict exists $entry sourceFrames]} {
            set frames [dict get $entry sourceFrames]
            if {[llength $frames] != [dict get $entry frameCount]} {fail DATA "Invalid frame map for $id."}
            set previous -1
            foreach f $frames {
                if {![string is integer -strict $f] || $f <= $previous} {fail DATA "Unordered frame map for $id."}
                set previous $f
            }
        }
        dict set molecules $id [validate_molecule_records $root $id $entry $version $readerCheck]
    }
    set graphics {}
    if {[dict exists $shared graphics]} {
        set graphics [dict get $shared graphics]
        require_keys $graphics {} graphics
        dict for {id commands} $graphics {
            if {![dict exists $molecules $id] || [catch {llength $commands} count] || !$count} {
                fail DATA "Invalid graphics records for $id."
            }
            foreach command $commands {
                validate_graphics_command $command "$id graphics"
            }
        }
    }
    dict for {id data} $molecules {
        if {[dict get $data entry atomCount] == 0 && ![dict exists $graphics $id]} {
            fail DATA "Missing graphics records for $id."
        }
    }
    if {[dict exists $shared labels]} {
        validate_label_records [dict get $shared labels] $molecules
    }
    dict for {id view} $views {
        validate_view_record $view $molecules
    }
    check_inventory $root $manifest
    return [dict create manifest $manifest catalog $catalog molecules $molecules views $views shared $shared]
}

# Validate the replayable graphics subset as argument lists before calling VMD.
proc ::portable_format::validate_graphics_command {command subject} {
    set shapes {
        point {1 0 {}}
        pickpoint {1 0 {}}
        line {2 0 {style width}}
        triangle {3 0 {}}
        trinorm {6 0 {}}
        tricolor {6 3 {}}
        sphere {1 0 {radius resolution}}
        cylinder {2 0 {radius resolution filled}}
        cone {2 0 {radius radius2 resolution}}
        text {1 1 {size thickness}}
        color {0 1 {}}
        material {0 1 {}}
        materials {0 1 {}}
    }
    if {[catch {llength $command} length] || !$length} {
        fail DATA "Invalid command in $subject."
    }
    set operation [lindex $command 0]
    if {![dict exists $shapes $operation]} {
        fail DATA "Unsupported graphics command '$operation' in $subject."
    }
    lassign [dict get $shapes $operation] vectors values allowed
    set fixed [expr {1 + $vectors + $values}]
    if {$length < $fixed || ($length - $fixed) % 2} {
        fail DATA "Invalid arguments for $operation in $subject."
    }
    foreach vector [lrange $command 1 $vectors] {
        require_finite_numbers $vector 3 $subject
    }
    switch -- $operation {
        color - tricolor {
            foreach index [lrange $command [expr {1 + $vectors}] [expr {$fixed - 1}]] {
                if {![regexp {^(0|[1-9][0-9]*)$} $index] || ![string is integer -strict $index]} {
                    fail DATA "Invalid color index in $subject."
                }
            }
        }
        materials {
            if {[lindex $command 1] ni {0 1 on off}} {
                fail DATA "Invalid materials setting in $subject."
            }
        }
        material {
            if {[lindex $command 1] eq ""} {
                fail DATA "Missing material name in $subject."
            }
        }
    }
    set seen {}
    foreach {option value} [lrange $command $fixed end] {
        if {$option ni $allowed || $option in $seen} {
            fail DATA "Invalid $operation option '$option' in $subject."
        }
        lappend seen $option
        switch -- $option {
            style {
                if {$value ni {solid dashed}} {
                    fail DATA "Invalid line style in $subject."
                }
            }
            resolution - width - filled {
                if {![string is integer -strict $value]} {
                    fail DATA "Invalid $option in $subject."
                }
            }
            default {
                require_finite_numbers [list $value] 1 $subject
            }
        }
    }
}

# Validate label categories, atom references, visibility, and text properties.
proc ::portable_format::validate_label_records {labels molecules} {
    set widths {Atoms 1 Bonds 2 Angles 3 Dihedrals 4}
    set seen {}
    if {[catch {llength $labels}]} {
        fail DATA "Invalid label records."
    }
    foreach record $labels {
        require_keys $record {category atoms visibility offset} label
        set category [dict get $record category]
        set atoms [dict get $record atoms]
        if {![dict exists $widths $category] || [catch {llength $atoms} count] ||
            $count != [dict get $widths $category] || [dict get $record visibility] ni {show hide}} {
            fail DATA "Invalid label category, atom count, or visibility."
        }
        set refs {}
        foreach ref $atoms {
            if {[catch {llength $ref} count] || $count != 2} {
                fail DATA "Invalid atom reference in $category label."
            }
            lassign $ref id index
            if {![dict exists $molecules $id] || ![string is integer -strict $index] ||
                $index < 0 || $index >= [dict get $molecules $id entry atomCount]} {
                fail DATA "Invalid atom reference in $category label."
            }
            lappend refs [list $id [expr {int($index)}]]
        }
        if {[dict exists $seen $category $refs] || [dict exists $seen $category [lreverse $refs]]} {
            fail DATA "Duplicate $category label."
        }
        dict set seen $category $refs 1
        set offset [dict get $record offset]
        if {[catch {llength $offset}]} {
            fail DATA "Invalid text offset in $category label."
        }
        require_finite_numbers $offset 2 "$category label text offset"
        if {$category eq "Atoms"} {
            require_keys $record {format} label
        }
    }
}

# Validate a view's molecule references, frames, transforms, and rep records.
proc ::portable_format::validate_view_record {view molecules} {
    require_keys $view {molecules colors} view
    require_keys [dict get $view molecules] {} view-molecules
    dict for {id state} [dict get $view molecules] {
        require_keys $state {frame displayed fixed active transforms reps} "$id view"
        if {![dict exists $molecules $id]} {
            fail DATA "Unknown molecule $id in the view."
        }
        set frame [dict get $state frame]
        set count [dict get $molecules $id entry frameCount]
        if {![string is integer -strict $frame] ||
            ($count == 0 && $frame != -1) || ($count > 0 && ($frame < 0 || $frame >= $count))} {
            fail DATA "Invalid selected frame for $id."
        }
        if {[llength [dict get $state transforms]] != 4} {
            fail DATA "Invalid transforms for $id."
        }
        foreach matrix [dict get $state transforms] {
            if {[llength $matrix] != 4} {
                fail DATA "Invalid matrix for $id."
            }
            foreach row $matrix {
                require_finite_numbers $row 4 "$id transform"
            }
        }
        if {[dict get $molecules $id entry atomCount] == 0 && [llength [dict get $state reps]]} {
            fail DATA "Unexpected atom representations for graphics-only molecule $id."
        }
        foreach rep [dict get $state reps] {
            require_keys $rep {style selection color material enabled periodicDirections periodicImages
                selectionUpdate colorUpdate scaleRange smoothing drawFrames clipPlanes} "$id representation"
        }
    }
}

namespace eval ::portable_snapshot {}

# Write a self-contained loader from the registered library source list and startup wrapper.
# Read trusted sources as UTF-8; output failures propagate to staging cleanup.
proc ::portable_snapshot::write_loader {path} {
    variable loadSource
    with_record_file $path output {
        puts $output {namespace eval ::portable_startup {
    variable scriptDir [file dirname [file normalize [info script]]]
}}
        foreach sourcePath [concat [::portable_load::library_sources [file dirname $loadSource]] \
            [list $loadSource]] {
            set input [open $sourcePath r]
            try {
                fconfigure $input -encoding utf-8 -translation lf
                set code [read $input]
                if {$sourcePath eq $loadSource} {
                    set marker "# Standalone startup begins here.\n"
                    set offset [string first $marker $code]
                    if {$offset < 0} { error "Missing standalone startup boundary in $loadSource." }
                    set code [string range $code [expr {$offset + [string length $marker]}] end]
                }
                puts $output $code
            } finally {
                close $input
            }
        }
    }
}

# Validate material dictionaries and optional emission fields before scene changes.
# Legacy records may omit either field; present values must be finite RGB/scalar data.
proc ::portable_format::validate_material_records {materials} {
    require_keys $materials {} materials
    dict for {name properties} $materials {
        require_keys $properties {} "material $name"
        foreach {property width} {emission 3 emissionpower 1} {
            if {[dict exists $properties $property]} {
                require_finite_numbers [dict get $properties $property] $width "material $name $property"
            }
        }
    }
}

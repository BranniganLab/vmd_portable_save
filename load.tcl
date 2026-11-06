# Standalone load entrypoint copied verbatim into a staged snapshot.
namespace eval ::portable_load {}

# Raise a load error with a portable snapshot error code.
proc ::portable_load::fail {code message} {
    return -code error -errorcode [list PORTABLE_SNAPSHOT $code] $message
}

# Check a record's dictionary shape and required keys.
proc ::portable_load::require_keys {value keys subject} {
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
proc ::portable_load::bundle_file {root path expected} {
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
proc ::portable_load::read_data {path} {
    set channel [open $path r]
    try {
        fconfigure $channel -encoding utf-8 -translation lf
        return [string trimright [read $channel] \n]
    } finally {
        close $channel
    }
}

# Require a fixed-width list of finite numbers.
proc ::portable_load::numbers {values width subject} {
    if {[llength $values] != $width} {
        fail DATA "Wrong record width in $subject."
    }
    foreach value $values {
        if {![string is double -strict $value] || [catch {expr {abs($value) < Inf}} finite] || !$finite} {
            fail DATA "Non-finite or invalid number in $subject: $value."
        }
    }
}

# Check the PSF atom table against the captured atom order before VMD loads it.
proc ::portable_load::check_psf {path atoms count} {
    set data [read_data $path]
    if {![regexp -line {^\s*PSF(?:\s|$)} $data] ||
        ![regexp -line -indices {^[ \t]*([0-9]+)[ \t]+!NATOM[^\n]*} $data header size] ||
        [string range $data {*}$size] != $count} {
        fail DATA "Invalid PSF header or atom count in $path."
    }
    set start [expr {[lindex $header 1] + 2}]
    set lines [split [string range $data $start end] \n]
    set index 0
    foreach row $atoms {
        incr index
        set fields [regexp -all -inline {\S+} [lindex $lines [expr {$index - 1}]]]
        lassign $fields serial seg resid resname name
        if {[llength $fields] < 8 || $serial ne $index || [list $name $resname $resid $seg] ne
            [list [lindex $row 0] [lindex $row 4] [lindex $row 5] [lindex $row 8]]} {
            fail DATA "PSF atom $index does not match captured atom order in $path."
        }
        numbers [lrange $fields 6 7] 2 "PSF atom $index in $path"
    }
}

# Preflight and load molecular records as data, including bonds and every frame.
proc ::portable_load::read_molecule {root id entry} {
    require_keys $entry {name atomCount frameCount atoms bonds frames cells} $id
    set count [dict get $entry atomCount]
    set frameCount [dict get $entry frameCount]
    if {![string is integer -strict $count] || $count <= 0 ||
        ![string is integer -strict $frameCount] || $frameCount < 0} {
        fail DATA "Invalid atom or frame count for $id."
    }
    set data {}
    foreach field {atoms bonds frames cells} {
        set path [dict get $entry $field]
        dict set data $field [read_data [bundle_file $root $path molecules/$id/$field.tcldata]]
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
        numbers [lrange $row 10 14] 5 "$id atoms"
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
            numbers [list $order] 1 "$id bond order"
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
    set frames [split [dict get $data frames] \n]
    set cells [split [dict get $data cells] \n]
    if {[llength $frames] != $frameCount || [llength $cells] != $frameCount} {
        fail DATA "Wrong frame or cell count for $id."
    }
    foreach frame $frames cell $cells {
        if {[llength $frame] != $count} {
            fail DATA "Wrong coordinate atom count for $id."
        }
        foreach row $frame {
            numbers $row 7 "$id frame"
        }
        numbers $cell 6 "$id cell"
    }
    dict set data frames $frames
    dict set data cells $cells
    dict set data entry $entry
    if {[dict exists $entry psf]} {
        if {[dict exists $entry topology]} {
            fail DATA "Multiple topology references for $id."
        }
        dict set entry topology [dict create type psf file [dict get $entry psf]]
    }
    if {[dict exists $entry topology]} {
        set topology [dict get $entry topology]
        require_keys $topology {type file} "$id topology"
        set type [dict get $topology type]
        if {$type ni {psf parm7 tpr}} {
            fail DATA "Unsupported bundled topology type '$type' for $id."
        }
        set path [bundle_file $root [dict get $topology file] molecules/$id/structure.$type]
        if {[list {mol file reader} $type] ni [plugin list {mol file reader}]} {
            fail CAPABILITY "VMD lacks the $type topology reader for $id."
        }
        if {$type eq "psf"} {
            check_psf $path [dict get $atoms rows] $count
        }
        dict set data topology [dict create type $type file $path]
    }
    return $data
}

# Preflight the ordered view catalog, molecule files, and all frame references.
proc ::portable_load::preflight {root} {
    set manifest [read_data [bundle_file $root manifest.tcldata manifest.tcldata]]
    require_keys $manifest {owner version initialView molecules views shared diagnostics} manifest
    if {[dict get $manifest owner] ne "portable-vmd-snapshot" || [dict get $manifest version] ne "1"} {
        fail DATA "Unsupported full configuration owner or version in manifest.tcldata."
    }
    set catalog {}
    set views {}
    set index 0
    foreach entry [dict get $manifest views] {
        require_keys $entry {id note file} manifest-view
        set id [dict get $entry id]
        if {$id eq "" || [dict exists $views $id]} {
            fail DATA "Empty or duplicate view ID '$id'."
        }
        set view [read_data [bundle_file $root [dict get $entry file] views/v$index.tcldata]]
        dict set views $id $view
        lappend catalog [dict remove $entry file]
        incr index
    }
    if {![llength $catalog] || [dict get [lindex $catalog 0] id] ne [dict get $manifest initialView]} {
        fail DATA "The first catalog view must be the initial view."
    }
    set shared [read_data [bundle_file $root [dict get $manifest shared] shared.tcldata]]
    require_keys $shared {materials display selectionMacros} shared
    set molecules {}
    require_keys [dict get $manifest molecules] {} manifest-molecules
    dict for {id entry} [dict get $manifest molecules] {
        if {![regexp {^m(0|[1-9][0-9]*)$} $id]} {
            fail DATA "Invalid molecule ID: $id."
        }
        dict set molecules $id [read_molecule $root $id $entry]
    }
    dict for {id view} $views {
        validate_view $view $molecules
    }
    return [dict create manifest $manifest catalog $catalog molecules $molecules views $views shared $shared]
}

# Validate a view's molecule references, frames, transforms, and rep records.
proc ::portable_load::validate_view {view molecules} {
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
                numbers $row 4 "$id transform"
            }
        }
        foreach rep [dict get $state reps] {
            require_keys $rep {style selection color material enabled periodicDirections periodicImages
                selectionUpdate colorUpdate scaleRange smoothing drawFrames clipPlanes} "$id representation"
        }
    }
}

# Validate the topology reader's atom order and discard any embedded coordinates.
proc ::portable_load::prepare_topology {molid data} {
    set selection [atomselect $molid all]
    try {
        set expected {}
        foreach row [dict get $data atoms rows] {
            lappend expected [list [lindex $row 0] [lindex $row 4] [lindex $row 5] [lindex $row 8]]
        }
        set actual [$selection get {name resname resid segname}]
        if {[llength $actual] != [llength $expected]} {
            fail DATA "Bundled topology atom count differs from the captured data."
        }
        foreach row $actual saved $expected {
            if {[lrange $row 0 end] ne $saved} {
                fail DATA "Bundled topology atom order or identifiers differ from the captured data."
            }
        }
    } finally {
        $selection delete
    }
    set count [molinfo $molid get numframes]
    if {$count > 0} {
        animate delete beg 0 end [expr {$count - 1}] $molid
    }
}

# Check VMD's queryable visual capabilities before creating any molecules.
# In best effort, remove unsupported settings and reps and record the omissions.
proc ::portable_load::preflight_visual {bundle policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    set displaySettings [dict get $bundle shared display]
    dict for {setting value} $displaySettings {
        if {$setting eq "lights"} {
            if {![catch {light num} count]} {
                dict for {index light} $value {
                    if {$index >= $count} {
                        visual $policy diagnostics "light $index" {error "Light index is unavailable."}
                        dict unset bundle shared display lights $index
                    }
                }
                continue
            }
            set reason $count
        } elseif {![catch {display get $setting} reason]} {
            continue
        }
        visual $policy diagnostics "display $setting" {error $reason}
        dict unset bundle shared display $setting
    }

    set defaults {}
    foreach property {style color} {
        dict set defaults $property [mol default $property]
    }
    try {
        dict for {viewID view} [dict get $bundle views] {
            dict for {id state} [dict get $view molecules] {
                set reps {}
                set index -1
                foreach rep [dict get $state reps] {
                    incr index
                    set subject "$viewID $id representation $index"
                    set before [llength $diagnostics]
                    visual $policy diagnostics $subject {
                        foreach property {style color} {
                            mol default $property [dict get $rep $property]
                        }
                        set name [dict get $rep material]
                        if {$name ni [material list] && ![dict exists $bundle shared materials $name]} {
                            error "Material '$name' is unavailable."
                        }
                        set planes [dict get $rep clipPlanes]
                        if {$planes ne "unavailable" && [dict size $planes]} {
                            set count [mol clipplane num]
                            foreach plane [dict keys $planes] {
                                if {$plane >= $count} {
                                    error "Clip plane $plane is unavailable."
                                }
                            }
                        }
                    }
                    if {[llength $diagnostics] == $before} {
                        lappend reps $rep
                    }
                }
                dict set bundle views $viewID molecules $id reps $reps
            }
        }
    } finally {
        dict for {property value} $defaults {
            mol default $property $value
        }
    }
    return $bundle
}

# Populate a newly allocated molecule from validated molecular records.
proc ::portable_load::populate {molid data} {
    set atoms [dict get $data atoms]
    set rows [dict get $atoms rows]
    set selection [atomselect $molid all]
    try {
        if {[$selection num] != [llength $rows]} {
            fail DATA "Loaded atom count differs from the captured records."
        }
        set index 0
        foreach field [dict get $atoms fields] {
            if {$field ne "insertion"} {
                $selection set $field [lmap row $rows {lindex $row $index}]
            }
            incr index
        }
        set neighbors {}
        set orders {}
        set types {}
        foreach row [dict get $data bonds] {
            lappend neighbors [lmap triple $row {lindex $triple 0}]
            lappend orders [lmap triple $row {lindex $triple 1}]
            lappend types [lmap triple $row {lindex $triple 2}]
        }
        $selection setbonds $neighbors
        $selection setbondorders $orders
        $selection setbondtypes $types
        mol reanalyze $molid
        set index 0
        foreach frame [dict get $data frames] cell [dict get $data cells] {
            animate dup $molid
            $selection frame $index
            $selection set {x y z user user2 user3 user4} $frame
            molinfo $molid set frame $index
            molinfo $molid set {a b c alpha beta gamma} $cell
            incr index
        }
    } finally {
        $selection delete
    }
}

# Apply a visual operation or record its failure under best-effort policy.
proc ::portable_load::visual {policy diagnosticsVar subject script} {
    upvar 1 $diagnosticsVar diagnostics
    if {[catch {uplevel 1 $script} message]} {
        if {$policy eq "strict"} {
            fail CAPABILITY "Cannot load $subject: $message"
        }
        lappend diagnostics [dict create code UNSUPPORTED_VISUAL subject $subject action omit message $message]
    }
}

# Load global materials, display settings, lighting and selection macros.
proc ::portable_load::apply_shared {shared policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    dict for {name properties} [dict get $shared materials] {
        visual $policy diagnostics "material $name" {
            if {$name ni [material list]} {
                material add $name
            }
            dict for {property value} $properties {
                material change $property $name $value
            }
        }
    }
    dict for {setting value} [dict get $shared display] {
        if {$setting eq "lights"} {
            dict for {index light} $value {
                visual $policy diagnostics "light $index" {
                    light $index pos [dict get $light position]
                    light $index [dict get $light enabled]
                    light $index [dict get $light highlighted]
                }
            }
        } elseif {$setting in {nearclip farclip}} {
            visual $policy diagnostics "display $setting" {display $setting set $value}
        } else {
            visual $policy diagnostics "display $setting" {display $setting $value}
        }
    }
    dict for {name selection} [dict get $shared selectionMacros] {
        visual $policy diagnostics "selection macro $name" {atomselect macro $name $selection}
    }
}

# Load the global palette, limiting molecule-name assignments to imported molecules.
proc ::portable_load::apply_colors {colors mapping policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    dict for {name rgb} [dict get $colors rgb] {
        visual $policy diagnostics "color $name" {color change rgb $name {*}$rgb}
    }
    set names {}
    dict for {id molid} $mapping {
        lappend names [lindex [molinfo $molid get name] 0]
    }
    dict for {category items} [dict get $colors assignments] {
        dict for {item value} $items {
            if {$category eq "Molecule" && $item ni $names} {
                continue
            }
            # Some VMD categories list historical items that are not present in a fresh session.
            visual $policy diagnostics "color assignment $category $item" {color $category $item $value}
        }
    }
    dict for {setting value} [dict get $colors scale] {
        visual $policy diagnostics "color scale $setting" {color scale $setting $value}
    }
}

# Add one representation, including its frame-dependent and clipping controls.
proc ::portable_load::add_rep {molid rep state} {
    mol addrep $molid
    mol modstyle $rep $molid {*}[dict get $state style]
    mol modselect $rep $molid [dict get $state selection]
    mol modcolor $rep $molid {*}[dict get $state color]
    mol modmaterial $rep $molid [dict get $state material]
    lassign [molinfo $molid get [list [list rep $rep] [list selection $rep] \
        [list color $rep] [list material $rep]]] style selection coloring material
    if {![string equal -nocase [lindex $style 0] [lindex [dict get $state style] 0]] ||
        $selection ne [dict get $state selection] ||
        ![string equal -nocase [lindex $coloring 0] [lindex [dict get $state color] 0]] ||
        $material ne [dict get $state material]} {
        fail CAPABILITY "VMD did not apply the requested representation settings."
    }
    mol showperiodic $molid $rep [dict get $state periodicDirections]
    mol numperiodic $molid $rep [dict get $state periodicImages]
    mol selupdate $rep $molid [dict get $state selectionUpdate]
    mol colupdate $rep $molid [dict get $state colorUpdate]
    mol scaleminmax $molid $rep {*}[dict get $state scaleRange]
    mol smoothrep $molid $rep [dict get $state smoothing]
    mol drawframes $molid $rep [dict get $state drawFrames]
    set planes [dict get $state clipPlanes]
    if {$planes ne "unavailable"} {
        dict for {index plane} $planes {
            foreach property {center normal color status} {
                mol clipplane $property $index $rep $molid [dict get $plane $property]
            }
        }
    }
    mol showrep $molid $rep [dict get $state enabled]
}

# Apply a view only to its imported molecules and the shared global palette.
proc ::portable_load::apply_view {view mapping policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    apply_colors [dict get $view colors] $mapping $policy diagnostics
    dict for {id molid} $mapping {
        if {![dict exists $view molecules $id]} {
            mol off $molid
            continue
        }
        set state [dict get $view molecules $id]
        for {set rep [expr {[molinfo $molid get numreps] - 1}]} {$rep >= 0} {incr rep -1} {
            mol delrep $rep $molid
        }
        if {[dict get $state frame] >= 0} {
            molinfo $molid set frame [dict get $state frame]
        }
        molinfo $molid set {rotate_matrix center_matrix scale_matrix global_matrix} [dict get $state transforms]
        foreach flag {displayed fixed active} {
            molinfo $molid set $flag [dict get $state $flag]
        }
        foreach rep [dict get $state reps] {
            set index [molinfo $molid get numreps]
            visual $policy diagnostics "$id representation $index" {
                try {
                    add_rep $molid $index $rep
                } on error {message options} {
                    if {[molinfo $molid get numreps] > $index} {
                        mol delrep $index $molid
                    }
                    return -options $options $message
                }
            }
        }
    }
}

# Load the bundle. On reconstruction failure remove newly created molecules.
proc ::portable_load::load {root policy {viewID {}}} {
    if {$policy ni {strict best-effort}} {
        fail ARGUMENT "Unknown load policy '$policy'."
    }
    try {
        set bundle [preflight $root]
    } on error {message options} {
        if {[lindex [dict get $options -errorcode] 0] eq "PORTABLE_SNAPSHOT"} {
            return -options $options $message
        }
        fail DATA "Cannot read full configuration at $root: $message"
    }
    set manifest [dict get $bundle manifest]
    if {$viewID eq ""} {
        set viewID [dict get $manifest initialView]
    }
    if {![dict exists $bundle views $viewID]} {
        fail ARGUMENT "Unknown view '$viewID'. Available views: [dict keys [dict get $bundle views]]."
    }
    set diagnostics [dict get $manifest diagnostics]
    set bundle [preflight_visual $bundle $policy diagnostics]
    set existing [molinfo list]
    set transforms {rotate_matrix center_matrix scale_matrix global_matrix}
    set previous {}
    foreach molid $existing {
        dict set previous $molid [molinfo $molid get $transforms]
    }
    set previousTop [molinfo top]
    if {[llength $existing]} {
        set message "Existing molecules are retained. Global appearance may change."
        puts stderr "Portable configuration warning: $message"
        lappend diagnostics [dict create code OCCUPIED_WORKSPACE subject workspace action warn message $message]
    }
    set mapping {}
    try {
        dict for {id data} [dict get $bundle molecules] {
            if {[dict exists $data topology]} {
                set topology [dict get $data topology]
                set molid [mol new [dict get $topology file] type [dict get $topology type] waitfor all]
                prepare_topology $molid $data
            } else {
                set molid [mol new atoms [dict get $data entry atomCount]]
            }
            dict set mapping $id $molid
            mol rename $molid [dict get $data entry name]
            populate $molid $data
        }
        apply_shared [dict get $bundle shared] $policy diagnostics
        apply_view [dict get $bundle views $viewID] $mapping $policy diagnostics
    } on error {message options} {
        foreach molid [molinfo list] {
            if {$molid ni $existing} {
                mol delete $molid
            }
        }
        return -options $options $message
    } finally {
        dict for {molid matrices} $previous {
            molinfo $molid set $transforms $matrices
        }
        if {$previousTop >= 0} {
            mol top $previousTop
        }
    }
    variable active
    set active [dict create catalog [dict get $bundle catalog] \
        views [dict get $bundle views] mapping $mapping policy $policy directory $root]
    return [dict create directory $root view $viewID views [dict keys [dict get $bundle views]] \
        molecules $mapping diagnostics $diagnostics]
}

# Return preflight data when called by the saver, without reconstructing anything.
if {[info exists portable_load_preflight_only] && $portable_load_preflight_only} {
    return [::portable_load::preflight $portable_load_validation_root]
}

# List loaded views in catalog order or apply the requested view by ID.
proc ::portable_view {command args} {
    if {![info exists ::portable_load::active]} {
        ::portable_load::fail ARGUMENT "No full configuration has been loaded."
    }
    set active $::portable_load::active
    if {$command eq "list" && [llength $args] == 0} {
        return [dict get $active catalog]
    }
    if {$command eq "show" && [llength $args] == 1} {
        set id [lindex $args 0]
        if {[dict exists $active views $id]} {
            set diagnostics {}
            ::portable_load::apply_view [dict get $active views $id] [dict get $active mapping] \
                [dict get $active policy] diagnostics
            return [dict create directory [dict get $active directory] view $id \
                views [dict keys [dict get $active views]] molecules [dict get $active mapping] diagnostics $diagnostics]
        }
        ::portable_load::fail ARGUMENT "Unknown view '$id'. Available views: [dict keys [dict get $active views]]."
    }
    ::portable_load::fail ARGUMENT "Use portable_view list or portable_view show id."
}

# Parse a directory and named options, rejecting missing values and repeated flags.
proc ::portable_load::parse_options {arguments defaults} {
    set directory {}
    if {[llength $arguments] && ![string match -* [lindex $arguments 0]]} {
        set directory [lindex $arguments 0]
        set arguments [lrange $arguments 1 end]
    }
    set seen {}
    while {[llength $arguments]} {
        set option [lindex $arguments 0]
        set arguments [lrange $arguments 1 end]
        if {![dict exists $defaults $option] || $option in $seen} {
            fail ARGUMENT "Unknown or repeated option '$option'."
        }
        lappend seen $option
        if {$option eq "-list"} {
            dict set defaults $option 1
        } else {
            if {![llength $arguments] || [string match -* [lindex $arguments 0]]} {
                fail ARGUMENT "Option $option requires a value."
            }
            dict set defaults $option [lindex $arguments 0]
            set arguments [lrange $arguments 1 end]
        }
    }
    if {[dict get $defaults -result] ni {message dict}} {
        fail ARGUMENT "Use -result message or dict."
    }
    if {[dict get $defaults -list]} {
        foreach option $seen {
            if {$option ni {-list -result}} {
                fail ARGUMENT "Use -list alone or with -result message or dict."
            }
        }
    }
    return [list $directory $defaults $seen]
}

# Format a view catalog for the console, or return its records for scripts.
proc ::portable_load::format_catalog {catalog format} {
    if {$format eq "dict"} {
        return $catalog
    }
    if {![llength $catalog]} {
        return "No views available."
    }
    set lines [list "Available views"]
    foreach entry $catalog {
        set line "  [dict get $entry id]"
        set note [dict get $entry note]
        if {$note ne ""} {
            append line " — [string map [list \n { } \r { } \t { }] $note]"
        }
        lappend lines $line
    }
    return [join $lines \n]
}

# Format a successful load or switch, including diagnostics not already printed.
proc ::portable_load::format_result {result format message} {
    if {$format eq "dict"} {
        return $result
    }
    foreach diagnostic [dict get $result diagnostics] {
        if {[dict get $diagnostic code] ne "OCCUPIED_WORKSPACE"} {
            append message "\n[dict get $diagnostic message]"
        }
    }
    return $message
}

# Load a snapshot directory, inspect its catalog, or operate on the active snapshot.
# Listing creates no molecules. Switching reuses the active snapshot's molecules.
# Return a readable confirmation by default, or structured data with -result dict.
proc ::portable_load {args} {
    lassign [::portable_load::parse_options $args \
        [dict create -list 0 -view {} -compatibility strict -result message]] directory options seen
    if {$directory ne ""} {
        set directory [file normalize $directory]
    }
    if {[dict get $options -compatibility] ni {strict best-effort}} {
        ::portable_load::fail ARGUMENT "Use -compatibility strict or best-effort."
    }
    if {[dict get $options -list]} {
        if {$directory eq ""} {
            set catalog [portable_view list]
        } else {
            set catalog [dict get [::portable_load::preflight $directory] catalog]
        }
        return [::portable_load::format_catalog $catalog [dict get $options -result]]
    }
    if {$directory eq ""} {
        if {"-view" ni $seen || "-compatibility" in $seen || [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Provide inputdir, or use -list or -view with an active full configuration."
        }
        set result [portable_view show [dict get $options -view]]
        set message "Switched to [dict get $result view]"
    } else {
        if {"-view" in $seen && [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Option -view requires a view ID."
        }
        set result [::portable_load::load $directory [dict get $options -compatibility] [dict get $options -view]]
        set message "Loaded full configuration from [dict get $result directory]"
    }
    return [::portable_load::format_result $result [dict get $options -result] $message]
}

# Register commands without loading when sourced by portable_save.tcl.
if {[info exists portable_load_library_only] && $portable_load_library_only} {
    return
}

return [portable_load [file dirname [file normalize [info script]]] \
    -compatibility [expr {[info exists portable_load_policy] ? $portable_load_policy : "strict"}] \
    -result [expr {[info exists portable_load_result] ? $portable_load_result : "message"}]]

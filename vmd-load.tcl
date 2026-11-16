# VMD reconstruction and appearance adapter; stream processing remains unchanged.
namespace eval ::portable_load {}

# Require a VMD file reader; invoked at the original molecular preflight check points.
proc ::portable_load::require_reader {format id kind} {
    if {[list {mol file reader} $format] ni [plugin list {mol file reader}]} {
        fail CAPABILITY "VMD lacks the $format $kind reader for $id."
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
# Optional timingVar names a caller-owned dictionary of stage microseconds.
proc ::portable_load::populate {molid data {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    set atoms [dict get $data atoms]
    set rows [dict get $atoms rows]
    set selection [atomselect $molid all]
    try {
        timed $timingTarget metadata {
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
        }
        if {[dict get $data entry frameCount] > 0} {
            restore_auxiliary $molid $selection $data $timingTarget
        }
    } finally {
        $selection delete
    }
}

# Validate a fixed-width list of decoded user-channel floats in one error boundary.
# binary scan already supplies numeric values; abs rejects NaN and the comparison
# rejects infinities. Check every value before assignment and preserve DATA errors.
proc ::portable_load::channel_numbers {values width subject} {
    if {[llength $values] != $width} { fail DATA "Wrong record width in $subject." }
    set value {}
    if {[catch {
        foreach value $values {
            if {!(abs($value) < Inf)} { error nonfinite }
        }
    }]} {
        fail DATA "Non-finite or invalid number in $subject: $value."
    }
}

# Read and validate a fixed-width binary record from a channel.
# validator is an internal procedure name (default numbers); channel_numbers uses
# bulk finite checks for decoded channel floats. Do not choose it from file data.
proc ::portable_load::read_binary {channel bytes format width subject {validator numbers}} {
    set data [read $channel $bytes]
    if {[string length $data] != $bytes || [binary scan $data $format values] != 1} {
        fail DATA "Truncated binary record in $subject."
    }
    $validator $values $width $subject
    return $values
}

# Apply an atom-ordered flat list of user-channel values to a selection.
proc ::portable_load::set_user_channel_rows {selection values} {
    set rows {}
    foreach {user user2 user3 user4} $values {
        lappend rows [list $user $user2 $user3 $user4]
    }
    $selection set {user user2 user3 user4} $rows
}

# Apply sorted sparse channel entries in one assignment. Use a subset when it
# is small, and otherwise fill a dense frame to avoid parsing a long selection.
proc ::portable_load::set_sparse_user_channels {molid selection frame atoms indices values} {
    # Entry count is an upper bound on the number of selected atoms.
    if {[llength $indices] * 20 <= $atoms} {
        set selectedAtoms {}
        set rows {}
        set previousAtom -1
        set row {0.0 0.0 0.0 0.0}
        foreach index $indices value $values {
            set atom [expr {$index / 4}]
            if {$atom != $previousAtom} {
                if {$previousAtom >= 0} {
                    lappend rows $row
                }
                lappend selectedAtoms $atom
                set previousAtom $atom
                set row {0.0 0.0 0.0 0.0}
            }
            lset row [expr {$index % 4}] $value
        }
        lappend rows $row
        set subset [atomselect $molid "index $selectedAtoms" frame $frame]
        try {
            $subset set {user user2 user3 user4} $rows
        } finally {
            $subset delete
        }
    } else {
        set flat [lrepeat [expr {4 * $atoms}] 0.0]
        foreach index $indices value $values {
            lset flat $index $value
        }
        set_user_channel_rows $selection $flat
    }
}

# Read and apply one framed user-channel record to a freshly loaded frame.
# Reject unknown tags, truncated records, and invalid sparse entries.
proc ::portable_load::restore_user_channel_frame {channel molid selection frame atoms subject} {
    lassign [read_binary $channel 1 c 1 $subject] tag
    switch -- $tag {
        0 { return }
        1 {
            lassign [read_binary $channel 4 iu 1 $subject] count
            set width [expr {4 * $atoms}]
            if {$count < 1 || $width > 0x100000000 || 4 + 8 * $count >= 4 * $width} {
                fail DATA "Invalid sparse user-channel count in $subject."
            }
            set indices [read_binary $channel [expr {4 * $count}] iu* $count $subject]
            set values [read_binary $channel [expr {4 * $count}] r* $count $subject channel_numbers]
            set previous -1
            foreach index $indices value $values {
                if {$index <= $previous || $index >= $width || $value == 0.0} {
                    fail DATA "Invalid sparse user-channel entry in $subject."
                }
                set previous $index
            }
            set_sparse_user_channels $molid $selection $frame $atoms $indices $values
        }
        2 {
            set values [read_binary $channel [expr {16 * $atoms}] r* [expr {4 * $atoms}] $subject channel_numbers]
            set_user_channel_rows $selection $values
        }
        default { fail DATA "Unknown user-channel frame tag $tag in $subject." }
    }
}

# Restore user channels and periodic cells from separate streams. Fresh frames
# already supply zeros for omitted channels. Reject incomplete or extra records.
# Optional timingVar names a caller-owned dictionary of stage microseconds.
proc ::portable_load::restore_auxiliary {molid selection data {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    set frames [dict get $data entry frameCount]
    set atoms [dict get $data entry atomCount]
    set encoding dense
    if {[dict exists $data channelsEncoding]} {
        set encoding [dict get $data channelsEncoding]
    }
    set channels {}
    try {
        switch -- $encoding {
            dense - framed-v1 { set channels [open [dict get $data channels] rb] }
            zero {}
            default { fail DATA "Unknown user-channel encoding '$encoding'." }
        }
        set cells [open [dict get $data cells] rb]
        try {
            for {set frame 0} {$frame < $frames} {incr frame} {
                timed $timingTarget userChannels {
                    if {$channels ne ""} {
                        set subject "molecule $molid user channels, frame $frame"
                        $selection frame $frame
                        if {$encoding eq "framed-v1"} {
                            restore_user_channel_frame $channels $molid $selection $frame $atoms $subject
                        } else {
                            set values [read_binary $channels [expr {16 * $atoms}] r* [expr {4 * $atoms}] $subject channel_numbers]
                            set_user_channel_rows $selection $values
                        }
                    }
                }
                timed $timingTarget cells {
                    set cell [read_binary $cells 48 q6 6 "molecule $molid periodic cell, frame $frame"]
                    molinfo $molid set frame $frame
                    molinfo $molid set {a b c alpha beta gamma} $cell
                }
            }
            if {($channels ne "" && [read $channels 1] ne "") || [read $cells 1] ne ""} {
                fail DATA "Extra binary records for molecule $molid."
            }
        } finally {
            close $cells
        }
    } finally {
        if {$channels ne ""} {
            close $channels
        }
    }
}

# Read the saved trajectory into a newly allocated molecule and check its dimensions.
proc ::portable_load::load_trajectory {molid id data} {
    if {[dict exists $data trajectory]} {
        set type [dict get $data trajectory format]
        set path [dict get $data trajectory file]
        if {[catch {mol addfile $path type $type waitfor all molid $molid} message]} {
            fail DATA "Cannot read $type trajectory for $id. $message"
        }
    }
    if {[molinfo $molid get {numatoms numframes}] ne
        [list [dict get $data entry atomCount] [dict get $data entry frameCount]]} {
        fail DATA "Loaded trajectory atom or frame count differs from the manifest for $id."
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

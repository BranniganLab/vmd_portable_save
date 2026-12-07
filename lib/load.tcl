# Load implementation: reconstruction, workflow, session ownership, and public commands.
# Direct sourcing registers definitions only; standalone startup stays in the root entrypoint.
namespace eval ::portable_load {
    variable scriptDir [file dirname [file normalize [info script]]]
}
if {![llength [info commands ::portable_common::parse_options]]} {
    source $::portable_load::scriptDir/common.tcl
}
if {![llength [info commands ::portable_format::validate_configuration_records]]} {
    source $::portable_load::scriptDir/format.tcl
}

# Single active scene registry; sourcing definitions preserves existing state.
namespace eval ::portable_session {}

# Register a successful load and its verified frame counts and deletion generations.
# Empty registries used for library initialization need no frame state.
proc ::portable_session::register {catalog views mapping policy directory {frames {}}} {
    variable active
    set active [dict create catalog $catalog views $views mapping $mapping policy $policy directory $directory frames $frames]
}

# Return the active scene record, or the existing no-configuration argument error.
# No molecule-liveness or schema checks are added at this boundary.
proc ::portable_session::current {} {
    variable active
    if {![info exists active]} {
        ::portable_common::fail ARGUMENT "No scene has been loaded."
    }
    return $active
}

# Return the active scene's catalog in its original order without querying VMD.
proc ::portable_session::catalog {} {
    return [dict get [current] catalog]
}

# Apply a cached view by ID using the registered mapping and compatibility policy.
# Check every mapping before changing colors or representations. Appended frames
# preserve indices, but deletion or a missing molecule requires a fresh load.
proc ::portable_session::show {id} {
    set active [current]
    if {[dict exists $active views $id]} {
        foreach m [dict values [dict get $active mapping]] {
            if {![dict exists $active frames $m] || $m ni [molinfo list]} {
                ::portable_common::fail DATA "Cannot verify molecule $m. Reload the bundle before switching views."
            }
            lassign [dict get $active frames $m] count generation
            lassign [::portable_common::frame_state $m] now currentGeneration
            if {$now < $count || $generation != $currentGeneration} {
                ::portable_common::fail DATA "Frame indices for molecule $m may have changed. Reload the bundle before switching views."
            }
        }
        set diagnostics {}
        ::portable_load::apply_view [dict get $active views $id] [dict get $active mapping] \
            [dict get $active policy] diagnostics
        return [dict create directory [dict get $active directory] view $id \
            views [dict keys [dict get $active views]] molecules [dict get $active mapping] diagnostics $diagnostics]
    }
    ::portable_common::fail ARGUMENT "Unknown view '$id'. Available views: [dict keys [dict get $active views]]."
}

# VMD reconstruction and appearance adapter; stream processing remains unchanged.
namespace eval ::portable_load {}

# Require a VMD file reader; invoked at the original molecular preflight check points.
proc ::portable_load::require_reader {format id kind} {
    if {[list {mol file reader} $format] ni [plugin list {mol file reader}]} {
        fail CAPABILITY "VMD lacks the $format $kind reader for $id."
    }
}

# Validate the topology reader's atom order and discard any embedded coordinates.
proc ::portable_load::validate_topology_and_clear_frames {molid data} {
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

# Set and return a supported representation style for preflight and reconstruction.
# Retry known three-parameter styles on older VMD when both extra fields are zero.
# Propagate VMD's rejection when the style has no supported equivalent.
proc ::portable_load::check_rep_style {style} {
    if {![catch {mol default style $style} message options]} {
        return $style
    }
    if {[string tolower [lindex $style 0]] in {licorice newcartoon} &&
        [llength $style] == 6 && [lindex $style 4] == 0 && [lindex $style 5] == 0} {
        set shorterStyle [lrange $style 0 3]
        if {![catch {mol default style $shorterStyle}]} {
            return $shorterStyle
        }
    }
    return -options $options $message
}

# Check VMD's queryable visual capabilities before creating any molecules.
# In best effort, remove unsupported settings and reps and record the omissions.
proc ::portable_load::check_and_filter_visual_settings {bundle policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    set displaySettings [dict get $bundle shared display]
    dict for {setting value} $displaySettings {
        if {$setting eq "lights"} {
            if {![catch {light num} count]} {
                dict for {index light} $value {
                    if {$index >= $count} {
                        apply_visual_with_policy $policy diagnostics "light $index" {error "Light index is unavailable."}
                        dict unset bundle shared display lights $index
                    }
                }
                continue
            }
            set reason $count
        } elseif {$setting eq "axes"} {
            if {![catch {axes locations} locations]} {
                if {$value in $locations} {
                    continue
                }
                set reason "Axes location '$value' is unavailable."
            } else {
                set reason $locations
            }
        } elseif {$setting eq "size"} {
            if {![catch {display get size} reason]} {
                if {![catch {llength $value} count] && $count == 2 &&
                    [string is integer -strict [lindex $value 0]] && [lindex $value 0] > 0 &&
                    [string is integer -strict [lindex $value 1]] && [lindex $value 1] > 0} {
                    continue
                }
                set reason "Viewport size must contain two positive integers."
            }
        } elseif {$setting in {stereo rendermode {stage location}}} {
            set query [dict get [dict create stereo {display get stereomodes} \
                rendermode {display get rendermodes} {stage location} {stage locations}] $setting]
            if {![catch {{*}$query} reason]} {
                if {$value in $reason} {
                    continue
                }
                set reason "Setting '$value' is unavailable."
            }
        } elseif {$setting in {{stage size} {stage panels} {label textsize} {label textthickness}}} {
            if {![catch {{*}$setting} reason]} {
                continue
            }
        } elseif {![catch {display get $setting} reason]} {
            continue
        }
        apply_visual_with_policy $policy diagnostics "display $setting" {error $reason}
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
                    apply_visual_with_policy $policy diagnostics $subject {
                        dict set rep style [check_rep_style [dict get $rep style]]
                        mol default color [dict get $rep color]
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

# Restore atom metadata, bonds, user channels, and cells from validated records.
# Optional timingVar names a caller-owned dictionary of stage microseconds.
proc ::portable_load::restore_molecular_records {molid data {timingVar {}}} {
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
            restore_user_channels_and_cells $molid $selection $data $timingTarget
        }
    } finally {
        $selection delete
    }
}

# Validate a fixed-width list of decoded user-channel floats in one error boundary.
# binary scan already supplies numeric values; abs rejects NaN and the comparison
# rejects infinities. Check every value before assignment and preserve DATA errors.
proc ::portable_load::require_finite_channel_values {values width subject} {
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
# validator is a trusted internal procedure name, defaulting to require_finite_numbers.
# require_finite_channel_values checks decoded floats in bulk. Never select it from file data.
proc ::portable_load::read_binary {channel bytes format width subject {validator require_finite_numbers}} {
    set data [read $channel $bytes]
    if {[string length $data] != $bytes || [binary scan $data $format values] != 1} {
        fail DATA "Truncated binary record in $subject."
    }
    $validator $values $width $subject
    return $values
}

# Apply an atom-ordered flat list of user-channel values to a selection.
proc ::portable_load::set_user_channels_from_flat_values {selection values} {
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
        set_user_channels_from_flat_values $selection $flat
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
            set values [read_binary $channel [expr {4 * $count}] r* $count $subject require_finite_channel_values]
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
            set values [read_binary $channel [expr {16 * $atoms}] r* [expr {4 * $atoms}] $subject require_finite_channel_values]
            set_user_channels_from_flat_values $selection $values
        }
        default { fail DATA "Unknown user-channel frame tag $tag in $subject." }
    }
}

# Restore user channels and periodic cells from separate streams. Fresh frames
# already supply zeros for omitted channels. Reject incomplete or extra records.
# Optional timingVar names a caller-owned dictionary of stage microseconds.
proc ::portable_load::restore_user_channels_and_cells {molid selection data {timingVar {}}} {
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
                ::portable_common::progress "Restoring frame data" $frame $frames
                timed $timingTarget userChannels {
                    if {$channels ne ""} {
                        set subject "molecule $molid user channels, frame $frame"
                        $selection frame $frame
                        if {$encoding eq "framed-v1"} {
                            restore_user_channel_frame $channels $molid $selection $frame $atoms $subject
                        } else {
                            set values [read_binary $channels [expr {16 * $atoms}] r* [expr {4 * $atoms}] $subject require_finite_channel_values]
                            set_user_channels_from_flat_values $selection $values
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
proc ::portable_load::apply_visual_with_policy {policy diagnosticsVar subject script} {
    upvar 1 $diagnosticsVar diagnostics
    if {[catch {uplevel 1 $script} message]} {
        if {$policy eq "strict"} {
            fail CAPABILITY "Cannot load $subject: $message"
        }
        lappend diagnostics [dict create code UNSUPPORTED_VISUAL subject $subject action omit message $message]
    }
}

# Load shared appearance; unsupported material properties fail in strict mode or
# produce individual omission diagnostics in best-effort mode.
# Optionally record newly created materials and macros in caller rollback lists.
proc ::portable_load::apply_shared {shared policy diagnosticsVar {createdVar {}} {macrosVar {}}} {
    if {$macrosVar ne ""} {upvar 1 $macrosVar createdMacros}
    if {$createdVar ne ""} {upvar 1 $createdVar created}
    upvar 1 $diagnosticsVar diagnostics
    dict for {name properties} [dict get $shared materials] {
        apply_visual_with_policy $policy diagnostics "material $name" {
            if {$name ni [material list]} {
                material add $name
                if {$createdVar ne ""} {lappend created $name}
            }
        }
        dict for {property value} $properties {
            apply_visual_with_policy $policy diagnostics "material $name $property" {
                if {$property eq "emission"} {
                    material change emission $name {*}$value
                } else {
                    material change $property $name $value
                }
            }
        }
    }
    dict for {setting value} [dict get $shared display] {
        if {$setting eq "lights"} {
            dict for {index light} $value {
                apply_visual_with_policy $policy diagnostics "light $index" {
                    light $index pos [dict get $light position]
                    light $index [dict get $light enabled]
                    light $index [dict get $light highlighted]
                }
            }
        } elseif {$setting eq "axes"} {
            apply_visual_with_policy $policy diagnostics "display axes" {axes location $value}
        } elseif {$setting eq "size"} {
            apply_visual_with_policy $policy diagnostics "display size" {display resize {*}$value}
        } elseif {$setting in {{stage location} {stage size} {stage panels} {label textsize} {label textthickness}}} {
            apply_visual_with_policy $policy diagnostics $setting {{*}$setting $value}
        } elseif {$setting in {nearclip farclip}} {
            apply_visual_with_policy $policy diagnostics "display $setting" {display $setting set $value}
        } else {
            apply_visual_with_policy $policy diagnostics "display $setting" {display $setting $value}
        }
    }
    if {$macrosVar ne ""} {set originalMacros [atomselect macro]}
    dict for {name selection} [dict get $shared selectionMacros] {
        apply_visual_with_policy $policy diagnostics "selection macro $name" {
            atomselect macro $name $selection
            if {$macrosVar ne "" && $name ni $originalMacros} {lappend createdMacros $name}
        }
    }
}

# Load the global palette, limiting molecule-name assignments to imported molecules.
# Restore color assignments, scale settings, and any saved ramp. Create missing
# category entries and record unsupported color operations in diagnosticsVar.
proc ::portable_load::apply_colors {colors mapping policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    dict for {name rgb} [dict get $colors rgb] {
        apply_visual_with_policy $policy diagnostics "color $name" {color change rgb $name {*}$rgb}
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
            apply_visual_with_policy $policy diagnostics "color assignment $category $item" {
                if {$item ni [colorinfo category $category]} {
                    color add item $category $item $value
                } else {
                    color $category $item $value
                }
            }
        }
    }
    dict for {setting value} [dict get $colors scale] {
        apply_visual_with_policy $policy diagnostics "color scale $setting" {color scale $setting $value}
    }
    if {[dict exists $colors ramp]} {
        # Setting the scale rebuilds the ramp, so apply the saved RGB values last.
        apply_visual_with_policy $policy diagnostics "color ramp" {
            set index [colorinfo num]
            set ramp [dict get $colors ramp]
            if {[llength $ramp] != [colorinfo max] - $index} {
                error "The saved color ramp has a different number of entries."
            }
            foreach rgb $ramp {
                color change rgb $index {*}$rgb
                incr index
            }
        }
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
            apply_visual_with_policy $policy diagnostics "$id representation $index" {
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

# Restore labels on imported molecules. Remove a partially configured label on error.
proc ::portable_load::apply_labels {labels mapping policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    set restored {}
    try {
        foreach record $labels {
            set category [dict get $record category]
            set atoms {}
            foreach ref [dict get $record atoms] {
                lassign $ref id index
                lappend atoms "[dict get $mapping $id]/[expr {int($index)}]"
            }
            apply_visual_with_policy $policy diagnostics "$category label [join $atoms { }]" {
                set index [llength [label list $category]]
                try {
                    label add $category {*}$atoms
                    if {[llength [label list $category]] != $index + 1} {
                        error "VMD did not create the label."
                    }
                    label textoffset $category $index [dict get $record offset]
                    if {$category eq "Atoms"} {
                        label textformat $category $index [dict get $record format]
                    }
                    if {[dict get $record visibility] eq "hide"} {
                        label hide $category $index
                    }
                    lappend restored [list $category $index]
                } on error {message options} {
                    if {[llength [label list $category]] > $index} {
                        label delete $category $index
                    }
                    return -options $options $message
                }
            }
        }
    } on error {message options} {
        foreach entry [lreverse $restored] {
            label delete {*}$entry
        }
        return -options $options $message
    }
}

# Replay each molecule's graphics together so a failed style cannot affect later primitives.
proc ::portable_load::apply_graphics {graphics mapping policy diagnosticsVar} {
    upvar 1 $diagnosticsVar diagnostics
    set maxColor [colorinfo max]
    dict for {id commands} $graphics {
        set molid [dict get $mapping $id]
        apply_visual_with_policy $policy diagnostics "$id custom graphics" {
            try {
                foreach command $commands {
                    set operation [lindex $command 0]
                    if {$operation in {color tricolor}} {
                        set first [expr {$operation eq "color" ? 1 : 7}]
                        foreach index [lrange $command $first end] {
                            if {$index >= $maxColor} {
                                error "Graphics color index $index is unavailable."
                            }
                        }
                    }
                    graphics $molid {*}$command
                }
            } on error {message options} {
                graphics $molid delete all
                return -options $options $message
            }
        }
    }
}

# Load application workflow: preflight, reconstruct, restore appearance, register active state.
namespace eval ::portable_load {}

# Reject changes to the source or imported trajectories while rollback is possible.
# Editable ViewMaster restoration also requires the imported molecules to be the entire scene.
proc ::portable_load::verify_reconstruction {root signature frames {native 0}} {
    if {[catch {::portable_format::signature $root} current] || $current ne $signature} {
        if {[llength [info commands ::portable_snapshot::forget_bundle]]} {
            ::portable_snapshot::forget_bundle $root
        }
        fail DATA "The bundle changed during loading. Load it again."
    }
    dict for {m expected} $frames {
        if {$m ni [molinfo list] || [::portable_common::frame_state $m] ne $expected} {
            fail DATA "Molecule $m frames changed during loading. Load the bundle again."
        }
    }
    if {$native && [lsort -integer [molinfo list]] ne [lsort -integer [dict keys $frames]]} {
        fail DATA "The molecule list changed during ViewMaster restoration. Load the bundle again."
    }
}

# Accept reconstruction and register reuse before either rollback scope closes.
# Report unrelated registration errors as warnings after checking the bundle again.
proc ::portable_load::accept_reconstruction {root signature frames native trackReuse manifest mapping diagnosticsVar links} {
    upvar 1 $diagnosticsVar diagnostics
    verify_reconstruction $root $signature $frames $native
    if {!$trackReuse} return
    try {
        ::portable_snapshot::loaded $root $manifest $mapping $links $signature
    } trap {PORTABLE_SNAPSHOT DATA} {reason options} {
        ::portable_snapshot::forget_bundle $root
        return -options $options $reason
    } on error {reason} {
        verify_reconstruction $root $signature $frames $native
        ::portable_snapshot::forget_bundle $root
        lappend diagnostics [dict create code ASSOCIATION action warn \
            message "Bundle loaded, but reuse could not be registered for this session: $reason"]
    }
}

# Load a scene and roll back imported molecules and appearance on failure.
# Report session restoration warnings alongside the original error or in result diagnostics.
# Optional timingVar accumulates stage microseconds in the caller's dictionary.
# When native is true, require and call ::portable_viewmaster::prepare before
# import, then accept the reconstructed scene inside ::portable_viewmaster::restore.
# Raise an error if ViewMaster integration was requested but prepare is unavailable.
proc ::portable_load::load {root policy {viewID {}} {timingVar {}} {native 0}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    if {$policy ni {strict best-effort}} {
        fail ARGUMENT "Unknown load policy '$policy'."
    }
    set trackReuse [llength [info commands ::portable_snapshot::loaded]]
    try {
        ::portable_format::resolve_configuration_file $root manifest.tcldata manifest.tcldata
        set initialSignature [::portable_format::signature $root]
        set bundle [timed $timingTarget preflight { validate_configuration_records $root }]
    } on error {message options} {
        if {[lindex [dict get $options -errorcode] 0] eq "PORTABLE_SNAPSHOT"} {
            return -options $options $message
        }
        fail DATA "Cannot read bundle at $root: $message"
    }
    set manifest [dict get $bundle manifest]
    if {$viewID eq ""} {
        set viewID [dict get $manifest initialView]
    }
    if {![dict exists $bundle views $viewID]} {
        fail ARGUMENT "Unknown view '$viewID'. Available views: [dict keys [dict get $bundle views]]."
    }
    set diagnostics [dict get $manifest diagnostics]
    set bundle [timed $timingTarget preflight { check_and_filter_visual_settings $bundle $policy diagnostics }]
    set undo {}
    if {$native} {
        if {![llength [info commands ::portable_viewmaster::prepare]]} {error "Source portable_save.tcl for ViewMaster integration or use -viewmaster off."}
        ::portable_viewmaster::prepare
    }
    set existing [molinfo list]
    set transforms {rotate_matrix center_matrix scale_matrix global_matrix}
    set previous {}
    foreach molid $existing {
        dict set previous $molid [molinfo $molid get $transforms]
    }
    set previousTop [molinfo top]
    if {[llength $existing]} {
        set message "Existing molecules are retained. Global appearance may change."
        puts stderr "Portable Save warning: $message"
        lappend diagnostics [dict create code OCCUPIED_WORKSPACE subject workspace action warn message $message]
    }
    # The Colvars Dashboard auto-attaches on structure creation, before
    # VMD has read the trajectory. Defer only its unattached callback.
    set dashboardTrace {write ::cv_dashboard::update_mol_list}
    set deferDashboard [expr {[info exists ::cv_dashboard::mol] && $::cv_dashboard::mol == -1 &&
        $dashboardTrace in [trace info variable ::vmd_initialize_structure]}]
    if {$deferDashboard} {
        trace remove variable ::vmd_initialize_structure {*}$dashboardTrace
    }
    set mapping {}
    set frames {}
    # Keep a standalone observer for subsequent switches. A failed load removes
    # only the observer it installed, preserving any previously active scene.
    set traces [trace info execution ::animate]
    set addTrace [expr {[list {enter leave} ::portable_snapshot::invalidate_deleted_frames] ni $traces &&
        [list {enter leave} ::portable_common::deleted_frames] ni $traces}]
    set logTrace {write ::portable_common::logged_frame_deletion}
    set addLogTrace [expr {$logTrace ni [trace info variable ::vmd_logfile]}]
    set createdMaterials {}
    set createdMacros {}
    set failure {}
    set warnings {}
    try {
        if {$addTrace} {trace add execution ::animate {enter leave} ::portable_common::deleted_frames}
        if {$addLogTrace} {trace add variable ::vmd_logfile {*}$logTrace}
        dict for {id data} [dict get $bundle molecules] {
            ::portable_common::progress "Loading molecule $id" [dict size $mapping] [dict size [dict get $bundle molecules]]
            timed $timingTarget metadata {
                if {[dict get $data entry atomCount] == 0} {
                    set molid [mol new]
                } elseif {[dict exists $data topology]} {
                    set topology [dict get $data topology]
                    set molid [mol new [dict get $topology file] type [dict get $topology type] waitfor all]
                } else {
                    set molid [mol new atoms [dict get $data entry atomCount]]
                }
                dict set mapping $id $molid
                if {[dict exists $data topology]} {validate_topology_and_clear_frames $molid $data}
                mol rename $molid [dict get $data entry name]
            }
            # Topology cleanup may legitimately delete frames. Start tracking immediately afterward.
            set state [::portable_common::frame_state $molid]
            dict set frames $molid [list [dict get $data entry frameCount] [lindex $state 1]]
            if {[dict get $data entry atomCount] == 0} {
                continue
            }
            timed $timingTarget trajectory { load_trajectory $molid $id $data }
            restore_molecular_records $molid $data $timingTarget
        }
        ::portable_common::progress "Restoring appearance"
        set undo [list [::portable_common::capture_shared 1] [::portable_common::capture_colors]]
        timed $timingTarget appearance {
            apply_shared [dict get $bundle shared] $policy diagnostics createdMaterials createdMacros
            apply_view [dict get $bundle views $viewID] $mapping $policy diagnostics
            if {[dict exists $bundle shared graphics]} {
                apply_graphics [dict get $bundle shared graphics] $mapping $policy diagnostics
            }
            if {[dict exists $bundle shared labels]} {
                apply_labels [dict get $bundle shared labels] $mapping $policy diagnostics
            }
            set accept [list ::portable_load::accept_reconstruction $root $initialSignature \
                $frames $native $trackReuse $manifest $mapping diagnostics]
            if {$native} {
                ::portable_viewmaster::restore $root $bundle $mapping $viewID $policy diagnostics {} $accept
            } else {
                {*}$accept {}
            }
        }
    } on error {message options} {
        foreach molid [dict values $mapping] {
            if {$molid in [molinfo list] && [catch {mol delete $molid} why]} {
                append message "\nCleanup failed for $molid. $why"
            }
        }
        foreach name $createdMaterials {
            if {$name in [material list] && [catch {material delete $name} why]} {
                append message "\nCleanup failed for material $name. $why"
            }
        }
        foreach name [lreverse $createdMacros] {
            if {[catch {atomselect delmacro $name} why]} {
                append message "\nCleanup failed for selection macro $name. $why"
            }
        }
        if {$undo ne ""} {
            set issues {}
            if {[catch {
                apply_shared [lindex $undo 0] best-effort issues
                set existingMapping {}
                foreach molid $existing {
                    if {$molid in [molinfo list]} {dict set existingMapping $molid $molid}
                }
                apply_colors [lindex $undo 1] $existingMapping best-effort issues
            } why]} {append message "\nAppearance cleanup failed. $why"}
            foreach issue $issues {append message "\n[dict get $issue message]"}
        }
        set failure $options
    } finally {
        if {$addTrace && $failure ne ""} {trace remove execution ::animate {enter leave} ::portable_common::deleted_frames}
        if {$addLogTrace && $failure ne ""} {trace remove variable ::vmd_logfile {*}$logTrace}
        if {$deferDashboard} {
            trace add variable ::vmd_initialize_structure {*}$dashboardTrace
        }
        dict for {molid matrices} $previous {
            if {$molid ni [molinfo list]} {
                lappend warnings "Previous molecule $molid no longer exists."
            } elseif {[catch {molinfo $molid set $transforms $matrices} why]} {
                lappend warnings "Could not restore transforms for molecule $molid. $why"
            }
        }
        if {$previousTop >= 0 && $previousTop in [molinfo list] && [catch {mol top $previousTop} why]} {
            lappend warnings "Could not restore top molecule $previousTop. $why"
        }
    }
    foreach warning $warnings {
        if {$failure ne ""} {
            append message "\n$warning"
        } else {
            lappend diagnostics [dict create code SESSION_RESTORE subject workspace action warn message $warning]
        }
    }
    if {$failure ne ""} {return -options $failure $message}
    ::portable_session::register [dict get $bundle catalog] [dict get $bundle views] $mapping $policy $root $frames
    # A successful load starts fresh save-window preferences in integrated sessions.
    if {[llength [info commands ::portable_ui::forget]]} {::portable_ui::forget}
    if {$deferDashboard} {
        foreach molid [dict values $mapping] {
            if {[molinfo $molid get numframes] > 0} {
                # Dashboard errors are independent of the imported configuration.
                catch {::cv_dashboard::update_mol_list vmd_initialize_structure $molid write}
                break
            }
        }
    }
    return [dict create directory $root view $viewID views [dict keys [dict get $bundle views]] \
        molecules $mapping diagnostics $diagnostics]
}

# Public load commands, result presentation, and compatibility forwarding helpers.
# Sourcing definitions performs no loading or view switching.
namespace eval ::portable_load {}

# Raise a load error with a portable snapshot error code.
proc ::portable_load::fail {code message} {
    tailcall ::portable_common::fail $code $message
}

# Check a record's dictionary shape and required keys.
proc ::portable_load::require_keys {value keys subject} {
    tailcall ::portable_format::require_keys $value $keys $subject
}

# Resolve an exact layout reference and reject missing files and symlinks.
proc ::portable_load::resolve_configuration_file {root path expected} {
    tailcall ::portable_format::resolve_configuration_file $root $path $expected
}

# Read a UTF-8 record without evaluating it.
proc ::portable_load::read_data {path} {
    tailcall ::portable_format::read_data $path
}

# Require a fixed-width list of finite numbers.
proc ::portable_load::require_finite_numbers {values width subject} {
    tailcall ::portable_format::require_finite_numbers $values $width $subject
}

# Check the PSF atom table against the captured atom order before VMD loads it.
proc ::portable_load::validate_psf_atom_order {path atoms count} {
    tailcall ::portable_format::validate_psf_atom_order $path $atoms $count
}

# Validate topology and file metadata for the given configuration version.
# Return resolved paths without reading trajectories.
proc ::portable_load::validate_molecule_records {root id entry {version 2}} {
    tailcall ::portable_format::validate_molecule_records $root $id $entry $version [list ::portable_load::require_reader]
}

# List real entries including dotfiles, excluding the directory navigation entries.
proc ::portable_load::directory_entries {path} {
    tailcall ::portable_format::directory_entries $path
}

# Check a directory against the exact layout declared by validated manifest data.
proc ::portable_load::check_inventory {directory manifest} {
    tailcall ::portable_format::check_inventory $directory $manifest
}

# Preflight the ordered view catalog, molecule files, and all frame references.
proc ::portable_load::validate_configuration_records {root} {
    tailcall ::portable_format::validate_configuration_records $root [list ::portable_load::require_reader]
}

# Validate a view's molecule references, frames, transforms, and rep records.
proc ::portable_load::validate_view_record {view molecules} {
    tailcall ::portable_format::validate_view_record $view $molecules
}

# Evaluate body in the caller and optionally accumulate elapsed microseconds.
# timingVar names the caller's timing dictionary, or is empty to disable clocks.
# Preserve results/errors and record elapsed time even when the body fails.
proc ::portable_load::timed {timingVar key body} {
    tailcall ::portable_common::timed $timingVar $key $body
}

# List loaded views in catalog order or apply the requested view by ID.
proc ::portable_view {command args} {
    # Preserve the no-active-configuration error before legacy syntax validation.
    ::portable_session::current
    if {$command eq "list" && [llength $args] == 0} {
        return [::portable_session::catalog]
    }
    if {$command eq "show" && [llength $args] == 1} {
        return [::portable_session::show [lindex $args 0]]
    }
    ::portable_load::fail ARGUMENT "Use portable_view list or portable_view show id."
}

# Parse a directory and named options, rejecting missing values and repeated flags.
# Treat -list and, when supplied in defaults, -all as switches without values.
proc ::portable_load::parse_options {arguments defaults} {
    tailcall ::portable_common::parse_options $arguments $defaults
}

# Format a view catalog for the console, or return its records for scripts.
proc ::portable_load::format_catalog {catalog format} {
    tailcall ::portable_common::format_catalog $catalog $format
}

# Format a successful load or switch, including diagnostics not already printed.
# Identify omitted visual settings by subject and include the underlying VMD error.
# Show stage timings rounded to tenths of a second; dict results retain milliseconds.
proc ::portable_load::format_result {result format message} {
    if {$format eq "dict"} {
        return $result
    }
    foreach diagnostic [dict get $result diagnostics] {
        if {[dict get $diagnostic code] eq "UNSUPPORTED_VISUAL"} {
            append message "\nWarning: Skipped [dict get $diagnostic subject]: [dict get $diagnostic message]"
        } elseif {[dict get $diagnostic code] ne "OCCUPIED_WORKSPACE"} {
            append message "\n[dict get $diagnostic message]"
        }
    }
    if {[dict exists $result timings]} {
        append message "\nLoad timings (seconds):"
        foreach key {preflight trajectory metadata userChannels cells appearance total} label {
            {Preflight checks} {Trajectory reading} {Molecular metadata} {User channels}
            {Periodic cells} {Appearance restoration} {Total load}
        } {
            append message [format "\n  %s: %.1f" $label [expr {[dict get $result timings $key] / 1000.0}]]
        }
    }
    return $message
}

# Return Tk Console usage or load/list/switch according to args.
proc ::portable_load {args} {
    tailcall ::portable_common::run_command portable_load {Load a scene or work with its views.

Usage in the VMD Tk Console
  portable_load input_path ?options?
  portable_load ?input_path? -list ?-result message|dict?
  portable_load -view viewID ?-result message|dict?
  portable_load ?-help?

input_path is the path to the saved bundle directory.

Options
  -list                             List view IDs and notes without loading
                                    molecules. Omit input_path
                                    to list views of the active scene.
  -view viewID                      Choose the view to load (default saved
                                    initial view). Omit input_path to switch
                                    views in the active scene.
  -viewmaster on|off                Restore editable views in an empty graphical session (default off).
  -compatibility strict|best-effort  Set the visual compatibility policy
                                    (default strict). Best effort reports
                                    omitted visual settings. Requires input_path.
  -timing on|off                    Report load stage timings
                                    (default off). Requires input_path.
  -result message|dict              Return readable text or structured data
                                    (default message).
  -help                             Show this help. Use alone.

Required molecular data must pass validation under either compatibility policy.
Boolean options also accept true/false, yes/no, and 1/0.

Examples
  portable_load input_path -list
  portable_load input_path -view viewmaster:1
  portable_load -list
  portable_load -view viewmaster:1} ::portable_load::run_load $args
}

# Load a bundle directory, inspect its catalog, or operate on the active scene.
# Listing creates no molecules. Switching reuses the active scene's molecules.
# Return a readable confirmation by default, or structured data with -result dict.
# -timing on adds load stage timings; timing is unavailable for view-only operations.
proc ::portable_load::run_load {args} {
    lassign [::portable_common::parse_options $args \
        [dict create -list 0 -viewmaster 0 -view {} -compatibility strict -timing 0 -result message]] directory options seen
    if {$directory ne ""} {
        set directory [file normalize $directory]
    }
    if {[dict get $options -compatibility] ni {strict best-effort}} {
        ::portable_load::fail ARGUMENT "Use -compatibility strict or best-effort."
    }
    set native [::portable_common::boolean_option -viewmaster [dict get $options -viewmaster]]
    if {$native && $directory eq ""} {fail ARGUMENT "Use -viewmaster with a bundle directory."}
    set timing [dict get $options -timing]
    set timing [::portable_common::boolean_option -timing $timing]
    if {[dict get $options -list]} {
        if {$directory eq ""} {
            set catalog [::portable_session::catalog]
        } else {
            set catalog [dict get [::portable_load::validate_configuration_records $directory] catalog]
        }
        return [::portable_common::format_catalog $catalog [dict get $options -result]]
    }
    if {$directory eq ""} {
        if {"-timing" in $seen} {
            ::portable_load::fail ARGUMENT "Use -timing only when loading a bundle directory."
        }
        if {"-view" ni $seen || "-compatibility" in $seen || [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Provide input_path, or use -list or -view with an active scene."
        }
        set result [::portable_session::show [dict get $options -view]]
        set message "Switched to [dict get $result view]"
    } else {
        if {"-view" in $seen && [dict get $options -view] eq ""} {
            ::portable_load::fail ARGUMENT "Option -view requires a view ID."
        }
        set timingTarget {}
        if {$timing} {
            set started [clock clicks -microseconds]
            set timings [dict create preflight 0 trajectory 0 metadata 0 userChannels 0 cells 0 appearance 0]
            set timingTarget timings
        }
        set result [::portable_load::load $directory [dict get $options -compatibility] [dict get $options -view] $timingTarget $native]
        if {$timing} {
            dict set timings total [expr {[clock clicks -microseconds] - $started}]
            dict for {key microseconds} $timings {
                dict set timings $key [expr {$microseconds / 1000.0}]
            }
            dict set result timings $timings
        }
        set message "Loaded scene from [dict get $result directory]"
    }
    return [::portable_load::format_result $result [dict get $options -result] $message]
}

# Return trusted library source paths in dependency order for registration and generation.
# root is the repository directory; the startup wrapper is intentionally excluded.
proc ::portable_load::library_sources {root} {
    set paths {}
    foreach module {
        lib/common.tcl lib/format.tcl lib/load.tcl
    } {
        lappend paths $root/$module
    }
    return $paths
}

# Register reusable procedure definitions from root without inspecting source-time flags.
# Existing session state is preserved; file-read errors propagate to the caller.
proc ::portable_load::register_library {root} {
    foreach sourcePath [library_sources $root] {
        source $sourcePath
    }
}

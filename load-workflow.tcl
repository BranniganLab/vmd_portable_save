# Load application workflow: preflight, reconstruct, restore appearance, register active state.
namespace eval ::portable_load {}

# Load a full configuration; remove newly created molecules on reconstruction failure.
# Optional timingVar accumulates stage microseconds in the caller's dictionary.
proc ::portable_load::load {root policy {viewID {}} {timingVar {}}} {
    set timingTarget {}
    if {$timingVar ne ""} {
        upvar 1 $timingVar timings
        set timingTarget timings
    }
    if {$policy ni {strict best-effort}} {
        fail ARGUMENT "Unknown load policy '$policy'."
    }
    try {
        set bundle [timed $timingTarget preflight { preflight $root }]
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
    set bundle [timed $timingTarget preflight { preflight_visual $bundle $policy diagnostics }]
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
            timed $timingTarget metadata {
                if {[dict exists $data topology]} {
                    set topology [dict get $data topology]
                    set molid [mol new [dict get $topology file] type [dict get $topology type] waitfor all]
                    prepare_topology $molid $data
                } else {
                    set molid [mol new atoms [dict get $data entry atomCount]]
                }
                dict set mapping $id $molid
                mol rename $molid [dict get $data entry name]
            }
            timed $timingTarget trajectory { load_trajectory $molid $id $data }
            populate $molid $data $timingTarget
        }
        timed $timingTarget appearance {
            apply_shared [dict get $bundle shared] $policy diagnostics
            apply_view [dict get $bundle views $viewID] $mapping $policy diagnostics
        }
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

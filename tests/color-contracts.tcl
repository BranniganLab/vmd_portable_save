# Run from the repository root in the system terminal: tclsh tests/color-contracts.tcl.
source tests/source-contracts.tcl

# Exercise missing/existing color entries and failure policies with an isolated VMD
# adapter double; verify molecule-name filtering and repeated restoration as well.
proc check_color_contracts {} {
    set child [interp create]
    try {
        $child eval [list source [file normalize lib/load.tcl]]
        $child eval {
            set palette [dict create Name [dict create C white]]
            set calls {}
            # Return the simulated category's registered items, or an empty list.
            proc colorinfo {operation category} {
                if {[dict exists $::palette $category]} {
                    return [dict keys [dict get $::palette $category]]
                }
                return {}
            }
            # Simulate category creation/update, rejecting unknown colors and entries.
            proc color {args} {
                lappend ::calls $args
                if {[lrange $args 0 1] eq {add item}} {
                    lassign [lrange $args 2 end] category item value
                } else {
                    lassign $args category item value
                    if {![dict exists $::palette $category $item]} {
                        error {Unable to change color name}
                    }
                }
                if {$value ni {cyan purple silver blue white}} {
                    error {Invalid color}
                }
                dict set ::palette $category $item $value
            }
            # Return the imported molecule's name for molecule-assignment filtering.
            proc molinfo {molid operation field} { return {imported} }
            set colors [dict create rgb {} scale {} assignments [dict create \
                Name {C blue G cyan D purple} Type {G cyan D purple} \
                Resname {CDL1 silver} Molecule {unrelated blue imported cyan}]]
            set diagnostics {}
            ::portable_load::apply_colors $colors {m0 0} strict diagnostics
        }
        set palette [$child eval {set palette}]
        assert_source_contract {[dict get $palette Resname CDL1] eq "silver"}
        assert_source_contract {[dict get $palette Name C] eq "blue"}
        assert_source_contract {[dict get $palette Type D] eq "purple"}
        assert_source_contract {![dict exists $palette Molecule unrelated]}
        assert_source_contract {[dict get $palette Molecule imported] eq "cyan"}
        assert_source_contract {[$child eval {set diagnostics}] eq {}}
        assert_source_contract {[lindex [$child eval {set calls}] 0] eq {Name C blue}}
        $child eval {
            set calls {}
            ::portable_load::apply_colors $colors {m0 0} strict diagnostics
        }
        foreach call [$child eval {set calls}] {
            assert_source_contract {[lrange $call 0 1] ne {add item}}
        }
        foreach item {NEW CDL1} {
            $child eval [list dict set colors assignments Resname $item invalid]
            set failed [catch {$child eval {
                ::portable_load::apply_colors $colors {m0 0} strict diagnostics
            }} message options]
            assert_source_contract {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
            assert_source_contract {$message eq "Cannot load color assignment Resname $item: Invalid color"}
            $child eval {
                set diagnostics {}
                ::portable_load::apply_colors $colors {m0 0} best-effort diagnostics
            }
            set diagnostic [lindex [$child eval {set diagnostics}] 0]
            assert_source_contract {[dict get $diagnostic subject] eq "color assignment Resname $item"}
            assert_source_contract {[dict get $diagnostic action] eq "omit"}
            $child eval [list dict unset colors assignments Resname $item]
        }
    } finally {
        interp delete $child
    }
}

check_color_contracts
puts {PASS: color entry creation, updates, molecule filtering, and failure policies}

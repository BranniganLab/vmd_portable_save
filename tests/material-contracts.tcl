# Run from the repository root in the system terminal: tclsh tests/material-contracts.tcl.
source tests/source-contracts.tcl
source portable_save.tcl

# Simulate material queries and setters, recording exact arguments and old-VMD failures.
proc material {command args} {
    switch -- $command {
        list {return Opaque}
        settings {return $::materialValues}
        change {
            lappend ::materialCalls $args
            if {$::oldMaterials && [lindex $args 0] in {emission emissionpower}} {
                error "unsupported material property [lindex $args 0]"
            }
        }
        default {error "Unexpected material command $command"}
    }
}
# Supply display values for shared-state capture without VMD.
proc display {args} {return 0}
# Supply stage settings for shared display capture.
proc stage {args} {return 0}
# Supply label settings for shared display capture.
proc label {args} {return 0}
# Supply axes settings for shared display capture.
proc axes {args} {return Off}
# Supply an empty light catalog without VMD.
proc light {args} {return 0}
# Supply an empty selection macro catalog without VMD.
proc atomselect {args} {return {}}

# Check nine/thirteen capture, serialization, exact setter arity, and policy diagnostics.
proc check_material_contracts {} {
    set base {0.000000 0.500000 0.650000 0.534000 0.000000 1.000000 0.000000 0.000000 0.000000}
    set ::oldMaterials 0
    foreach tail {{} {0.000000 0.000000 0.000000 1.000000} {0.2 0.4 0.6 2.5}} {
        set ::materialValues [concat $base $tail]
        set shared [::portable_snapshot::capture_shared]
        set properties [dict get $shared materials Opaque]
        assert_source_contract {[dict size $properties] == (9 + 2 * ([llength $tail] > 0))}
        foreach property {ambient specular diffuse shininess mirror opacity outline outlinewidth transmode} value $base {
            assert_source_contract {[dict get $properties $property] eq $value}
        }
        if {[llength $tail]} {
            assert_source_contract {[dict get $properties emission] eq [lrange $tail 0 2]}
            assert_source_contract {[dict get $properties emissionpower] eq [lindex $tail 3]}
        }
        # Exercise the same data-only record round trip used by configuration files.
        set channel [file tempfile path]
        puts $channel $shared
        close $channel
        try {set shared [::portable_format::read_data $path]} finally {file delete $path}
        ::portable_format::validate_material_records [dict get $shared materials]
        dict set shared display {}
        set ::materialCalls {}
        set diagnostics {}
        ::portable_load::apply_shared $shared strict diagnostics
        assert_source_contract {[llength $::materialCalls] == [dict size $properties]}
        if {[llength $tail]} {
            assert_source_contract {[lindex $::materialCalls 9] eq [concat {emission Opaque} [lrange $tail 0 2]]}
            assert_source_contract {[lindex $::materialCalls 10] eq [list emissionpower Opaque [lindex $tail 3]]}
        }
    }
    set ::oldMaterials 1
    set legacy [dict create materials [dict create Opaque [dict create ambient 0.1 opacity 1]] display {} selectionMacros {}]
    set diagnostics {}
    ::portable_load::apply_shared $legacy strict diagnostics
    assert_source_contract {$diagnostics eq {}}
    set diagnostics {}
    assert_source_contract {[catch {::portable_load::apply_shared $shared strict diagnostics} message options]}
    assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    assert_source_contract {[string match {*material Opaque emission:*} $message]}
    # A rejected property must not prevent later legacy properties from being applied.
    dict set shared materials Opaque ambient 0.3
    set ::materialCalls {}
    ::portable_load::apply_shared $shared best-effort diagnostics
    assert_source_contract {[llength $diagnostics] == 2}
    foreach diagnostic $diagnostics property {emission emissionpower} {
        assert_source_contract {[dict get $diagnostic subject] eq "material Opaque $property"}
        assert_source_contract {[dict get $diagnostic action] eq "omit"}
    }
    dict set shared materials Opaque [dict create emission {0.2 0.4 0.6} ambient 0.3]
    set diagnostics {}
    set ::materialCalls {}
    ::portable_load::apply_shared $shared best-effort diagnostics
    assert_source_contract {[lindex $::materialCalls end] eq {ambient Opaque 0.3}}
    foreach count {0 8 10 12 14} {
        set ::materialValues [lrepeat $count 0]
        assert_source_contract {[catch {::portable_snapshot::capture_shared} message options]}
        assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
    }
    foreach properties {{emission {1 2}} {emission {1 2 Inf}} {emissionpower NaN} {emissionpower {1 2}}} {
        assert_source_contract {[catch {::portable_format::validate_material_records [dict create Opaque $properties]} message options]}
        assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    }
    ::portable_format::validate_material_records [dict create Opaque [dict create ambient 0]]
}
check_material_contracts
puts {PASS: simulated nine/thirteen material layouts and older-VMD compatibility}

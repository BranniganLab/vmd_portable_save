# Run from the repository root in the system terminal: tclsh tests/common-contracts.tcl.
source tests/source-contracts.tcl
source portable_save.tcl

# Check neutral helpers and compatibility wrappers without VMD; temporary output is removed.
proc check_common_contracts {} {
    foreach value {on true yes 1 ON off false no 0 OFF} expected {1 1 1 1 1 0 0 0 0 0} {
        assert_source_contract {[::portable_common::boolean_option -timing $value] == $expected}
    }
    foreach value {invalid 2 {}} {
        set failed [catch {::portable_common::boolean_option -timing $value} message options]
        assert_source_contract {$failed && $message eq "Use -timing on or off."}
        assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    }
    set defaults [dict create -list 0 -all 0 -result message]
    assert_source_contract {[::portable_common::parse_options {output -all -result dict} $defaults] eq [::portable_load::parse_options {output -all -result dict} $defaults]}
    foreach arguments {{-list -all} {-all -all} {-result} {-unknown} {-result invalid}} {
        assert_source_contract {[catch {::portable_common::parse_options $arguments $defaults} message options]}
        assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
    }
    set catalog [list [dict create id current note "line1\nline2"]]
    assert_source_contract {[::portable_common::format_catalog $catalog dict] eq $catalog}
    assert_source_contract {[::portable_common::format_catalog $catalog message] eq "Available views\n  current — line1 line2"}
    foreach helper {::portable_common::timed ::portable_load::timed ::portable_snapshot::timed} {
        set durations [dict create stage 0]
        set localValue untouched
        assert_source_contract {[$helper {} stage {set localValue changed}] eq "changed"}
        assert_source_contract {$localValue eq "changed"}
        set failed [catch {$helper durations stage {return -code error -errorcode {TEST TIMING} failure}} message options]
        assert_source_contract {$failed && $message eq "failure"}
        assert_source_contract {[dict get $options -errorcode] eq {TEST TIMING}}
        assert_source_contract {[dict get $durations stage] >= 0}
    }
    set channel [file tempfile path]
    close $channel
    file delete -- $path
    set child [interp create]
    try {
        ::portable_snapshot::write_loader $path
        $child eval {set portable_load_library_only 1}
        $child eval [list source $path]
        assert_source_contract {[$child eval {info commands ::portable_load}] eq "::portable_load"}
        assert_source_contract {[$child eval {::portable_common::boolean_option -timing yes}] == 1}
        assert_source_contract {![$child eval {info exists ::portable_load::active}]}
    } finally {
        interp delete $child
        file delete -- $path
    }
}

check_common_contracts
puts {PASS: shared parsing, booleans, catalog, caller timing, and self-contained loader}

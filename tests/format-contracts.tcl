# Run from the repository root in the system terminal: tclsh tests/format-contracts.tcl.
source tests/source-contracts.tcl
source portable_save.tcl

# Check data-only preflight and save validation without VMD or loader redefinition.
# Temporary configuration files, child interpreter, and renamed procedure are restored on error.
proc check_format_contracts {} {
    set channel [file tempfile root]
    close $channel
    file delete -- $root
    file mkdir [file join $root views]
    set child [interp create]
    try {
        foreach {relative value} {
            load.tcl {}
            shared.tcldata {materials {} display {} selectionMacros {}}
            views/v0.tcldata {molecules {} colors {}}
        } {
            ::portable_snapshot::with_record_file [file join $root $relative] output {puts $output $value}
        }
        set manifest [dict create owner portable-vmd-snapshot version 3 initialView current \
            molecules {} views [list [dict create id current note {} file views/v0.tcldata]] \
            shared shared.tcldata diagnostics {}]
        set path [file join $root manifest.tcldata]
        ::portable_snapshot::with_record_file $path output {puts $output $manifest}
        $child eval [list source [file normalize portable_common.tcl]]
        $child eval [list source [file normalize portable_format.tcl]]
        assert_source_contract {[$child eval {info commands mol}] eq ""}
        assert_source_contract {[dict get [$child eval [list ::portable_format::preflight $root]] catalog] eq [list [dict create id current note {}]]}
        rename ::portable_load::preflight ::original_preflight
        try {
            set result [::portable_snapshot::validate_stage $root]
            assert_source_contract {[dict get $result manifest] eq $manifest}
            assert_source_contract {[info commands ::portable_load::preflight] eq ""}
        } finally {
            rename ::original_preflight ::portable_load::preflight
        }
        set channel [open [file join $root unexpected] w]
        close $channel
        assert_source_contract {[catch {::portable_format::preflight $root} message options]}
        assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT DATA}}
    } finally {
        interp delete $child
        file delete -force -- $root
    }
}

check_format_contracts
puts {PASS: data-only format preflight, exact inventory, and direct save validation}

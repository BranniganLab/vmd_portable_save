# Run from the repository root in the system terminal: tclsh tests/library-contracts.tcl.
source tests/source-contracts.tcl
source portable_save.tcl

# Check reusable registration ignores startup controls and preserves the active registry.
# Verify a generated entrypoint dispatches startup from its own location in a fresh interpreter.
proc check_library_contracts {} {
    set child [interp create]
    set channel [file tempfile path]
    close $channel
    file delete -- $path
    try {
        $child eval {
            set portable_load_preflight_only 1
            set portable_load_validation_root /nonexistent-configuration
            set portable_load_policy invalid
            set portable_load_result invalid
        }
        $child eval [list source [file normalize load-library.tcl]]
        assert_source_contract {[$child eval {info commands ::portable_load}] eq "::portable_load"}
        assert_source_contract {[$child eval {info commands ::mol}] eq ""}
        assert_source_contract {[$child eval {info commands ::portable_save}] eq ""}
        assert_source_contract {[$child eval {namespace exists ::portable_viewmaster}] == 0}
        assert_source_contract {[$child eval {catch {::portable_session::current}}]}
        $child eval {::portable_session::register {} {} {} strict retained}
        $child eval [list source [file normalize load-library.tcl]]
        assert_source_contract {[$child eval {dict get [::portable_session::current] directory}] eq "retained"}
        interp delete $child
        set child [interp create]
        $child eval [list proc intercept_source_startup {command operation} [info body intercept_source_startup]]
        $child eval [list proc watch_source_definition {command code result operation} [info body watch_source_definition]]
        $child eval {trace add execution ::proc leave watch_source_definition}
        ::portable_snapshot::write_loader $path
        foreach {policy format} {default default best-effort dict} {
            if {$policy eq "default"} {
                set policy strict
                set format message
            } else {
                $child eval [list set portable_load_policy $policy]
                $child eval [list set portable_load_result $format]
            }
            set failed [catch {$child eval [list source $path]} message options]
            assert_source_contract {$failed && [dict get $options -errorcode] eq {TEST STARTUP}}
            assert_source_contract {[$child eval {set ::startupArguments}] eq [list [file dirname [file normalize $path]] -compatibility $policy -result $format]}
        }
    } finally {
        interp delete $child
        file delete -- $path
    }
}

check_library_contracts
puts {PASS: flag-independent library registration and generated standalone startup}

# Run from the repository root in the system terminal: tclsh tests/source-contracts.tcl.

# Raise an assertion error without requiring VMD or installing global test helpers.
proc assert_source_contract {condition} {
    if {![uplevel 1 [list expr $condition]]} {
        error "Source contract failed: $condition"
    }
}

# Intercept the first public load entry to observe standalone startup arguments.
# Return a sentinel instead of reconstructing molecules; remove the trace in the caller.
proc intercept_source_startup {command operation} {
    set ::startupArguments [lrange $command 1 end]
    return -code error -errorcode {TEST STARTUP} "startup intercepted"
}

# Attach interception after source replaces the public command definition.
# This observes actual startup dispatch without changing the loader source.
proc watch_source_definition {command code result operation} {
    if {$code == 0 && [lindex $command 1] eq "::portable_load"} {
        trace add execution ::portable_load enter intercept_source_startup
    }
}

# Check registration/re-sourcing and standalone source controls in an isolated interpreter.
# The child owns all definitions, cached state, and traces and is deleted on error.
proc check_source_contracts {} {
    set child [interp create]
    try {
        $child eval [list source [file normalize portable_save.tcl]]
        foreach command {portable_save portable_load portable_view} {
            assert_source_contract {[$child eval [list info commands ::$command]] eq "::$command"}
        }
        assert_source_contract {![$child eval {info exists ::portable_load::active}]}
        $child eval {set ::portable_load::active sentinel}
        $child eval [list source [file normalize portable_save.tcl]]
        assert_source_contract {[$child eval {set ::portable_load::active}] eq "sentinel"}
        $child eval {unset ::portable_load::active}
        $child eval [list proc intercept_source_startup {command operation} [info body intercept_source_startup]]
        $child eval [list proc watch_source_definition {command code result operation} [info body watch_source_definition]]
        $child eval {trace add execution ::proc leave watch_source_definition}
        set loader [file normalize load.tcl]
        foreach {policy format} {default default strict message best-effort dict} {
            if {$policy eq "default"} {
                set policy strict
                set format message
            } else {
                $child eval [list set portable_load_policy $policy]
                $child eval [list set portable_load_result $format]
            }
            set failed [catch {$child eval [list source $loader]} message options]
            assert_source_contract {$failed && [dict get $options -errorcode] eq {TEST STARTUP}}
            set arguments [$child eval {set ::startupArguments}]
            assert_source_contract {$arguments eq [list [file dirname $loader] -compatibility $policy -result $format]}
        }
        $child eval {trace remove execution ::proc leave watch_source_definition}
        $child eval {set portable_load_library_only 1; unset ::startupArguments}
        $child eval [list source $loader]
        assert_source_contract {![$child eval {info exists ::startupArguments}]}
    } finally {
        interp delete $child
    }
}

check_source_contracts
puts {PASS: registration, repeated sourcing, and standalone startup contracts}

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
        foreach {command flags default} {
            portable_save {-list -views -all -frame -beg -end -skip -psf -topology -overwrite -validate -timing -result -help} {Required view frames}
            portable_load {-list -view -compatibility -timing -result -help} {default strict}
        } {
            set help [$child eval [list $command -help]]
            assert_source_contract {$help eq [$child eval [list $command]]}
            assert_source_contract {[string first {VMD Tk Console} $help] >= 0}
            assert_source_contract {[string first $default $help] >= 0}
            foreach flag $flags {
                assert_source_contract {[string first "\n  $flag " $help] >= 0}
            }
            foreach {arguments expected} {
                {-unknown} {Unknown or repeated option '-unknown'.}
                {-timing} {Option -timing requires a value.}
                {-help -list} {Unknown or repeated option '-help'.}
            } {
                set failed [catch {$child eval [list $command {*}$arguments]} message options]
                assert_source_contract {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
                assert_source_contract {$message eq "$expected\nRun $command -help for usage."}
            }
            set failed [catch {$child eval [list $command -result dict]} message options]
            assert_source_contract {$failed && [dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
            assert_source_contract {[string match "Provide *\nRun $command -help for usage." $message]}
        }
        assert_source_contract {[$child eval {catch {::portable_session::current}}]}
        $child eval {::portable_session::register {} {} {} strict sentinel}
        $child eval [list source [file normalize portable_save.tcl]]
        assert_source_contract {[$child eval {dict get [::portable_session::current] directory}] eq "sentinel"}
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

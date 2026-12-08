# Run from the repository root in the system terminal: tclsh tests/session-contracts.tcl.
source tests/source-contracts.tcl

# Characterize registration, ordered listing, dispatch, and failure behavior without VMD.
# All registry records and the substituted appearance adapter live in a child interpreter.
proc check_session_contracts {} {
    set child [interp create]
    try {
        $child eval [list source [file normalize portable_save.tcl]]
        $child eval [list proc assert_source_contract {condition} [info body assert_source_contract]]
        $child eval {
            foreach command {{::portable_session::catalog} {portable_view invalid} {portable_load -view current}} {
                assert_source_contract {[catch {eval $command} message options]}
                assert_source_contract {[lindex [split $message "\n"] 0] eq "No scene has been loaded."}
                assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
            }
            # Record appearance dispatch and append diagnostics, or fail after an observable effect.
            proc ::portable_load::apply_view {view mapping policy diagnosticsVar} {
                upvar 1 $diagnosticsVar diagnostics
                set ::applied [list $view $mapping $policy]
                if {$::failSwitch} {
                    return -code error -errorcode {TEST SWITCH} "switch failed"
                }
                lappend diagnostics [dict create code TEST subject appearance action warn message note]
            }
            set ::failSwitch 0
            set catalog [list [dict create id second note two] [dict create id first note one]]
            set views [dict create second state2 first state1]
            # Supply a stable molecule and frame count for cached switch validation.
            proc molinfo {id args} {
                if {$id eq "list"} {return 12}
                return 3
            }
            set mapping [dict create m0 12]
            ::portable_session::register $catalog $views $mapping best-effort /configuration/a {12 {3 0}}
            set before [::portable_session::current]
            assert_source_contract {[portable_view list] eq $catalog}
            assert_source_contract {[portable_load -list -result dict] eq $catalog}
            assert_source_contract {![info exists ::applied]}
            set result [portable_load -view first -result dict]
            assert_source_contract {$::applied eq [list state1 $mapping best-effort]}
            assert_source_contract {$result eq [dict create directory /configuration/a view first views {second first} molecules $mapping diagnostics [list [dict create code TEST subject appearance action warn message note]]]}
            assert_source_contract {[::portable_session::current] eq $before}
            unset ::applied
            assert_source_contract {[catch {portable_view show missing} message options]}
            assert_source_contract {$message eq "Unknown view 'missing'. Available views: second first."}
            assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT ARGUMENT}}
            assert_source_contract {![info exists ::applied]}
            assert_source_contract {[catch {portable_view invalid} message]}
            assert_source_contract {$message eq "Use portable_view list or portable_view show id."}
            set ::failSwitch 1
            assert_source_contract {[catch {portable_load -view second} message options]}
            assert_source_contract {$message eq "switch failed" && [dict get $options -errorcode] eq {TEST SWITCH}}
            assert_source_contract {$::applied eq [list state2 $mapping best-effort]}
            assert_source_contract {[::portable_session::current] eq $before}
            unset ::applied
            ::portable_session::register {} {} {} strict /configuration/b
            assert_source_contract {[dict get [::portable_session::current] directory] eq "/configuration/b"}
            assert_source_contract {![info exists ::applied]}
        }
    } finally {
        interp delete $child
    }
}

check_session_contracts
puts {PASS: active session registration, listing, view dispatch, and failure semantics}

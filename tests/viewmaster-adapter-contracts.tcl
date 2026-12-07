# Run from the repository root in the system terminal: tclsh tests/viewmaster-adapter-contracts.tcl.
source tests/source-contracts.tcl
source portable_save.tcl

# Supply a no-op foreign trace to verify adapter removal leaves other clients intact.
proc foreign_viewmaster_trace {args} {}

# Exercise late installation, version guarding, repeated setup, and explicit teardown.
# Minimal plugin stubs are confined to a child interpreter; no VMD or Tk is required.
proc check_viewmaster_lifecycle {} {
    set child [interp create]
    try {
        $child eval [list source [file normalize portable_save.tcl]]
        $child eval [list proc assert_source_contract {condition} [info body assert_source_contract]]
        $child eval [list proc foreign_viewmaster_trace {args} [info body foreign_viewmaster_trace]]
        $child eval {
            ::portable_viewmaster::uninstall
            namespace eval ::ViewMaster {}
            # Model installed plugin entrypoints without invoking molecular operations.
            proc ::ViewMaster::do_save {} {}
            # Model the plugin molecule callback without changing scene state.
            proc ::ViewMaster::update_molecules {} {}
            set ::ViewMaster::viewlist {}
            set ::ViewMaster::states(0,note) retained
            package provide ViewMaster 9.9
            ::portable_viewmaster::install
            assert_source_contract {[trace info execution ::ViewMaster::do_save] eq ""}
            assert_source_contract {[catch {::portable_viewmaster::catalog} message options]}
            assert_source_contract {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT CAPABILITY}}
            package forget ViewMaster
            package provide ViewMaster 2.6
            # Re-sourcing retires the old completion hook and preserves foreign traces.
            trace add execution ::ViewMaster::do_save leave ::portable_snapshot::remember_view_slots
            trace add execution ::ViewMaster::do_save leave foreign_viewmaster_trace
            trace add variable ::ViewMaster::states {write unset} foreign_viewmaster_trace
            ::portable_viewmaster::install
            set savedTraces [trace info execution ::ViewMaster::do_save]
            set stateTraces [trace info variable ::ViewMaster::states]
            set updateTraces [trace info execution ::ViewMaster::update_molecules]
            assert_source_contract {$savedTraces eq {{leave foreign_viewmaster_trace}} && [llength $stateTraces] == 2}
            assert_source_contract {[llength $updateTraces] == 1}
            ::portable_viewmaster::install
            assert_source_contract {[trace info execution ::ViewMaster::do_save] eq $savedTraces}
            assert_source_contract {[trace info variable ::ViewMaster::states] eq $stateTraces}
            set ::portable_viewmaster::viewSlots {0 {1 2}}
        }
        $child eval [list source [file normalize portable_save.tcl]]
        $child eval {
            assert_source_contract {$::portable_viewmaster::viewSlots eq {0 {1 2}}}
            assert_source_contract {[trace info execution ::ViewMaster::do_save] eq $savedTraces}
            ::portable_viewmaster::uninstall
            ::portable_viewmaster::uninstall
            assert_source_contract {[trace info execution ::ViewMaster::do_save] eq {{leave foreign_viewmaster_trace}}}
            assert_source_contract {[trace info variable ::ViewMaster::states] eq {{{write unset} foreign_viewmaster_trace}}}
            assert_source_contract {[trace info execution ::ViewMaster::update_molecules] eq ""}
            assert_source_contract {$::ViewMaster::states(0,note) eq "retained"}
            assert_source_contract {$::portable_viewmaster::viewSlots eq ""}
            ::portable_viewmaster::install
            assert_source_contract {[trace info execution ::ViewMaster::do_save] eq $savedTraces}
            namespace delete ::ViewMaster
            ::portable_viewmaster::uninstall
            assert_source_contract {[::portable_viewmaster::catalog] eq {{id current note {}}}}
        }
    } finally {
        interp delete $child
    }
}

check_viewmaster_lifecycle
puts {PASS: ViewMaster adapter version guard, late/repeated installation, and teardown}

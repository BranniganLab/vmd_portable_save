# Optional operation tracing, shared by the automated runner and scene diagnostics.
namespace eval ::portable_diagnostics {
    variable channel {}
    variable installed {}
}

# Write and flush a procedure name before it runs, without serializing its data.
proc ::portable_diagnostics::record {name command operation} {
    variable channel
    puts $channel "[clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] Starting $name"
    flush $channel
}

# Attach traces after source operations, including when the loader is registered again.
proc ::portable_diagnostics::attach {args} {
    variable installed
    foreach name {
        ::portable_save ::portable_load
        ::portable_snapshot::capture_views ::portable_snapshot::export_molecule
        ::portable_snapshot::write_and_verify_staged_configuration ::portable_snapshot::validate_configuration_records
        ::portable_snapshot::publish ::portable_load::validate_configuration_records
        ::portable_load::validate_molecule_records ::portable_load::restore_molecular_records
        ::portable_load::apply_shared ::portable_load::apply_view
    } {
        if {[llength [info commands $name]] == 0} {continue}
        set callback [list ::portable_diagnostics::record $name]
        if {[lsearch -exact [trace info execution $name] [list enter $callback]] < 0} {
            trace add execution $name enter $callback
        }
        if {$name ni $installed} {lappend installed $name}
    }
}

# Start flushed tracing to an existing channel; stop removes all installed traces.
proc ::portable_diagnostics::start {output} {
    variable channel
    set channel $output
    trace add execution ::source leave ::portable_diagnostics::attach
    trace add execution ::proc leave ::portable_diagnostics::attach
    attach
}

# Remove tracing without closing the caller-owned output channel.
proc ::portable_diagnostics::stop {} {
    variable installed
    trace remove execution ::source leave ::portable_diagnostics::attach
    trace remove execution ::proc leave ::portable_diagnostics::attach
    foreach name $installed {
        if {[llength [info commands $name]]} {
            trace remove execution $name enter [list ::portable_diagnostics::record $name]
        }
    }
    set installed {}
}

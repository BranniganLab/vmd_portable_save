# Source in the VMD Tk Console to register parallel diagnostic save/load commands.
namespace eval ::portable_diagnostics {
    variable scriptDir [file dirname [file normalize [info script]]]
}
source $::portable_diagnostics::scriptDir/../portable_save.tcl
source $::portable_diagnostics::scriptDir/trace.tcl

# Run save or load with its usual arguments and a flushed log beside the configuration.
# Returns the public result; errors retain their Tcl details. Existing logs are not replaced.
proc ::portable_diagnostics::run {operation directory args} {
    set path "[file normalize $directory].$operation-[clock seconds]-[pid].log"
    set channel [open $path {WRONLY CREAT EXCL}]
    puts "Diagnostic log: $path"
    try {
        puts $channel "VMD [vmdinfo version]; Tcl [info patchlevel]; operation $operation"
        foreach molid [molinfo list] {
            puts $channel "Molecule $molid: [molinfo $molid get numatoms] atoms, [molinfo $molid get numframes] frames"
        }
        flush $channel
        start $channel
        set result [uplevel #0 [list portable_$operation $directory {*}$args]]
        puts $channel {COMPLETE}
        return $result
    } on error {message options} {
        puts $channel "ERROR: [dict get $options -errorinfo]"
        return -options $options $message
    } finally {
        stop
        close $channel
    }
}

# Save the loaded scene with the usual portable_save options and a diagnostic log.
proc portable_save_diagnostic {directory args} {
    return [::portable_diagnostics::run save $directory {*}$args]
}

# Load a configuration with the usual portable_load options and a diagnostic log.
proc portable_load_diagnostic {directory args} {
    return [::portable_diagnostics::run load $directory {*}$args]
}

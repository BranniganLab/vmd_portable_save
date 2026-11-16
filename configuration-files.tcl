# Configuration filesystem adapter: records, loader assembly, destination checks, publication.
namespace eval ::portable_snapshot {}

# Open a new text or binary record, run the caller's writer, and close the channel.
proc ::portable_snapshot::with_record_file {path channelVar body {mode text}} {
    upvar 1 $channelVar channel
    set channel [open $path {WRONLY CREAT EXCL}]
    try {
        if {$mode eq "binary"} {
            fconfigure $channel -translation binary
        } else {
            fconfigure $channel -encoding utf-8 -translation lf
        }
        uplevel 1 $body
    } finally {
        close $channel
    }
}

# Write a self-contained loader by embedding shared utilities before repository load code.
# Read trusted sources as UTF-8; output failures propagate to staging cleanup.
proc ::portable_snapshot::write_loader {path} {
    variable loadSource
    with_record_file $path output {
        foreach sourcePath [list [file join [file dirname $loadSource] portable_common.tcl] \
            [file join [file dirname $loadSource] portable_format.tcl] \
            [file join [file dirname $loadSource] configuration-session.tcl] \
            [file join [file dirname $loadSource] vmd-load.tcl] \
            [file join [file dirname $loadSource] load-workflow.tcl] $loadSource] {
            set input [open $sourcePath r]
            try {
                fconfigure $input -encoding utf-8 -translation lf
                puts $output [read $input]
            } finally {
                close $input
            }
        }
    }
}

# List real entries, including dotfiles, in a destination or staging directory.
proc ::portable_snapshot::directory_entries {path} {
    tailcall ::portable_format::directory_entries $path
}

# Validate a configuration through the format module without sourcing loader code.
proc ::portable_snapshot::validate_stage {directory} {
    return [::portable_format::preflight $directory [list ::portable_load::require_reader]]
}

# Accept absent or empty destinations, or an exact recognized bundle with overwrite enabled.
proc ::portable_snapshot::check_destination {path overwrite} {
    if {[catch {file type $path} type options]} {
        if {[lrange [dict get $options -errorcode] 0 1] eq {POSIX ENOENT}} {
            return 0
        }
        return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot inspect $path: $type"
    }
    if {$type eq "directory" && ![llength [directory_entries $path]]} {
        return 1
    }
    if {$type eq "directory" && $overwrite} {
        if {![catch {validate_stage $path} reason options]} {
            return 1
        }
        if {[dict get $options -errorcode] eq {PORTABLE_SNAPSHOT VERSION}} {
            set reason "Choose a new destination. $reason"
        }
    } else {
        set reason "Existing contents require an explicitly authorized configuration replacement."
    }
    return -code error -errorcode {PORTABLE_SNAPSHOT DESTINATION} "Cannot replace $path. $reason"
}

# Publish a validated stage using same-parent renames, rolling back a displaced destination.
proc ::portable_snapshot::publish {stage destination exists} {
    set backup {}
    if {$exists} {
        set backup ${stage}.previous
        file rename -- $destination $backup
    }
    try {
        if {![catch {file type $destination}]} {
            error "The destination appeared during publication: $destination"
        }
        file rename -- $stage $destination
    } on error {message options} {
        if {$backup ne ""} {
            if {![catch {file type $destination}]} {
                append message "\nPrevious full configuration is at $backup. The destination is occupied."
            } elseif {[catch {file rename -- $backup $destination} rollback]} {
                append message "\nPrevious full configuration is at $backup. Rollback failed: $rollback"
            }
        }
        return -options $options $message
    }
    if {$backup ne "" && [catch {file delete -force -- $backup} message]} {
        return [list [dict create code BACKUP_RETAINED subject $backup action warn message $message]]
    }
    return {}
}

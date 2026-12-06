# Shared installation commands for Tcl 8.6 and VMD. Sourcing alone changes no files.
namespace eval ::portable_install {
    variable repo [file dirname [file normalize [info script]]]
    variable home [file normalize ~]
    variable rc $home/[expr {$::tcl_platform(platform) eq "windows" ? "vmd.rc" : ".vmdrc"}]
    variable base $home/.vmd/vmd_portable_save
    variable start "# BEGIN vmd_portable_save"
    variable end "# END vmd_portable_save"
    variable files {portable_save.tcl load.tcl installer.tcl install.tcl lib/common.tcl lib/format.tcl
        lib/load.tcl lib/save.tcl lib/frames.tcl lib/session.tcl lib/incremental.tcl lib/estimate.tcl
        lib/viewmaster.tcl lib/validation.tcl lib/ui.tcl}
}

# Read bytes unchanged, including platform line endings.
proc ::portable_install::bytes {path} {
    set f [open $path rb]
    try {return [read $f]} finally {close $f}
}

# Parse managed metadata from startup bytes, rejecting ambiguous or damaged delimiters.
proc ::portable_install::inspect {text} {
    variable rc
    variable start
    variable end
    set a [string first $start $text]
    set b [string first $end $text]
    if {$a < 0 && $b < 0} {return [list $text {}]}
    if {$a < 0 || $b < $a || $a != [string last $start $text] || $b != [string last $end $text]} {
        error "Ambiguous installation markers in $rc. Repair the managed section first."
    }
    set block [string range $text $a [expr {$b-1}]]
    set line [lindex [split $block \n] 1]
    if {![regexp {^# registration ([0-9a-f]+)\s*$} $line -> hex]} {error "Invalid registration in $rc"}
    set info [encoding convertfrom utf-8 [binary decode hex $hex]]
    set last [expr {$b+[string length $end]-1}]
    if {[string index $text $last+1] eq "\r"} {incr last}
    if {[string index $text $last+1] eq "\n"} {incr last}
    # Keep the inserted newline when it separates original and appended commands.
    if {$last == [string length $text]-1 && [dict get $info separator] &&
        $a > 0 && [string index $text $a-1] eq "\n"} {incr a -1}
    return [list [string replace $text $a $last] $info]
}

# Return startup-file presence and bytes. Reject symlinks and other nonregular files.
proc ::portable_install::startup_state {} {
    variable rc
    if {[catch {file type $rc} type options]} {
        if {[lrange [dict get $options -errorcode] 0 1] eq {POSIX ENOENT}} {
            return [list 0 {}]
        }
        return -options $options $type
    }
    if {$type eq "link"} {
        error "The VMD startup file $rc is a symbolic link. To keep the link, manage the Portable Save startup entry in its target file yourself. To use the installer, use a regular startup file at $rc."
    }
    if {$type ne "file"} {error "Expected a regular startup file at $rc"}
    return [list 1 [bytes $rc]]
}

# Back up existing preferences, preserving permissions, then replace atomically.
proc ::portable_install::publish {text expected} {
    variable rc
    if {[startup_state] ne $expected} {error "Startup file changed during installation. Try again."}
    if {[file exists $rc]} {file copy -- $rc $rc.backup.[clock microseconds]}
    set f [file tempfile tmp $rc.tmp.XXXXXX]
    try {
        try {fconfigure $f -translation binary; puts -nonewline $f $text} finally {close $f}
        if {[file exists $rc] && $::tcl_platform(platform) eq "unix"} {
            file attributes $tmp -permissions [file attributes $rc -permissions]
        }
        if {[startup_state] ne $expected} {error "Startup file changed during installation. Try again."}
        file rename -force -- $tmp $rc
    } finally {file delete -- $tmp}
}

# Serialize startup changes and report how to recover from an existing lock.
# Status inspection leaves the lock alone.
proc ::portable_install::manage {action} {
    variable rc
    if {$action eq "-status"} {return [manage_registration $action]}
    set lock $rc.portable-save.lock
    if {[catch {open $lock {WRONLY CREAT EXCL}} channel options]} {
        set message "Cannot acquire installer lock $lock: $channel"
        if {[lrange [dict get $options -errorcode] 0 1] eq {POSIX EEXIST}} {
            append message "\nIf no other Portable Save installer is running, remove $lock and retry."
        }
        return -code error -errorcode [dict get $options -errorcode] $message
    }
    try {
        close $channel
        return [manage_registration $action]
    } finally {file delete -- $lock}
}

# Inspect or change startup registration. Changes apply on the next VMD launch.
# Keep previous runtime files available to sessions that may still use them.
proc ::portable_install::manage_registration {action} {
    variable repo
    variable rc
    variable base
    variable files
    variable start
    variable end
    set expected [startup_state]
    lassign $expected ignored original
    lassign [inspect $original] text old
    if {$action eq "-status"} {
        if {$old eq ""} {return "No registration in $rc"}
        set dir [dict get $old directory]
        set state [expr {[file readable $dir/portable_save.tcl] ? "available" : "missing"}]
        return "[dict get $old mode] installation ($state)\n$dir\nStartup file $rc"
    }
    if {$action eq "-uninstall"} {
        if {$old eq ""} {return "No registration in $rc"}
        publish $text $expected
        return "Registration removed. The change takes effect the next time VMD starts."
    }
    set mode [expr {$action eq "-developer" ? "developer" : "standard"}]
    set dir $repo
    set sep [expr {$text ne "" && [string index $text end] ne "\n"}]
    set staged {}
    try {
        if {$mode eq "standard"} {
            set dir $base/runtime-[clock microseconds]
            if {[file exists $dir]} {error "Installation path already exists"}
            file mkdir $dir
            set staged $dir
            file mkdir $dir/lib
            foreach name $files {
                file copy -- $repo/$name $dir/$name
            }
        }
        if {![file readable $dir/portable_save.tcl]} {error "Missing runtime at $dir"}
        set info [dict create directory $dir mode $mode separator $sep]
        set hex [binary encode hex [encoding convertto utf-8 $info]]
        if {$sep} {append text "\n"}
        set script [list source $dir/portable_save.tcl]
        append text [encoding convertto utf-8 "$start\n# registration $hex\nif {\[catch [list $script] ::vmdPortableError\]} {puts stderr \"Portable Save unavailable. Reinstall to repair. \$::vmdPortableError\"}\nunset -nocomplain ::vmdPortableError\n$end\n"]
        publish $text $expected
    } on error {message options} {
        if {$staged ne ""} {file delete -force -- $staged}
        return -options $options $message
    }
    return "Registered $mode installation for the next VMD launch.\n$dir\nStartup file $rc"
}

# Public noninteractive entry point. Return a readable status or propagate installation errors.
proc ::portable_install {{action -standard}} {
    if {$action ni {-standard -developer -status -uninstall}} {
        error "Use portable_install with -standard, -developer, -status or -uninstall."
    }
    return [::portable_install::manage $action]
}

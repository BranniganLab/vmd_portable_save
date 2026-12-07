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

# Parse startup bytes and return {unmanagedText registration blockRange}.
# An existing registration includes the original block's inclusive byte indices. Raise an
# error on ambiguous markers or invalid registration metadata.
proc ::portable_install::inspect {text} {
    variable rc
    variable start
    variable end
    set starts [regexp -all -inline -indices -line [format {^%s\r?$} $start] $text]
    set ends [regexp -all -inline -indices -line [format {^%s\r?$} $end] $text]
    if {![llength $starts] && ![llength $ends]} {return [list $text {} {}]}
    set a [lindex $starts 0 0]
    set b [lindex $ends 0 0]
    if {[llength $starts] != 1 || [llength $ends] != 1 || $b < $a} {
        error "Ambiguous installation markers in $rc. Repair the managed section first."
    }
    set block [string range $text $a [expr {$b-1}]]
    set line [lindex [split $block \n] 1]
    if {![regexp {^# registration ([0-9a-f]+)\s*$} $line -> hex]} {error "Invalid registration in $rc"}
    set info [encoding convertfrom utf-8 [binary decode hex $hex]]
    set last [expr {$b+[string length $end]-1}]
    if {[string index $text $last+1] eq "\r"} {incr last}
    if {[string index $text $last+1] eq "\n"} {incr last}
    set blockRange [list $a $last]
    # Keep the inserted newline when it separates original and appended commands.
    if {$last == [string length $text]-1 && [dict get $info separator] &&
        $a > 0 && [string index $text $a-1] eq "\n"} {incr a -1}
    return [list [string replace $text $a $last] $info $blockRange]
}

# Return {exists bytes} for the user startup file, with {0 {}} for an absent
# file. Reject symlinks and other nonregular files, and propagate read failures.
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

# Atomically replace the startup file with text. expected is the {exists bytes}
# pair returned by startup_state. Back up an existing file and preserve its
# permissions on Unix. If the file differs from expected, raise
# "Startup file changed during installation. Try again." An external edit
# between the final check and rename can still be overwritten.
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

# Return the status or registration result for a validated installer action.
# Hold the lock during changes and release it on exit. Report recovery steps
# if the lock already exists. Status inspection does not acquire the lock.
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

# Handle -status, -standard, -developer or -uninstall and return a readable
# result. Call under the installer lock for changes. Standard mode stages a
# runtime copy and developer mode uses the checkout. Publish changes for the
# next VMD launch, preserve previous copies and discard failed staging copies.
proc ::portable_install::manage_registration {action} {
    variable repo
    variable rc
    variable base
    variable files
    variable start
    variable end
    set expected [startup_state]
    lassign $expected ignored original
    lassign [inspect $original] text old blockRange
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
    set sep [expr {$old eq "" ? ($text ne "" && [string index $text end] ne "\n") : [dict get $old separator]}]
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
        set script [list source $dir/portable_save.tcl]
        set block [encoding convertto utf-8 "$start\n# registration $hex\nif {\[catch [list $script] ::vmdPortableError\]} {puts stderr \"Portable Save unavailable. Reinstall to repair. \$::vmdPortableError\"}\nunset -nocomplain ::vmdPortableError\n$end\n"]
        if {$blockRange eq ""} {
            if {$sep} {append text "\n"}
            append text $block
        } else {
            set text [string replace $original {*}$blockRange $block]
        }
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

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
    if {[dict get $info separator] && $a > 0 && [string index $text $a-1] eq "\n"} {incr a -1}
    set last [expr {$b+[string length $end]-1}]
    if {[string index $text $last+1] eq "\r"} {incr last}
    if {[string index $text $last+1] eq "\n"} {incr last}
    return [list [string replace $text $a $last] $info]
}

# Capture startup bytes and distinguish an absent file from an empty one.
proc ::portable_install::startup_state {} {
    variable rc
    if {[catch {file type $rc} type options]} {
        if {[lrange [dict get $options -errorcode] 0 1] eq {POSIX ENOENT}} {
            return [list 0 {}]
        }
        return -options $options $type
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

# Remove only unchanged managed files in an installer-created release directory.
# Leave user additions, modified copies and developer checkouts intact.
proc ::portable_install::retire {old} {
    variable base
    variable files
    if {$old eq "" || [dict get $old mode] ne "standard"} return
    set dir [dict get $old directory]
    if {[file dirname $dir] ne $base || ![regexp {^runtime-[0-9]+$} [file tail $dir]]} return
    if {![file isdirectory $dir] || [file type $dir] eq "link"} return
    if {[file exists $dir/lib] && [file type $dir/lib] eq "link"} return
    foreach name $files {
        set path $dir/$name
        if {[dict exists $old checks $name] && [file isfile $path] && [file type $path] eq "file" &&
            [zlib crc32 [bytes $path]] eq [dict get $old checks $name]} {file delete -- $path}
    }
    catch {file delete $dir/lib}
    catch {file delete $dir}
}

# Serialize startup changes by installer processes. Status inspection is read-only.
proc ::portable_install::manage {action} {
    variable rc
    if {$action eq "-status"} {return [manage_registration $action]}
    set lock $rc.portable-save.lock
    if {[catch {open $lock {WRONLY CREAT EXCL}} channel]} {
        error "Cannot acquire installer lock $lock: $channel"
    }
    try {
        close $channel
        return [manage_registration $action]
    } finally {file delete -- $lock}
}

# Install or remove under the installer lock, using a checked startup file snapshot.
proc ::portable_install::manage_registration {action} {
    variable repo
    variable rc
    variable base
    variable files
    variable start
    variable end
    set expected [startup_state]
    lassign $expected existed original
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
        if {$text eq "" && [dict get $old created]} {file delete $rc}
        retire $old
        return "Registration removed. Restart VMD to unload the integration."
    }
    set mode [expr {$action eq "-developer" ? "developer" : "standard"}]
    set dir $repo
    set created [expr {$old eq "" ? !$existed : [dict get $old created]}]
    set sep [expr {$text ne "" && [string index $text end] ne "\n"}]
    set checks {}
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
                dict set checks $name [zlib crc32 [bytes $dir/$name]]
            }
        }
        if {![file readable $dir/portable_save.tcl]} {error "Missing runtime at $dir"}
        set info [dict create directory $dir mode $mode created $created separator $sep checks $checks]
        set hex [binary encode hex [encoding convertto utf-8 $info]]
        if {$sep} {append text "\n"}
        set script [list source $dir/portable_save.tcl]
        append text [encoding convertto utf-8 "$start\n# registration $hex\nif {\[catch [list $script] ::vmdPortableError\]} {puts stderr \"Portable Save unavailable. Reinstall to repair. \$::vmdPortableError\"}\nunset -nocomplain ::vmdPortableError\n$end\n"]
        publish $text $expected
    } on error {message options} {
        if {$staged ne ""} {file delete -force -- $staged}
        return -options $options $message
    }
    if {[llength [info commands molinfo]]} {uplevel #0 $script}
    if {$old ne "" && [dict get $old directory] ne $dir} {retire $old}
    return [manage -status]
}

# Public noninteractive entry point. Return a readable status or propagate installation errors.
proc ::portable_install {{action -standard}} {
    if {$action ni {-standard -developer -status -uninstall}} {
        error "Use portable_install with -standard, -developer, -status or -uninstall."
    }
    return [::portable_install::manage $action]
}

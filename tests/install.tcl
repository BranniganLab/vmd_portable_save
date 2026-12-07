# Exercise registration using only an isolated temporary home and developer copy.
set repo [file dirname [file dirname [file normalize [info script]]]]
set f [file tempfile home]
close $f
file delete $home
file mkdir $home
set home [file normalize $home]
set ::env(HOME) $home
# Fail a lifecycle check without modifying the real user startup file.
proc check {expr} {
    if {![uplevel 1 [list expr $expr]]} {error "Failed $expr"}
}
try {
    set rc $home/[expr {$::tcl_platform(platform) eq "windows" ? "vmd.rc" : ".vmdrc"}]
    set f [open $rc w]
    fconfigure $f -translation lf
    puts $f {set original 42}
    close $f
    source $repo/installer.tcl
    check {$::portable_install::rc eq $rc}
    set lock $rc.portable-save.lock
    close [open $lock {WRONLY CREAT EXCL}]
    foreach action {-standard -uninstall} {
        check {[catch {portable_install $action} reason options]}
        check {[lrange [dict get $options -errorcode] 0 1] eq {POSIX EEXIST}}
        check {[string match "*If no other Portable Save installer is running, remove $lock and retry." $reason]}
        check {[file exists $lock]}
    }
    file delete $lock

    set ::portable_install::rc $rc/missing
    check {[catch {portable_install} reason] && [string match {*installer lock*} $reason]}
    check {![string match {*and retry*} $reason]}
    set ::portable_install::rc $rc

    set target $home/dotfiles.vmdrc
    file rename -- $rc $target
    if {[catch {file link -symbolic $rc $target} reason options]} {
        # Creating symlinks can require additional privileges on Windows.
        if {$::tcl_platform(platform) ne "windows"} {return -options $options $reason}
    } else {
        foreach action {-status -standard -developer -uninstall} {
            check {[catch {portable_install $action} reason] && [string match {*is a symbolic link*} $reason]}
            check {[file type $rc] eq "link" && [file readlink $rc] eq $target}
            check {[::portable_install::bytes $target] eq "set original 42\n"}
            check {![file exists $lock]}
        }
        file delete -- $rc
    }
    file rename -- $target $rc
    rename ::portable_install::publish ::portable_install::actual_publish
    # Edit the startup file after inspection and runtime staging.
    proc ::portable_install::publish {text expected} {
        set channel [open $::portable_install::rc a]
        fconfigure $channel -translation lf
        puts $channel {set concurrentEdit 1}
        close $channel
        tailcall ::portable_install::actual_publish $text $expected
    }
    try {
        check {[catch {portable_install} reason] && [string match {*Startup file changed*} $reason]}
        check {[::portable_install::bytes $rc] eq "set original 42\nset concurrentEdit 1\n"}
        check {![file exists $lock]}
        check {[glob -nocomplain $::portable_install::base/runtime-*] eq ""}
    } finally {
        rename ::portable_install::publish {}
        rename ::portable_install::actual_publish ::portable_install::publish
    }
    set f [open $rc w]
    fconfigure $f -translation lf
    puts $f {set original 42}
    close $f
    portable_install
    source $rc
    set first $::portable_snapshot::scriptDir
    # Make the installer see a running VMD without loading VMD in this test.
    proc molinfo {args} {error "Unexpected live VMD call"}
    try {
        set message [portable_install]
        check {[string match {*next VMD launch*} $message]}
        check {$::portable_snapshot::scriptDir eq $first}
    } finally {rename molinfo {}}
    source $rc
    set second $::portable_snapshot::scriptDir
    check {$original == 42 && [llength [info commands portable_save]]}
    check {$first ne $second && [file readable $first/lib/validation.tcl]}
    check {[llength [glob $rc.backup.*]] == 2}
    check {[string match *standard* [portable_install -status]]}
    set copy "$home/# BEGIN vmd_portable_save checkout # END vmd_portable_save"
    file mkdir $copy
    foreach name {installer.tcl install.tcl portable_save.tcl load.tcl lib} {file copy $repo/$name $copy}
    source $copy/installer.tcl
    portable_install -developer
    check {[string match *developer* [portable_install -status]]}
    set startup [::portable_install::bytes $rc]
    set crlf [string map [list "\n" "\r\n"] $startup]
    check {[lindex [::portable_install::inspect $crlf] 0] eq "set original 42\r\n"}
    check {[catch {::portable_install::inspect "$startup\n# BEGIN vmd_portable_save\n"}]}
    portable_install -developer
    source $rc
    check {$::portable_snapshot::scriptDir eq $copy}
    file rename $copy $home/moved
    set f [open $rc a]
    fconfigure $f -translation lf
    puts $f {set later 99}
    close $f
    source $rc
    check {$later == 99}
    portable_install -uninstall
    check {[file exists $home/moved/portable_save.tcl]}
    check {[file readable $second/lib/validation.tcl]}
    set f [open $rc]
    check {[read $f] eq "set original 42\nset later 99\n"}
    close $f
    file delete $rc
    source $repo/installer.tcl
    portable_install -standard
    source $rc
    set active $::portable_snapshot::scriptDir
    portable_install -uninstall
    check {[llength [info commands portable_save]] && [file readable $active/lib/validation.tcl] &&
        [file readable $active/lib/load.tcl]}
    check {[file exists $rc] && [::portable_install::bytes $rc] eq ""}
    set f [open $rc w]
    fconfigure $f -translation lf
    puts -nonewline $f {set original 42}
    close $f
    portable_install -developer
    portable_install -uninstall
    check {[::portable_install::bytes $rc] eq "set original 42"}
    portable_install -developer
    set f [open $rc a]
    fconfigure $f -translation lf
    puts $f {set later 99}
    close $f
    portable_install -developer
    set startup [::portable_install::bytes $rc]
    check {[string first "# BEGIN vmd_portable_save" $startup] < [string first "set later 99" $startup]}
    portable_install -uninstall
    check {[::portable_install::bytes $rc] eq "set original 42\nset later 99\n"}
    puts PASS
} finally {file delete -force $home}

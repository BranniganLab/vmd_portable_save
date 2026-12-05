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
    set rc $home/.vmdrc
    set f [open $rc w]
    puts $f {set original 42}
    close $f
    source $repo/installer.tcl
    check {$::portable_install::rc eq $rc}
    portable_install
    portable_install
    source $rc
    check {$original == 42 && [llength [info commands portable_save]]}
    check {[llength [glob $rc.backup.*]] == 2}
    check {[string match *standard* [portable_install -status]]}
    set copy "$home/developer checkout"
    file mkdir $copy
    foreach name {installer.tcl install.tcl portable_save.tcl load.tcl lib} {file copy $repo/$name $copy}
    source $copy/installer.tcl
    portable_install -developer
    source $rc
    check {$::portable_snapshot::scriptDir eq $copy}
    file rename $copy $home/moved
    set f [open $rc a]
    puts $f {set later 99}
    close $f
    source $rc
    check {$later == 99}
    portable_install -uninstall
    check {[file exists $home/moved/portable_save.tcl]}
    set f [open $rc]
    check {[read $f] eq "set original 42\nset later 99\n"}
    close $f
    puts PASS
} finally {file delete -force $home}

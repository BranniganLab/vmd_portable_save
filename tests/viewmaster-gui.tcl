# Run as VMD's -startup script from the repository root in a fresh graphical process.
# Report results to VMD_PORTABLE_TEST_LOG and use only a private temporary bundle.
set log [open $::env(VMD_PORTABLE_TEST_LOG) w]
# Fail a GUI acceptance check with its expression.
proc check {expression} {
    if {![uplevel 1 [list expr $expression]]} {error "Failed $expression"}
}
set ch [file tempfile root]
close $ch
file delete $root
file mkdir $root
if {[catch {
    source portable_save.tcl
    package require ViewMaster
    set ::ViewMaster::sessionfile $root/native.vmd
    ::ViewMaster::init
    ::portable_snapshot::watch_viewmaster
    set m [mol new tests/fixtures/three-atom.psf waitfor all]
    mol addfile tests/fixtures/three-atom.dcd waitfor all molid $m
    update
    ::ViewMaster::do_save
    set id $::ViewMaster::current_view
    set ::ViewMaster::states($id,note) First
    portable_save $root/scene -views all
    set bundle [::portable_format::validate_configuration_records $root/scene]
    set entry [lindex [dict get $bundle catalog] 1]
    check {[dict exists $entry thumbnail]}
    set image [::portable_viewmaster::read_thumbnail $root/scene $entry]
    check {[image width $image] > 0}
    image delete $image
    file delete $root/scene/[dict get $entry thumbnail]
    ::portable_format::validate_configuration_records $root/scene
    check {[catch {portable_load $root/scene -viewmaster on}]}
    ::ViewMaster::do_delete $id
    mol delete all
    file delete $root/native.vmd
    portable_load $root/scene -viewmaster yes
    check {$::ViewMaster::autosave && ![file exists $root/native.vmd]}
    check {[llength $::ViewMaster::viewlist] == 1}
    set id [lindex $::ViewMaster::viewlist 0]
    check {$::ViewMaster::states($id,note) eq "First"}
    ::ViewMaster::do_restore $id
    portable_save $root/scene -views all -overwrite on -reuse [molinfo list]
} message opts]} {
    puts $log [dict get $opts -errorinfo]
} else {puts $log PASS}
close $log
file delete -force $root
quit

# Run in a fresh VMD process. Native probes do not source portable code or tracing.
# Compare the same small scene with/without save and explicit deletion/shutdown.

# Flush a readable boundary marker so a native crash leaves its last operation.
proc probe_step {message} {
    puts "STEP: $message"
    flush stdout
}

# Construct a native molecule with trajectory channels and the failing test's reps.
# Return its molecule ID; no topology, DCD writer, or portable code is involved.
proc probe_molecule {} {
    probe_step {Create native molecule}
    set molid [mol new atoms 3]
    mol addfile [file join tests fixtures three-atom.xyz] type xyz waitfor all molid $molid
    set selection [atomselect $molid all]
    for {set frame 0} {$frame < 3} {incr frame} {
        probe_step "Populate frame $frame"
        $selection frame $frame
        $selection set {x y z user4} {{0 0 0 20.5} {1 0 0 21.5} {2 0 0 22.5}}
        molinfo $molid set frame $frame
        molinfo $molid set {a b c alpha beta gamma} {30 31 32 80 85 95}
    }
    $selection delete
    probe_step {Configure representation, periodic images, and clipping}
    if {[molinfo $molid get numreps] == 0} {mol addrep $molid}
    mol modstyle 0 $molid Licorice 0.5 12 12
    mol modselect 0 $molid {index 0}
    mol modcolor 0 $molid User4
    mol showperiodic $molid 0 xX
    mol numperiodic $molid 0 2
    mol clipplane center 0 0 $molid {1 2 3}
    mol clipplane status 0 0 $molid 1
    molinfo $molid set frame 1
    return $molid
}

puts "VMD version: [vmdinfo version]; Tcl version: [info patchlevel]"
set mode $::env(PORTABLE_TEST)
probe_step "Begin $mode (no execution traces)"
if {[catch {
    if {$mode eq "probe-psf-dcd-delete"} {
        set dcd [file join $::env(PORTABLE_PROBE_ROOT) probe.dcd]
        probe_step {Load three-atom PSF fixture}
        set molid [mol new [file join tests fixtures three-atom.psf] type psf waitfor all]
        probe_step {Load existing three-atom DCD fixture}
        mol addfile [file join tests fixtures three-atom.dcd] type dcd waitfor all molid $molid
        probe_step {Write DCD}
        animate write dcd $dcd waitfor all $molid
        probe_step {DCD write returned}
        if {![file exists $dcd] || [file size $dcd] == 0} {
            error {DCD write did not produce a file}
        }
    } elseif {$mode ne "probe-empty-shutdown"} {
        set molid [probe_molecule]
        if {[string match probe-save-* $mode]} {
            if {[package vcompare [info patchlevel] 8.6] < 0} {
                puts {UNSUPPORTED: Save requires Tcl 8.6.}
                exit 2
            }
            probe_step {Source portable code}
            source portable_save.tcl
            probe_step {Save native molecule}
            puts [portable_save [file join $::env(PORTABLE_PROBE_ROOT) $mode]]
            probe_step {Save returned}
        }
    }
    if {[string match *-delete $mode]} {
        probe_step "Delete molecule $molid"
        mol delete $molid
        probe_step "Deletion returned; remaining molecules: [llength [molinfo list]]"
        if {[llength [molinfo list]] != 0} {error {Molecule deletion did not complete}}
    }
} message options]} {
    puts stderr "FAIL: $message"
    puts stderr [dict get $options -errorinfo]
    exit 1
}
puts "PASS: $mode operations completed"
probe_step {Request VMD shutdown}
# Keep shutdown outside catch, unlike the original test driver.
quit

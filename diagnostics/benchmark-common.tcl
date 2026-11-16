# Shared synthetic trajectory fixtures; source after portable_save.tcl.

# Return total regular-file bytes beneath a configuration directory.
proc benchmark_bytes {directory} {
    set bytes 0
    foreach path [glob -nocomplain -directory $directory *] {
        if {[file isdirectory $path]} {
            incr bytes [benchmark_bytes $path]
        } else {
            incr bytes [file size $path]
        }
    }
    return $bytes
}

# Create a synthetic trajectory with distinct coordinates and periodic cells per frame.
# Return its molecule ID; the caller must delete it after benchmarking.
proc benchmark_molecule {atoms frames} {
    set molid [mol new atoms $atoms]
    animate dup $molid
    set selection [atomselect $molid all frame 0]
    set first [atomselect $molid {index 0} frame 0]
    try {
        set coordinates {}
        for {set atom 0} {$atom < $atoms} {incr atom} {
            lappend coordinates [list [expr {$atom % 100}] [expr {($atom / 100) % 100}] [expr {$atom / 10000}]]
        }
        $selection set {x y z} $coordinates
        for {set frame 0} {$frame < $frames} {incr frame} {
            if {$frame > 0} { animate dup $molid }
            molinfo $molid set frame $frame
            $first frame $frame
            $first set x [expr {$frame / 8.0}]
            molinfo $molid set {a b c alpha beta gamma} [list [expr {100.0 + $frame / 1000.0}] 101 102 90 90 90]
        }
        mol addrep $molid
        mol modstyle 0 $molid Lines
        molinfo $molid set frame [expr {$frames / 2}]
    } finally {
        $first delete
        $selection delete
    }
    return $molid
}

# Set all four channels on 1% or 100% of atoms, with frame-varying values.
# The zero case uses VMD's untouched default channels. Called before any timed save.
proc benchmark_channels {molid pattern atoms frames} {
    if {$pattern eq "zero"} { return }
    set count [expr {$pattern eq "sparse" ? max(1, $atoms / 100) : $atoms}]
    set selection [atomselect $molid "index 0 to [expr {$count - 1}]"]
    try {
        for {set frame 0} {$frame < $frames} {incr frame} {
            $selection frame $frame
            $selection set {user user2 user3 user4} \
                [lrepeat $count [list [expr {1.25 + $frame / 1000.0}] -2.5 3.75 -4.125]]
        }
    } finally {
        $selection delete
    }
}


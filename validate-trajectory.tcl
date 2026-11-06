# Private VMD process entrypoint. Arguments are the trusted loader, stage, and scratch paths.

# Return the allowed absolute coordinate error in angstroms for this writer.
proc coordinate_tolerance {format} {
    switch -- $format {
        dcd - trr { return 0.0 }
        pdb - pqr - mol2 { return 0.00051 }
        xtc - gro { return 0.0051 }
        default { return 0.00001 }
    }
}

# Compare one frame in atom order with its streamed float32 reference.
# Fail with a frame and atom index if a coordinate is invalid or differs.
proc compare_frame {reference selection atoms frame tolerance subject} {
    set values [::portable_load::read_binary $reference [expr {12 * $atoms}] r* [expr {3 * $atoms}] $subject]
    set atom 0
    foreach row [$selection get {x y z}] {
        foreach actual $row axis {0 1 2} {
            set expected [lindex $values [expr {3 * $atom + $axis}]]
            if {[catch {expr {abs($actual - $expected) <= $tolerance}} match] || !$match} {
                error "$subject differs at frame $frame, atom $atom (expected $expected, read $actual)."
            }
        }
        incr atom
    }
}

# Read a bounded batch of frames and compare it to the reference, then delete
# the temporary molecule. The final batch also probes for one unexpected frame.
proc validate_batch {reference path format atoms first last frames subject} {
    set molid [mol new atoms $atoms]
    try {
        set final [expr {$last == $frames - 1}]
        if {[catch {
            mol addfile $path type $format first $first last [expr {$last + $final}] \
                waitfor all autobonds off filebonds off molid $molid
        } message]} {
            error "Cannot read $subject. $message"
        }
        if {[molinfo $molid get {numatoms numframes}] ne [list $atoms [expr {$last - $first + 1}]]} {
            error "$subject has an unexpected atom or frame count near frame $first."
        }
        set selection [atomselect $molid all]
        try {
            set tolerance [coordinate_tolerance $format]
            for {set frame $first} {$frame <= $last} {incr frame} {
                $selection frame [expr {$frame - $first}]
                compare_frame $reference $selection $atoms $frame $tolerance $subject
            }
        } finally {
            $selection delete
        }
    } finally {
        mol delete $molid
    }
}

# Validate each staged trajectory against its reference without accumulating frames.
proc validate_configuration {stage scratch} {
    set configuration [::portable_load::preflight $stage]
    dict for {id data} [dict get $configuration molecules] {
        if {![dict exists $data trajectory]} {
            continue
        }
        set atoms [dict get $data entry atomCount]
        set frames [dict get $data entry frameCount]
        set format [dict get $data trajectory format]
        set path [dict get $data trajectory file]
        set subject "Molecule $id ([dict get $data entry name]) $format trajectory"
        # Cap each batch at 256 frames or about 64 MiB of coordinate arrays.
        set batch [expr {max(1, min(256, 67108864 / (12 * $atoms)))}]
        set reference [open [file join $scratch $id.bin] rb]
        try {
            for {set first 0} {$first < $frames} {incr first $batch} {
                set last [expr {min($frames - 1, $first + $batch - 1)}]
                validate_batch $reference $path $format $atoms $first $last $frames $subject
            }
            if {[read $reference 1] ne ""} {
                error "Extra reference coordinates for $subject."
            }
        } finally {
            close $reference
        }
    }
}

if {[catch {
    if {[llength $argv] != 3} {
        error "Expected loader, configuration, and scratch paths."
    }
    lassign $argv loader stage scratch
    set portable_load_library_only 1
    source $loader
    validate_configuration $stage $scratch
} message]} {
    puts "PORTABLE_VALIDATOR_FAIL [string map [list \n { } \r { }] $message]"
    flush stdout
    exit 1
}
puts PORTABLE_VALIDATOR_PASS
flush stdout
quit

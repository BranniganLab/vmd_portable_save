# Run in the system terminal: vmd -dispdev text -startup /dev/null -e reproduce-psf-dcd-delete.tcl
# By default load matching PDB coordinates. Set VMD_REPRO_PSF_ONLY=1 to
# repeat the original PSF-only sequence that crashed on Linux VMD 2.0.0.
set channel [file tempfile psf]
puts $channel {PSF

       1 !NTITLE
 REMARKS checkpoint 4 test fixture

       3 !NATOM
       1 SEG  1    MOL  C1   CT       0.000000       12.0110           0
       2 SEG  1    MOL  C2   CT       0.000000       12.0110           0
       3 SEG  1    MOL  O1   OT       0.000000       15.9990           0

       2 !NBOND: bonds
       1       2       2       3

       1 !NTHETA: angles
       1       2       3

       0 !NPHI: dihedrals

       0 !NIMPHI: impropers

       0 !NDON: donors

       0 !NACC: acceptors

       0 !NNB

       0       0       0

       0       0 !NGRP}
close $channel
set dcd "${psf}.dcd"
set pdb "${psf}.pdb"

try {
    puts "VMD [vmdinfo version], Tcl [info patchlevel]"
    set molid [mol new $psf type psf waitfor all]
    if {[info exists ::env(VMD_REPRO_PSF_ONLY)] && $::env(VMD_REPRO_PSF_ONLY) eq "1"} {
        puts {Mode: PSF only}
        for {set frame 0} {$frame < 3} {incr frame} {
            animate dup $molid
        }
    } else {
        puts {Mode: PSF plus PDB}
        set channel [open $pdb {WRONLY CREAT EXCL}]
        try {
            puts $channel {ATOM      1  C1  MOL A   1       1.000   2.000   3.000  1.00  0.00           C
ATOM      2  C2  MOL A   1       2.500   2.000   3.000  1.00  0.00           C
ATOM      3  O1  MOL A   1       3.000   3.200   3.000  1.00  0.00           O
END}
        } finally {
            close $channel
        }
        mol addfile $pdb type pdb waitfor all molid $molid
        set selection [atomselect $molid all]
        set coordinates [$selection get x]
        $selection delete
        if {$coordinates ne {1.0 2.5 3.0}} {
            error "Unexpected PDB x coordinates: $coordinates"
        }
        puts {PDB coordinates verified.}
    }
    while {[molinfo $molid get numframes] < 3} {
        animate dup $molid
    }
    animate write dcd $dcd waitfor all $molid
    puts "DCD write returned. Deleting molecule $molid."
    flush stdout
    mol delete $molid
    puts {Molecule deletion returned.}
} finally {
    file delete -- $psf $pdb $dcd
}
quit

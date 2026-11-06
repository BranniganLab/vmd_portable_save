# Run in the system terminal: vmd -dispdev text -startup /dev/null -e reproduce-psf-dcd-delete.tcl
# Stable VMD 2.0.0 on Linux has crashed at mol delete after the DCD write.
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

try {
    puts "VMD [vmdinfo version], Tcl [info patchlevel]"
    set molid [mol new $psf type psf waitfor all]
    for {set frame 0} {$frame < 3} {incr frame} {
        animate dup $molid
    }
    animate write dcd $dcd waitfor all $molid
    puts "DCD write returned. Deleting molecule $molid."
    flush stdout
    mol delete $molid
    puts {Molecule deletion returned.}
} finally {
    file delete -- $psf $dcd
}
quit

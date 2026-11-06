# Implementation sequence for source-format trajectory export

Implement the acceptance requirements in [trajectory-export-bdd.md](trajectory-export-bdd.md).
The work is planned as five independently reviewable commits, with Linux checkpoints.

## 1. Replace test frame generation

- Add small checked-in coordinate and trajectory fixtures.
- Remove `animate dup` from standard tests and the diagnostic runner.
- Keep the historical standalone crash reproducer separate from acceptance tests.
- Preserve the existing assertions while changing fixture preparation.
- Run local checks, commit, and establish a stable VMD 2.0.0 Linux baseline before changing save/load.

## 2. Add source-format selection and export

- Identify source formats from VMD's loaded-file metadata.
- Export the frames currently in VMD through the appropriate writer, preserving coordinate edits and frame order.
- Use DCD for absent or mixed source formats, as specified in the BDD document.
- Report unavailable writers and unsupported frame counts clearly.
- Verify export followed by molecule deletion on Linux using an existing trajectory.
- Keep this increment independently testable before wiring version 2 into the public commands.

## 3. Implement version 2 save and load together

- Save native trajectory files plus streamed binary records for all four user channels and periodic cells.
- Load frames through VMD's trajectory reader without `animate dup`.
- Update manifests, exact file inventories, overwrite handling, and version 1 rejection.
- Preserve atomic publication and the live scene state.
- Keep `portable_save` and `portable_load` behavior and messages consistent.
- Complete the public save/load round trip before treating this increment as usable.

## 4. Add validation and failure handling

- Validate exported trajectories in an isolated VMD process.
- Check atom count, frame count, frame order, and coordinates within format-appropriate tolerances.
- Keep validation and auxiliary-record processing memory bounded.
- Cover truncated files, unavailable writers, validator crashes, cleanup, and protection of existing destinations.
- Detect crashes even when a VMD launcher returns exit status zero.

## 5. Run acceptance checks and update documentation

- Verify DCD and a second supported source format, relocation, edited frames, all user channels, and periodic cells.
- Exercise the normal Linux workflow: load an existing trajectory, edit, save, delete the original molecule, load, and exit.
- Test a configuration exceeding 2 GB on stable Linux VMD 2.0.0.
- Update the README and format documentation to match verified behavior and version 2 compatibility.
- Record remaining failures accurately before declaring acceptance complete.

## Working agreements and diagnostic context

- Read AGENTS.md before editing. Every new or changed procedure needs its documented contract.
- Export the live trajectory in its source format. Copying the original file would omit live edits.
- The user chose DCD as the default for missing or mixed source formats and chose new-format-only loading.
- The current implementation writes coordinates and four user channels to `frames.tcldata`, then reads the entire trajectory into Tcl during validation and loading. This explains the scalability concern behind the change.
- A standalone PSF/PDB, `animate dup`, DCD-write, molecule-delete sequence crashes in stable Linux VMD 2.0.0. GDB shows an invalid free in `DrawMolecule::~DrawMolecule()`.
- Ezry reports that the crash does not occur when an existing DCD is loaded instead. Verify the relevant export/delete workflow rather than assuming this establishes the cause.
- Commit every increment needed for remote testing before providing Linux commands. The user pushes locally and pulls remotely.
- Linux testing uses the system-terminal executable `$HOME/opt/vmd-2.0.0/bin/vmd`. Linux acceptance requires results from that environment.
- The first Linux checkpoint follows step 1. The critical early export/delete checkpoint follows step 2.

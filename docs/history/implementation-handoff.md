# Implementation handoff

Implement the portable VMD snapshot tool in the existing Git repository:

`/Users/grace/work/Research/Workshop/vmd_portable_save/vmd_portable_save`

Use that directory as the working directory. Do not initialize another repository
or place implementation files in its parent directory.

Read these specifications first:

- `docs/history/behavior-spec.md`
- `docs/history/portable_snapshot.feature`

Treat them as the agreed requirements. Follow the eight implementation checkpoints
in the behavior specification. Begin with checkpoint 1 only; stop at each checkpoint
for review before proceeding.

For each checkpoint:

1. Inspect the workspace, Git status, and applicable AGENTS.md instructions.
2. Implement the checkpoint and its relevant acceptance checks.
3. Update specifications as necessary, identifying proposed behavioral changes.
4. Run appropriate validation.
5. Summarize changes, results, limitations, and unresolved decisions.
6. Commit the checkpoint, then stop for review.

The feature file is a BDD specification, not an executable test suite yet. Choose
practical Tcl/VMD checks and manual GUI checks as needed. Distinguish tested
behavior from assumptions.

Key requirements:

- Do not call VMD's built-in state saver.
- Export self-contained bundles with all atoms and loaded frames of included molecules.
- Preserve per-frame periodic-cell parameters and representation replication settings.
- Support current and selected ViewMaster views.
- Resolve ambiguous molecule associations during saving through a Tk dialog.
- Load bundled molecules automatically without mapping prompts.
- Preserve the live scene during saving and protect existing output directories.
- Target VMD 1.9.4a54 and later on macOS, Linux, and Windows; report only compatibility actually verified.

VMD 1.9.4a57 is installed locally at:

`/Applications/VMD_1.9.4a57-arm64-Rev12.app`

Begin by reading the docs and resolving checkpoint 1's interface and bundle-format
details. Do not implement later checkpoints yet.

# Acceptance sequence

Each scenario is a manual acceptance check until an automated counterpart is recorded. Tags identify the first relevant checkpoint and baseline behavior. Exercise GUI scenarios with stock and patched ViewMaster 2.6. Run console checks with the repository diagnostic runner. Repeat restoration after editing and resaving, relocate both copies, and verify standalone loading after uninstall.

1. Document ViewMaster integration BDD specification
2. Extend bundle format for metadata and incremental saving
3. Preserve exact view frames with per-molecule frame selection
4. Add automatic topology selection and per-molecule overrides
5. Track bundle molecule and view associations across a VMD session
6. Support incremental bundle updates with per-molecule save actions
7. Estimate bundle size and additional disk requirements
8. Preserve ViewMaster thumbnails in portable bundles
9. Restore editable ViewMaster views from bundles
10. Add progress reporting and safe cancellation to bundle operations
11. Integrate bundle commands into the ViewMaster File menu
12. Add the ViewMaster Save Bundle dialog
13. Add the ViewMaster Load Bundle dialog
14. Add graphical and command-line installation management
15. Document and verify the complete ViewMaster bundle workflow

Existing regression coverage includes load-views, export-trajectory, load-channels, load-topology, save-safety and load-validation. Run each checkpoint's focused checks before committing. Repeat the full suite at release.

## Verification map

| Feature | Automated check |
| --- | --- |
| Installation | `tests/install.tcl` |
| Menu, editable views, thumbnails, preferences and dialogs | `tests/viewmaster-gui.tcl` |
| Metadata and relocated standalone loading | `tests/load-single.tcl` |
| Frames, estimates and unchanged molecular files | `tests/save-current-frame.tcl`, `tests/load-channels.tcl` |
| Automatic topology | `tests/load-topology.tcl` |
| Cancellation, retain/remove and independent copies | `tests/viewmaster-gui.tcl`, `tests/save-current-frame.tcl` |
| Concurrent bundle replacement and frame reindexing during load or reuse | `tests/load-single.tcl`, `tests/viewmaster-gui.tcl`, `tests/save-current-frame.tcl` |
| Retained materials and nested macros | `tests/viewmaster-gui.tcl` |
| Cached frame mapping checks | `tests/load-single.tcl`, `tests/session-contracts.tcl` |
| Destination protection | `tests/save-safety.tcl` |

Follow [Run the local checks](../../verification.md#run-the-local-checks) for
the diagnostic runner and its `--vmd` option. If you have a local `LOCAL.md`,
use it for machine-specific VMD paths.

Run the graphical check from the repository root in the **system terminal**
with the same VMD executable.

```sh
VMD_PORTABLE_TEST_LOG=/tmp/viewmaster-gui.log /path/to/vmd -startup "$PWD/tests/viewmaster-gui.tcl"
```

After the run, check `/tmp/viewmaster-gui.log`. The last line must be `PASS`.
A failed assertion is reported in the log before VMD exits.

For a second run against patched ViewMaster 2.6, set `VMD_TEST_VIEWMASTER` to
the patched plugin's Tcl file.

# Verification report

## Tested environment

VMD 1.9.4a57, Tcl 8.6.12, arm64 macOS 14.5. The automated tests ran in
separate VMD text-mode processes with startup preferences disabled. Linux,
Windows, and other VMD versions remain unverified.

| Check | Result |
| --- | --- |
| `capture-current.tcl` | Passed. Checked inclusion, hidden reps, clipping, appearance queries, and unchanged live state after success and failure. |
| `export-molecules.tcl` | Passed. Reloaded all atoms, bonds, frames, user channels, and changing and unset cells into scratch molecules. Checked cleanup and frame loading after a forced failure. |
| `load-single.tcl` | Passed. Used public save with PSF autodiscovery, removed original PSF and DCD, relocated the full configuration, and loaded into an occupied workspace. Checked new molecule IDs, edited trajectory data, and preserved existing molecule state. |
| `load-topology.tcl` | Passed with ParmEd's [AMBER test topology](https://github.com/ParmEd/ParmEd/blob/master/test/files/ala_ala_ala.parm7). Checked a relocated full configuration and rejection of a missing topology file or unavailable TPR reader. |
| `load-views.tcl` | Passed. Used ViewMaster 2.6 save routines with GUI callbacks stubbed. Public save wrote both an ordered selection and all views. A full configuration moved to a path with spaces and a non-ASCII character loaded without ViewMaster. Switching reproduced visibility, frames, transforms, colors, and periodic settings. The check also exercised mapping validation and simulated confirmation and cancellation. |
| `save-safety.tcl` | Passed. Checked destination protection, overwrite, rollback after forced staging and publication errors, and strict and best-effort load behavior. |

## Run the local checks

Paste this block into Terminal. Each check prints a `PASS:` line on success.
The optional AMBER check requires a local fixture. Set `VMD_TEST_TOPOLOGY` to
its absolute path before running the block to include that check.

```bash
(
  set -e
  cd "/Users/grace/work/Research/Workshop/vmd_portable_save/vmd_portable_save"
  export VMDDIR="/Applications/VMD_1.9.4a57-arm64-Rev12.app/Contents/vmd"
  export VMD_TEST_VIEWMASTER="$VMDDIR/plugins/noarch/tcl/viewmaster2.6/viewmaster.tcl"
  log=$(mktemp)
  trap 'rm -f "$log"' EXIT
  set -- capture-current export-molecules load-single load-views save-safety
  if [ -n "${VMD_TEST_TOPOLOGY:-}" ]; then
    export VMD_TEST_TOPOLOGY
    set -- "$@" load-topology
  fi
  for check in "$@"; do
    if "$VMDDIR/vmd_MACOSXARM64" -dispdev text -startup /dev/null \
      -e "tests/$check.tcl" >"$log" 2>&1 && grep '^PASS: ' "$log"; then
      continue
    fi
    cat "$log"
    exit 1
  done
)
```

## Remaining gaps

- The user confirmed that the original graphical mapping dialog worked.
  The compact revision and rendered scene appearance still need a
  graphical check. Automated checks query VMD state.
- The local build lacks a TPR reader. Its missing-reader diagnostic passed,
  and a TPR round trip requires a VMD build that includes the reader.
- Load rejects non-default residue insertion codes during preflight.
  VMD exposes them for capture but its atom-selection setter is read-only.
- Historical clipping is unavailable in ViewMaster 2.6 saved records. The
  load result reports that omission and loads default planes for those reps.
- Some compatibility problems can only be detected while applying the
  scene. A late failure can leave global appearance changes in place.

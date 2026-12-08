# Verification report

## Tested environment

The standard suite passed on arm64 macOS with VMD 1.9.4a57 and Tcl 8.6.12.
It also passed on x86-64 Linux with stable VMD 2.0.0 and Tcl 8.6.17 at the
step 4 checkpoint (`f0f8f0a`). The checks ran in fresh VMD text-mode
processes with startup preferences disabled. The full-size acceptance run
and Windows remain unverified.

| Check | Result |
| --- | --- |
| `capture-current.tcl` | Passed. Checked inclusion, hidden reps, clipping, appearance queries, and unchanged live state after success and failure. |
| `export-molecules.tcl` | Passed. Reloaded all atoms, bonds, frames, user channels, and changing and unset cells into scratch molecules. Checked cleanup and frame loading after a forced failure. |
| `load-single.tcl` | Passed. Used public save with PSF autodiscovery, removed original PSF and DCD, relocated the full configuration, and loaded into an occupied workspace. Checked DCD and XYZ formats, edited trajectory data, new molecule IDs, and preserved existing molecule state. |
| `load-topology.tcl` | Passed with the checked-in AMBER topology. Checked a relocated full configuration and rejection of a missing topology file or unavailable TPR reader. |
| `load-views.tcl` | Passed. Used ViewMaster 2.6 save routines with GUI callbacks stubbed. Public save wrote both an ordered selection and all views. A full configuration moved to a path with spaces and a non-ASCII character loaded without ViewMaster. Switching reproduced visibility, frames, transforms, colors, and periodic settings. The check also exercised mapping validation and simulated confirmation and cancellation. |
| `save-safety.tcl` | Passed. Checked destination protection, overwrite, rollback after forced staging and publication errors, and strict and best-effort load behavior. |
| `load-validation.tcl` | Passed. Checks version 2 dense and version 3 dense/sparse values, finite extremes, NaN/infinity rejection before assignment in the final frame, truncation, extra data, invalid sparse counts/indices, and preservation of existing molecules/selections on failure. |

## OpenGL scene verification

All 17 standard checks passed on macOS 14.5 arm64 with VMD 1.9.4a57.
The round trips covered display settings, labels and measurements, and ordered
Tcl graphics, including graphics-only configurations. The ViewMaster check
switched between saved visibility and transforms. The occupied-workspace
checks preserved existing molecules, labels, and graphics. Compatibility
checks covered older configuration records, strict errors, best-effort
omissions, and malformed scene records.

A separate graphical round trip used two VMD processes with startup preferences
disabled and the Apple M2 Max OpenGL renderer. Saving recorded axes `Off`,
a viewport of 840 × 480, and stage location `Origin`. The receiving session
started with axes `LowerLeft` and a 1024 × 1024 viewport. Reloading restored
`Off`, 840 × 480, and `Origin`.

## Run the local checks

Run from the repository root in the **system terminal** (requires Python 3):

```bash
python3 diagnostics/run-tests.py
```

The runner finds `vmd` on PATH, uses checked-in fixtures, locates
ViewMaster in the VMD installation, and runs each check in a fresh VMD process.
It prints one result per check and the path to a `.tar.gz` file to send back.
The archive contains a summary, VMD/Tcl versions, and flushed operation logs;
it does not include molecular data from your scene. Logs may include local paths.

For a VMD executable outside PATH, use `--vmd /path/to/vmd`. To test another
version, run the same command with that version's executable. Each run creates
separate results. `--timeout 300` changes the default 180-second limit per check.
Crashes, timeouts, missing PASS markers, and unavailable capabilities are reported
separately; any result other than PASS gives the runner a nonzero exit status.
A crash message in the log overrides a PASS marker even if the VMD launcher
returns exit code zero. A crash after assertions pass is reported separately.

Six isolation checks run before the main tests: empty shutdown,
then the same small native scene with explicit deletion or shutdown, each
with and without saving, plus a PSF and existing DCD load, DCD write, and molecule deletion.
The native and PSF/DCD checks source no portable code. All six run without
execution tracing. Flushed markers show whether deletion returned
and whether shutdown began. These checks narrow the failure conditions; they
do not by themselves establish the cause of a VMD crash.

Tcl older than 8.6 is reported as unsupported for checks using the tool.
Missing ViewMaster prevents only its check. The standard suite needs no
downloads or manual fixture preparation.

The historical [standalone crash reproducer](../diagnostics/reproduce-psf-dcd-delete.tcl)
uses `animate dup` and runs separately from these checks.

### Check live trajectory export

Run the focused export and deletion check from the repository root in the
**Linux system terminal** with stable VMD 2.0.0.

```bash
python3 diagnostics/run-tests.py --vmd "$HOME/opt/vmd-2.0.0/bin/vmd" --test export-trajectory
```

The check writes the current frames after a coordinate edit and frame deletion,
deletes the source molecule, then reads the exported trajectory and checks frame
order and coordinates. It exercises the internal exporter ahead of version 2
save and load integration.

### Check version 2 save and load

Run the suite from the repository root in the **Linux system terminal** with
stable VMD 2.0.0.

```bash
python3 diagnostics/run-tests.py --vmd "$HOME/opt/vmd-2.0.0/bin/vmd"
```

The `load-single` check edits DCD and XYZ frames, saves the full configuration,
deletes the source molecules and the original PSF and DCD, and loads from the
relocated directory before requesting shutdown. `export-molecules` compares
all four user channels and the periodic cells, including an unset cell.

### Check isolated trajectory validation

The save runs a second VMD process using the current VMD executable. It rereads
the staged trajectory in batches and compares coordinates to a temporary
float32 reference in atom and frame order. Allow staging space for the
reference, which uses 12 bytes per atom per frame and is removed after validation.

The `save-safety` check covers an unavailable writer, a coordinate mismatch,
a missing validator result, and a crash message after the validator's success
marker. Each failed save must preserve the existing configuration. To run
this check alone, use the **Linux system terminal** from the repository root.

```bash
python3 diagnostics/run-tests.py --vmd "$HOME/opt/vmd-2.0.0/bin/vmd" --test save-safety
```

### Check a trajectory over 2 GiB

Run this opt-in check from the repository root in the **Linux system terminal**
with stable VMD 2.0.0.

```bash
python3 diagnostics/run-tests.py --vmd "$HOME/opt/vmd-2.0.0/bin/vmd" --test load-large --timeout 14400
```

The runner generates a 200,000-atom, 900-frame DCD in its temporary
directory. Both the source and exported DCD must exceed 2 GiB. The check
edits the middle frame, saves and validates the trajectory, deletes the
source molecule and DCD, relocates the configuration, and reloads it.
It checks sample frames in order, all four user channels, a changed cell,
and an unset cell before deleting the loaded molecule and shutting down.
The temporary filesystem needs about 10 GB free. Set `TMPDIR` for the run
if a different filesystem has the required space. The diagnostic archive
contains logs and a summary.

### Diagnose a loaded scene

To log the actual failing scene, run in the **VMD Tk Console**.

1. Register the diagnostic commands.

   ```tcl
   source {/path/to/vmd_portable_save/diagnostics/scene.tcl}
   ```

2. Save the loaded scene with diagnostics.

   ```tcl
   portable_save_diagnostic {/path/to/outputdir}
   ```

   For a loading failure, use `portable_load_diagnostic {/path/to/inputdir}`.
   Both commands accept the same options as their ordinary counterparts.
   They print the log path before starting and flush operation markers to disk,
   so the log survives a VMD crash. Send that log back, even if VMD exits.
   It contains versions, molecule counts, operation names, and Tcl errors—not
   coordinates. These helpers identify operation boundaries, not individual frames.

### Diagnose ViewMaster switching after a save

Run each command from the repository root in the **system terminal**.
Pass the extracted configuration directory to the first command.

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/viewmaster-switching.tcl \
  -args configuration /path/to/figure_4

vmd -dispdev text -startup /dev/null -e diagnostics/viewmaster-switching.tcl \
  -args control native

vmd -dispdev text -startup /dev/null -e diagnostics/viewmaster-switching.tcl \
  -args control save
```

The configuration check rebuilds native ViewMaster 2.6 entries, restores them
before and after a temporary `portable_save -views all`, and compares their
frames and representations. The log reports molecule IDs, positional slot
counts, and writes to VMD and ViewMaster variables during the save. It uses
thumbnail placeholders in text mode. Look for `PASS: ViewMaster switching diagnostic`
at the end of each run.

Use a VMD build that accepts the configuration's representation settings for
the default strict check. Append `best-effort` to the configuration arguments
to log unsupported representations and check the settings that loaded. On
VMD 1.9.4a57, `figure_4` needed best-effort mode for its Licorice settings. All
four reconstructed ViewMaster views restored before and after the save, and
the save preserved the ViewMaster records.

The native control reproduced `expected integer but got ""` in ViewMaster 2.6.
A failed thumbnail capture left an incomplete view. When VMD added another
molecule, ViewMaster's update callback stopped at that entry and missed the
addition. Views created with both molecules then retained an extra slot when
the second molecule was deleted. Restoring such a view passes an empty molecule
ID to `molinfo` before ViewMaster can restore the representations. With the
portable adapter installed, both views restore after the deletion. The
adapter skips incomplete entries when updating molecule slots and preserves
each view's colors, note, and thumbnail.

Open ViewMaster and source `portable_save.tcl` before adding or deleting
molecules. If ViewMaster opens after the script is sourced, run
`portable_save -list` in the **VMD Tk Console** to install the adapter.

To recover the exported views, open a fresh VMD session and run these commands
in the **VMD Tk Console**. Pick the view ID from the list.

```tcl
source {/path/to/vmd_portable_save/portable_save.tcl}
portable_load {/path/to/figure_4}
portable_load -list
portable_load -view viewmaster:3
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


## Save performance benchmarks

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-save.tcl \
    -args /tmp/save-results /tmp 10000 1000 3
```

Arguments are a new results directory, an existing storage directory, atom count,
frame count, and measured repetitions. Each case receives one warm-up save.
The script compares displayed-frame and full-trajectory saves with zero channels,
nonzero values on 1% of atoms, and nonzero values on every atom. All four channels
are populated on those atoms, with values changing across frames. Save order
alternates between repetitions. Setup and round-trip verification are outside
measured times; validation during saving is off. It checks for selection leaks
and changes to the displayed frame after every save.

Results include raw milliseconds from `-timing on`, outer save elapsed time,
and configuration sizes in `timings.tsv`, plus VMD and platform details in
`environment.txt`. Temporary configurations are removed after each save.
Use a network directory as the second argument to compare storage locations.
These buffered-write timings do not measure durable storage throughput or
predict graphical VMD frame-update costs.

See the [local 10,000-atom, 1,000-frame results](benchmarks/save-local-10000-atoms-1000-frames.md)
for measured timings and limitations.

The [sparse-extraction follow-up](benchmarks/save-sparse-extraction-10000-atoms-1000-frames.md)
compares the optimized saver with that baseline using the same workload.

The [dense-encoding follow-up](benchmarks/save-dense-encoding-10000-atoms-1000-frames.md)
compares full-frame encoding changes with the sparse-extraction baseline. To
profile the encoder without file I/O, run from the repository root in the
**system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/profile-user-channels.tcl \
    -args 10000 30
```

The arguments are atom count and repetitions (defaults: 10,000 and 30).
The probes reuse extracted values and report microseconds per iteration;
setup is excluded and stage times must not be added together.


## Native user-channel query experiment

The [native-query report](benchmarks/native-user-channel-queries.md) tests
invalid-value detection and exact nonzero-field counts without changing the
saver. It includes NaN coverage limitations and separate timings for native
queries versus Tcl loops. Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/probe-native-user-channels.tcl \
    -args /tmp/native-channel-results 10000 100
```

Use a new results directory. The optional final arguments are atom count and
repetitions per timing batch. All query selections are reused and cleaned up,
including after an injected failure. No save or storage throughput is timed.


The [integrated native-check benchmark](benchmarks/save-native-checks-10000-atoms-1000-frames.md)
measures complete saves after adopting the queries in full-frame export. Valid
frames skip Tcl channel validation/counting, while native-invalid frames use
the general encoder for detailed errors. It records byte-for-byte checks,
range/stride round trips, partial query-allocation cleanup, and the full-save
speedup rather than extrapolating isolated query timings.


## Load performance benchmarks

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-load.tcl \
    -args /tmp/load-results /tmp 10000 1000 3
```

Arguments are a new results directory, an existing storage directory, atom count,
source frame count, and measured repetitions. The same synthetic fixtures as the
save benchmark are prepared before measurement. The source molecule is deleted;
each public `portable_load` runs into an empty workspace, with `-timing on`.
One warm-up per case precedes the measured repetitions, and case order reverses
between repetitions. File caches are not flushed. Fixture generation, loaded-data
verification, and deletion are outside the timers.

The script checks dimensions, displayed frame, coordinates, all four user
channels on populated and unpopulated atoms, periodic cells, and selection cleanup
after every load. Temporary configurations are removed after the run. Raw
`timings.tsv` reports elapsed milliseconds across preflight, native trajectory
reading, molecular metadata, user channels, periodic cells, appearance, total
load time, and an outer timer. Stage intervals do not overlap.

Use a network directory as the second argument for a storage comparison. Text-mode
results do not establish graphical frame-update overhead or cold-storage throughput.
The `load-timing` diagnostic separately checks boolean options, readable/structured
results, disabled timing, and cleanup after a forced failure.

See the [local load results](benchmarks/load-local-10000-atoms-1000-frames.md) for
the measured stage breakdown, raw data, and next optimization targets.


## Dense load-channel profile

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/profile-load-channels.tcl \
    -args /tmp/load-channel-profile /tmp 10000 1000 3
```

Arguments are a new results directory, an existing storage directory, atom count,
frame count, and repetitions. The profiler alternates ordinary complete loads
with loads using temporary diagnostic wrappers. It separates numeric validation,
binary reading/scanning, row construction, VMD assignment, and other channel work.
Nested validation time is subtracted from the inclusive read timer, so reported
components do not overlap. Each run starts with no molecules.

The loader source is unchanged. Original procedures are restored after each
profiled load, including on failure. A guard refuses profiling if the copied
row-assignment algorithm no longer matches production code. Loaded-data checks,
call counts, and an injected corrupt-value failure verify coverage and cleanup.
Fixture setup, wrapper installation/removal, verification, and molecule deletion
are outside the timers. Reads are cached and the run uses text-mode VMD.

See the [dense-channel breakdown](benchmarks/load-dense-channel-profile.md) and raw
measurements for the relative cost of validation, construction, and assignment.


The [bulk-validation follow-up](benchmarks/load-bulk-validation-10000-atoms-1000-frames.md)
compares complete loads and the detailed profile after adopting one error boundary
per decoded floating payload. It includes the version 2/version 3 corrupted-record
checks and raw measurements. The profiler measures both the general validator and
the bulk channel validator; its read wrapper forwards the internal validator argument.

## Architecture refactoring baseline

The [refactoring contracts](history/refactoring-contracts.md) record current command,
format, source-time, and session behavior and map those boundaries to tests.
They separate behavior to preserve from operational improvements deferred to later work.
The VMD-independent source check can be run from the repository root in the
**system terminal** with `tclsh tests/source-contracts.tcl`.

## VMD 2.1 material compatibility

Run `tclsh tests/material-contracts.tcl` from the repository root in the
**system terminal**. This VMD-independent check simulates the supplied VMD 2.1
thirteen-value layout (including the reported Opaque values and nonzero RGB/power),
the legacy nine-value layout, unknown layouts, exact emission setter arguments,
record serialization and validation, and older-VMD strict/best-effort failures.

For this change, all seven Tcl contract scripts, both Python runner tests, and
all 17 standard integration checks passed on the installed arm64 macOS VMD
1.9.4a57 (Tcl 8.6.12). Thirteen-value capture and restoration were verified with
simulated commands; an actual VMD 2.1 executable was not available and remains
unverified. The sibling VMD 2.0 distribution does not establish the 2.1 layout.

## Read-only trajectory source formats

The trajectory exporter selects DCD for XTC/TRR source metadata and reports the
conversion using the existing trajectory-format diagnostic. The focused
`export-trajectory` integration check simulates those source types, writes a
selected live frame with the real DCD writer, and reloads it to compare coordinates.
All seven Tcl contract scripts, both Python tests, and all 17 standard integration
checks passed on local VMD 1.9.4a57. The user's VMD 2.1.0 probe independently
confirmed that native XTC writing fails with an empty error and native DCD writing
succeeds; the updated full save still needs verification on that executable.

## Save and load timings

Run these timing commands in the **VMD Tk Console**. With `-result dict`,
both commands return millisecond values in the `timings` dictionary. Readable reports show timings rounded to tenths of a second.

**Save timings**

```tcl
portable_save results/figure_4 -all -timing on
```

Timings cover trajectory writing, user-channel processing, periodic-cell capture,
and the total save across all included molecules. With `-validate on`, they also
include reference-coordinate capture and the validation process. Validation times
are zero when validation is off. The readable report hides zero-duration stages
and shows **Save overhead**, the total minus the separately timed stages. These are elapsed times, including buffered
writes; they do not measure how long data takes to reach physical storage.

Save timing fields are `trajectory`, `userChannels`, `cells`,
`validationReference`, `validation`, and `total`. Save timings are omitted
from the scene directory.

**Load timings**

```tcl
portable_load input_path -timing on
```

Load timings cover preflight checks, trajectory reading, molecular metadata,
user-channel restoration, periodic cells, appearance, and total elapsed time.
Load timing fields are `preflight`,
`trajectory`, `metadata`, `userChannels`, `cells`, `appearance`, and `total`.
The operating-system cache can affect read timings, so they cannot establish
cold-storage throughput.

## Material compatibility

Material capture accepts VMD's nine- and thirteen-value settings layouts based
on the returned settings, without relying on the VMD version. The thirteen-value
layout also preserves emission RGB and emission power. Unknown layouts fail saving.
When loading on a VMD build without those properties, strict compatibility fails;
`-compatibility best-effort` reports each omitted property and continues restoring
the remaining material settings. Saved scenes with nine-property materials remain supported.

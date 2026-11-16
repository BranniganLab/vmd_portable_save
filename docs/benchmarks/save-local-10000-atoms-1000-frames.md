# Local save benchmark

Measured on 2026-11-15 using the tool at commit `38aab56`.

## Setup

- Apple M2 Max, 32 GB RAM; macOS/Darwin 23.5.0, arm64.
- VMD 1.9.4a57, Tcl 8.6.12, text mode; one Lines representation.
- Local APFS storage at `/tmp`, on the same volume as the working checkout. No network storage was mounted.
- Synthetic molecule: 10,000 atoms, 1,000 frames. Coordinates and periodic cells change across frames. The displayed frame is 500.
- Zero: untouched default user channels. Sparse: all four user channels populated on 100 atoms (1%). Dense: all four populated on all atoms. Nonzero values vary across frames.
- One warm-up per case, followed by three measured saves; full/displayed save order alternates between repeats.
- `-timing on`, `-validate off`. Molecule creation, channel assignment, output-size counting, and deletion are outside the timers.
- Each warm-up output was loaded to verify atom/frame counts, first-atom coordinates and user values, and cells at the first and last saved frames. Every save was checked for selection leaks and displayed-frame changes.

## Results

Times are medians of three runs. The range shows the minimum and maximum total save time. Sizes include the entire configuration directory.

| Channels | Frames saved | Total (ms) | Total range (ms) | Trajectory (ms) | User channels (ms) | Cells (ms) | Size (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 40.86 | 30.11–51.21 | 0.48 | 0.05 | 0.01 | 0.66 |
| Zero | 1,000 | 140.53 | 139.79–167.93 | 61.76 | 41.72 | 6.08 | 115.11 |
| Sparse | 1 | 80.36 | 65.46–84.03 | 0.56 | 16.84 | 0.01 | 0.66 |
| Sparse | 1,000 | 14299.16 | 14167.29–15478.39 | 58.49 | 14181.25 | 13.50 | 118.17 |
| Dense | 1 | 57.13 | 57.00–58.72 | 0.53 | 18.17 | 0.01 | 0.81 |
| Dense | 1,000 | 18975.09 | 18508.79–19335.72 | 58.64 | 18860.39 | 14.50 | 267.70 |

## Interpretation

On this workload, full saves with nonzero channels are dominated by user-channel processing. Sparse data takes nearly as much processing as dense data even though its channel file is much smaller. The current encoder still extracts and validates all atoms when any user value in a frame is nonzero.

The next candidate is to extract and encode only atoms selected by the native nonzero-channel query for sparse frames, retaining the current dense path when appropriate. This benchmark identifies the cost; it does not measure the benefit of that proposed change.

Trajectory writing and periodic-cell capture are small fractions of the nonzero full saves on this local setup. These results do not justify compression as the first local optimization. A network-storage run could change that conclusion.

## Limits and reproduction

These are buffered-write timings, not durable-storage throughput. Data may remain in the operating-system cache. The trajectory is synthetic and uses DCD; results do not establish performance for other atom counts, source formats, graphical frame updates, or real molecular representations. Channel patterns run in zero/sparse/dense order, so differences between short displayed-frame saves should not be overinterpreted.

Total time includes molecular metadata, scene capture, and other work outside the named stages. Validation times are zero because validation was disabled. Round-trip verification was performed separately. The outer save timer in the raw data includes option parsing and result formatting.

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-save.tcl \
    -args /tmp/save-results /tmp 10000 1000 3
```

Use a new results directory. Change the second argument to an available network directory for a storage comparison. No network comparison was performed here.

[Raw measurements](save-local-10000-atoms-1000-frames.tsv) contain all 18 measured saves, including configuration sizes, stage timings, and outer elapsed times. All timing values are milliseconds.

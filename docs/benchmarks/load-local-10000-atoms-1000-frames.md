# Local load benchmark

Measured on 2026-11-16 using base commit `6f893c5` plus optional load timing instrumentation committed alongside this report. The loader algorithms and validation behavior were not optimized.

## Method

- Apple M2 Max, 32 GB RAM; VMD 1.9.4a57, Tcl 8.6.12, Darwin 23.5.0 arm64, text mode.
- Local APFS storage at `/tmp`, on the same volume as the checkout. No network storage was mounted.
- Same fixture generators as the save benchmark: 10,000 atoms and 1,000 source frames, changing coordinates and periodic cells, one Lines representation, displayed source frame 500, DCD coordinates, no separate topology.
- Zero: default user channels. Sparse: all four channels on the first 100 atoms (1%). Dense: all four on every atom. Nonzero values change with frame.
- Both displayed-frame (one saved frame) and full-trajectory (1,000 saved frames) configurations are generated before the timers. The source molecule is then deleted.
- One warm-up per case followed by three measured loads. Each public `portable_load` starts with no molecules. Case order reverses between measured repetitions.
- `-timing on -result dict`; total is the internal load timer, while `wall` in the raw data includes the full public call. Cleanup and verification are outside the timers.
- Files were created shortly before loading and caches were not flushed. These are warm/cache-influenced loads, not cold disk throughput measurements.

## Results

Medians of three runs, in seconds. The total range is minimum to maximum. Stage medians are calculated independently, so they should not be added to reconstruct the median total.

| Channels | Frames loaded | Total (s) | Total range (s) | Preflight (s) | Trajectory (s) | Metadata (s) | User channels (s) | Cells (s) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 0.1053 | 0.0941–0.1086 | 0.0430 | 0.0006 | 0.0483 | 0.0000 | 0.0001 |
| Zero | 1,000 | 0.1349 | 0.1187–0.1464 | 0.0388 | 0.0305 | 0.0486 | 0.0002 | 0.0037 |
| Sparse | 1 | 0.1036 | 0.0851–0.1132 | 0.0418 | 0.0008 | 0.0486 | 0.0004 | 0.0000 |
| Sparse | 1,000 | 0.5155 | 0.4830–0.5499 | 0.0398 | 0.0267 | 0.0489 | 0.3754 | 0.0050 |
| Dense | 1 | 0.1145 | 0.0937–0.1275 | 0.0395 | 0.0008 | 0.0486 | 0.0102 | 0.0000 |
| Dense | 1,000 | 9.3937 | 9.1515–9.7991 | 0.0384 | 0.0274 | 0.0463 | 9.2549 | 0.0093 |

User-channel restoration accounts for approximately **98.5%** of full dense-load time in these runs. This stage includes binary reading/scanning, finite-value validation, constructing assignment lists, and VMD assignment. This benchmark does not yet distinguish those internal costs, so it does not establish validation alone as the bottleneck.

Native trajectory reading is small in these cached local runs. Dense channel restoration is the strongest next optimization target: profile validation versus list construction and assignment before changing it. Sparse restoration is also measurable, while one-frame loads are mostly preflight and molecular metadata.

Zero-channel molecules already skip channel file loading and assignment. Their tiny reported channel intervals include the empty branch and measurement overhead, not actual channel I/O. Appearance restoration is approximately 0.002 seconds per load and is included in total and the raw data.

## Timing boundaries

- `preflight`: directory inventory, molecular metadata validation, manifest/view checks, and visual capability checks.
- `trajectory`: VMD native trajectory reading and dimension checks.
- `metadata`: molecule creation/topology preparation, atom and bond assignment, and molecule reanalysis. Auxiliary frame restoration is excluded.
- `userChannels`: channel records, binary scanning, numeric/record validation, sparse grouping or dense row construction, and channel assignment.
- `cells`: cell reading/validation, selecting each frame, and restoring its six cell values.
- `appearance`: shared appearance and the selected view.
- `total`: the load operation, including small unclassified work and cleanup. Stage intervals do not overlap. Timings are in milliseconds in structured results and raw data.

## Verification

All 16 diagnostic checks passed, including boolean option handling, readable and structured timing output, default-off behavior, and selection/molecule cleanup after a forced load failure. Existing channel-format and compatibility tests still pass.

After every benchmark load, the harness checks atom/frame counts, selected frame, coordinates, all four user channels on populated and unpopulated atoms, all six cell values, and selection cleanup. It samples the first, middle, and last loaded frames. Restored molecules and temporary configurations are removed outside timing intervals. The shared save fixture helper also passed a save-benchmark smoke run after extraction into a common file.

## Reproduction and limitations

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-load.tcl \
    -args /tmp/load-results /tmp 10000 1000 3
```

Use a new results directory. The second argument selects the storage location. Source setup and saving fixtures are not part of the reported load times. Results do not establish cold-cache, network, graphical-update, other-format, or larger-system performance.

To measure a real configuration, run in the **VMD Tk Console**:

```tcl
portable_load inputdir -timing on
```

Add `-result dict` for a structured `timings` dictionary. Timings are opt-in and are not stored in configuration files.

[Raw measurements](load-local-10000-atoms-1000-frames.tsv) contain all 18 loads, elapsed milliseconds, sizes in bytes, and the outer timer.

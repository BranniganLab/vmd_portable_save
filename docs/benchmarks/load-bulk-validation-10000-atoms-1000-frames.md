# Bulk validation for loading user channels

Measured on 2026-11-16 using base commit `94bb0a2` plus the bulk-validation changes committed alongside this report.

## Change

Decoded floating user-channel payloads now receive one finite-value pass within a single error boundary. Binary decoding already guarantees numeric values, so redundant per-value string-type tests and per-value catches are avoided. Every value is checked before assignment, including the last field of the last frame.

The fixed-width and exact byte-read checks remain. Tags, counts, sparse indices, metadata, and periodic cells retain their general validator. Sparse ordering, bounds, and nonzero-entry checks are unchanged. The error code and molecule/frame/value diagnostic are preserved. Version 2 dense and version 3 dense/sparse payloads use the new validator. The file format, assignment algorithm, and save path are unchanged.

## Full-load benchmark

Same [local baseline workload](load-local-10000-atoms-1000-frames.md): Apple M2 Max, 32 GB RAM, VMD 1.9.4a57, Tcl 8.6.12, text mode, cached APFS reads at `/tmp`. One synthetic 10,000-atom molecule with 1,000 source frames; sparse means all four channels populated on 1% of atoms, dense means all atoms. Warm-up then three measured repetitions, reversing case order between repetitions. Each load starts with no molecules. Setup, verification, and deletion are outside the timers.

Medians in seconds. Before and after are sequential sessions rather than interleaved controlled trials.

| Channels | Frames loaded | Before total (s) | After total (s) | Before channels (s) | After channels (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 0.1053 | 0.0957 | 0.0000 | 0.0000 |
| Zero | 1,000 | 0.1349 | 0.1290 | 0.0002 | 0.0002 |
| Sparse | 1 | 0.1036 | 0.0793 | 0.0004 | 0.0004 |
| Sparse | 1,000 | 0.5155 | 0.5052 | 0.3754 | 0.3881 |
| Dense | 1 | 0.1145 | 0.0877 | 0.0102 | 0.0066 |
| Dense | 1,000 | 9.3937 | 6.3424 | 9.2549 | 6.2097 |

Full dense loads take **32.5% less time** (1.48× faster) in this benchmark. Zero and sparse totals remain near the baseline; short-load differences should not be interpreted as established optimization gains. Fixture sizes include the revised included loader source and therefore need not match the prior sizes byte-for-byte.

## Validation profile

The same detailed profiler alternates ordinary control loads with temporarily wrapped loads. Three repetitions, fresh molecules each time, cached reads. Validation includes both general tag checks and the new bulk payload check; the profiler was updated to measure both. Every profiled run still records 2,000 reads, 2,000 validation calls, and 1,000 assignments.

| Channel stage | Before (s) | After (s) |
| --- | ---: | ---: |
| Validation | 6.313 | 3.490 |
| Read/scan and read-helper overhead | 1.062 | 1.052 |
| Row construction | 0.758 | 0.593 |
| VMD assignment | 0.190 | 0.158 |
| Other channel work | 0.980 | 0.943 |
| Total channel restoration | 9.302 | 6.227 |

Validation falls from **6.31 to 3.49 seconds**, a 44.7% reduction. Independent stage medians may not sum exactly to the median total. Changes in unchanged stages include run variability and should not be attributed entirely to validation.

Current ordinary control loads have a 6.322-second median; profiled loads have a 6.342-second median. As in the [original profile](load-dense-channel-profile.md), this is an observational overhead comparison, not a calibrated correction.

## Correctness

All 17 diagnostics pass. New tests cover:

- Version 2 dense and version 3 dense/sparse records with subnormal and maximum finite float32 values.
- Positive/negative infinities and NaN payloads at the final value of the final frame, with execution guards proving the invalid frame never reaches assignment.
- Exact byte-length/record-width checks, truncated records, extra data, invalid sparse counts, out-of-range/duplicate indices, and zero-valued sparse entries.
- Existing molecule/selection/frame preservation and removal of partially loaded molecules on failure.

The detailed profiler also passes ordinary/profiled loaded-data checks, procedure restoration, and its injected corruption/error-cleanup check. It does not replace validation or alter assignment.

## Reproduction and limits

Run from the repository root in the **system terminal**:

```bash
python3 diagnostics/run-tests.py --test load-validation
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-load.tcl \
    -args /tmp/load-bulk-results /tmp 10000 1000 3
vmd -dispdev text -startup /dev/null -e diagnostics/profile-load-channels.tcl \
    -args /tmp/load-bulk-profile /tmp 10000 1000 3
```

Use new results directories. Source creation and saving are outside the load timers. These synthetic, cached local results do not establish network, cold-storage, graphical, or other-system-size performance. No network storage was available.

[Full-load raw data](load-bulk-validation-10000-atoms-1000-frames.tsv) and [profile raw data](load-bulk-validation-profile.tsv) use milliseconds. Control-only profile components remain `NA`.

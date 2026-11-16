# Dense load-channel restoration profile

Measured on 2026-11-16 against the unchanged production loader at `11dfbca`.

## Setup

Apple M2 Max, 32 GB RAM; VMD 1.9.4a57, Tcl 8.6.12, Darwin 23.5.0 arm64. Text mode, local APFS storage at `/tmp`, cached reads. The same synthetic 10,000-atom, 1,000-frame DCD fixture as the [load benchmark](load-local-10000-atoms-1000-frames.md), with every atom carrying all four user-channel values. Source setup and saving are outside the timers; the source molecule is deleted before loading.

One ordinary load warms the case. Three ordinary control loads and three profiled loads then alternate, reversing pair order in the middle repetition. Each load starts with no molecules and uses `-timing on`. Verification and deletion are outside the timers.

## Results

Times are medians of three profiled loads, in seconds. Percentages use the median user-channel restoration time.

| User-channel operation | Time (s) | Share of channel restoration |
| --- | ---: | ---: |
| Numeric and finite-value validation | 6.313 | 67.9% |
| Binary reading/scanning and read-helper overhead | 1.062 | 11.4% |
| Constructing per-atom assignment lists | 0.758 | 8.1% |
| VMD assignment | 0.190 | 2.0% |
| Other channel work and temporary-object cleanup | 0.980 | 10.5% |
| **Total user-channel restoration** | **9.302** | **100%** |

Complete ordinary loads: **9.359 s** median. Complete profiled loads: **9.429 s** median, 0.75% higher in this small sample. This observed difference includes run variability and is not a calibrated estimate of wrapper overhead. Ordinary controls remain close to the prior 9.39-second load benchmark.

Finite-value validation is the largest target. Assignment itself is only about 2% of channel time here; replacing the VMD setter is not the first priority. The next experiment should apply bulk finite-value validation to decoded channel values while preserving checks before assignment, then rerun output/error tests and complete-load benchmarks.

## What was measured

- Numeric validation wraps the original `require_finite_numbers` procedure and measures only calls whose subject is a user-channel record. Production validation is retained.
- Binary reading/scanning wraps the original `read_binary`. Its inclusive timer contains validation; the reported read/scan category subtracts that nested validation time. It also includes the read-helper and diagnostic-call overhead outside validation.
- Row construction runs the same `foreach`/`list`/`lappend` algorithm as production, with timers around construction and the VMD setter separately. A guard rejects profiling if the production body has changed, avoiding silently stale copied instrumentation.
- Assignment includes the VMD call and allocation of previously unset user fields on newly loaded frames.
- Other channel work is the enclosing channel interval minus the disjoint measured components. It includes record routing, temporary-object destruction, procedure overhead, and profiling bookkeeping. It is a residual, not a separately measured cleanup-only timer.

Every profiled load recorded exactly 2,000 binary reads and 2,000 validation calls (tag and dense payload per frame), plus 1,000 assignments. This verifies that the profile covers every dense frame. Component sums match the enclosing channel interval for each run.

The aliases are installed only for the profiled loads and original commands are restored before verification. Control loads use the original commands. Production loader source was not changed.

## Correctness and failure checks

Full-size and small smoke runs pass. After each load, checks cover dimensions, displayed frame, first/last atom coordinates and all four channels, and all six periodic-cell values at the first, middle, and last frames. Selections are released and loaded molecules deleted. Original procedure bodies are compared exactly after removing the diagnostic wrappers.

A separate failure check injects an infinity into the first dense payload. The profiled loader still returns the original nonfinite-value DATA error and removes newly created molecules and selections. The binary file and original commands are restored afterward. Temporary configurations are deleted at the end.

## Reproduction and limits

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/profile-load-channels.tcl \
    -args /tmp/load-channel-profile /tmp 10000 1000 3
```

Use a new results directory. Setup, alias installation/removal, verification, file corruption/repair, and molecule deletion are not timed. Results do not establish graphical, network, cold-cache, or other-system-size performance. The loader is unchanged; these results identify an optimization target rather than claim a speedup.

[Raw measurements](load-dense-channel-profile.tsv) contain all six measured loads in milliseconds, with call counts. Control-only component fields are marked `NA`.

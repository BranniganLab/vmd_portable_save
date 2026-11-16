# Dense user-channel encoding benchmark

Measured on 2026-11-15. The optimized run used base commit `b680da9` plus the dense-encoding changes committed alongside this report.

## Method

Same workload and harness as the [sparse-extraction benchmark](save-sparse-extraction-10000-atoms-1000-frames.md): Apple M2 Max, 32 GB RAM, VMD 1.9.4a57, Tcl 8.6.12, local APFS storage, text mode. One synthetic 10,000-atom molecule with 1,000 frames and one Lines representation. Displayed frame 500; sparse channels on 1% of atoms, dense channels on every atom.

One warm-up per case and three measured saves; displayed/full ordering alternates per repeat. `-timing on`, validation during saving off. Setup, output-size counting, round-trip checks, and deletion occur outside the timers. Every save checks selection cleanup and displayed-frame restoration. No network comparison was available.

## Full-save results

Medians of three runs, in seconds. Before and after are sequential sessions, not interleaved controlled trials.

| Channels | Frames saved | Before (s) | After (s) | Before channel processing (s) | After channel processing (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 0.0387 | 0.0416 | 0.0001 | 0.0001 |
| Zero | 1,000 | 0.1700 | 0.1640 | 0.0645 | 0.0686 |
| Sparse | 1 | 0.0388 | 0.0461 | 0.0003 | 0.0005 |
| Sparse | 1,000 | 0.4610 | 0.4526 | 0.3403 | 0.3425 |
| Dense | 1 | 0.0526 | 0.0499 | 0.0176 | 0.0107 |
| Dense | 1,000 | 19.3592 | 10.3872 | 19.2386 | 10.2740 |

Dense full saves are **1.86× faster**, a **46.3% reduction** in median save time. Sparse full saves remain near 0.45 seconds. Zero and sparse extraction paths are unchanged; small timing differences in those cases should not be attributed to this optimization. All configuration sizes match the prior run.

## Isolated encoder profile

Each probe uses one extracted, reused 10,000-atom dense frame and reports mean milliseconds over 30 iterations. These probes isolate operations, reuse Tcl values, and do not include file I/O or teardown of fresh per-frame lists. Their times are not additive and do not predict full-save speedup directly.

| Probe | Before (ms) | After (ms) |
| --- | ---: | ---: |
| VMD value extraction | 1.934 | 1.771 |
| Original per-row validation probe | 8.531 | 8.422 |
| Bulk flattening probe | 0.181 | 0.180 |
| Bulk validation probe | 6.345 | 3.637 |
| Binary packing probe | 0.372 | 0.356 |
| Complete encoder | 14.961 | 5.752 |

The original per-row probe is unchanged reference code. Before bulk validation uses the general validator once per flat frame; after uses the new finite-value validator with a single error boundary. The complete encoder includes its own validation, sparse/dense decision, and binary packing, but excludes extraction.

## Changes and verification

- Check every row width, then flatten once and validate every value before deciding the record type.
- Use one error boundary for numeric/finite validation rather than per-value catches and per-atom validator calls.
- Count nonzero fields only until dense storage is inevitable; do not allocate partial sparse lists for dense frames.
- Allocate sparse indices and values only for a frame confirmed to be sparse. Preserve the exact zero/sparse/dense record decision.

The format and loader are unchanged. All 15 diagnostic checks pass. Independent expected binary records cover the sparse/dense boundary and high-occupancy sparse values. Tests reject invalid values after the dense cutoff, malformed row widths, infinities, and NaN, and preserve tiny and signed values. Existing tests cover range/stride round trips and selection cleanup.

## Reproduction and limits

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-save.tcl \
    -args /tmp/save-dense-results /tmp 10000 1000 3
vmd -dispdev text -startup /dev/null -e diagnostics/profile-user-channels.tcl \
    -args 10000 30
```

`PORTABLE_PROFILE_TOOL` may point the profiler to an older copy of `portable_save.tcl`, with its corresponding `load.tcl` alongside it. The before profile used the unmodified tool at `b680da9`.

As in prior runs, these are buffered writes on synthetic data, not durable storage throughput. Results do not establish graphical performance, network performance, or scaling to other system sizes. No speedup from validation being disabled is claimed: validation was also disabled in the baseline.

[Full raw timings](save-dense-encoding-10000-atoms-1000-frames.tsv) contain all 18 saves in milliseconds. [Isolated profile data](dense-encoder-profile.tsv) uses microseconds.

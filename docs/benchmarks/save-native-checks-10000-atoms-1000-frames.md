# Integrated native user-channel checks benchmark

Measured on 2026-11-16. The integrated run used base commit `6a9a183` plus the saver changes committed alongside this report.

## Integration

The saver now allocates an invalid-value selection and four per-channel counters only when a nonzero frame first needs full-frame processing. It reuses them across frames. Zero and small-subset frames keep their existing paths.

The invalid predicate checks all four channels before bounded nonzero counting can select dense encoding. If invalid data is found, the generic Tcl encoder provides its existing detailed error. Valid native-checked frames do not repeat Tcl validation or counting. High-occupancy sparse frames use original atom indices and omit individual zero fields; populated-atom count is not mistaken for populated-field count.

All selections are released in `finally`, including after partial allocation failure. The generic Tcl encoder and default validation in the sparse helper remain available to other callers. The format, encoding decisions, and loader are unchanged.

## Method

Same harness and workload as the [previous full-save benchmark](save-dense-encoding-10000-atoms-1000-frames.md): Apple M2 Max, 32 GB RAM, VMD 1.9.4a57, Tcl 8.6.12, local APFS storage at `/tmp`, text mode. One synthetic 10,000-atom molecule with 1,000 frames, changing coordinates and periodic cells, one Lines representation, and displayed frame 500. Sparse values occupy all four channels on 1% of atoms; dense values occupy every channel.

One warm-up and three measured saves per case. Displayed/full ordering alternates. `-timing on`, save validation off. Setup, size counting, round-trip verification, and deletion are outside the save timers. Before and after runs are sequential sessions, not interleaved trials. No network storage was mounted.

## Results

Medians of three runs in seconds. Sizes match the prior benchmark in every measured case.

| Channels | Frames saved | Before (s) | After (s) | Before channel processing (s) | After channel processing (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 0.0416 | 0.0442 | 0.0001 | 0.0000 |
| Zero | 1,000 | 0.1640 | 0.1579 | 0.0686 | 0.0510 |
| Sparse | 1 | 0.0461 | 0.0408 | 0.0005 | 0.0006 |
| Sparse | 1,000 | 0.4526 | 0.4469 | 0.3425 | 0.3272 |
| Dense | 1 | 0.0499 | 0.0479 | 0.0107 | 0.0050 |
| Dense | 1,000 | 10.3872 | 4.8793 | 10.2740 | 4.7775 |

Complete dense saves are **2.13× faster**, a **53.0% reduction** in median total save time. This is the end-to-end benefit measured by the save harness, rather than the approximately 42× speedup from the [isolated validation/counting experiment](native-user-channel-queries.md).

Extraction, list construction, binary packing, and cleanup still cost time. Zero and small-subset paths are unchanged; their timing differences and short displayed-frame differences should not be interpreted as gains or regressions established by this small sample.

## Verification

- All 15 diagnostic checks pass.
- Native full-frame records match the generic encoder byte-for-byte, including high-occupancy sparse frames, dense frames, tiny/subnormal values, maximum finite float32, and signed zero.
- Full/range/stride save-load checks preserve dimensions and user values.
- Execution guards verify that valid native-checked frames invoke neither full-frame nor per-row Tcl channel validation.
- Infinity in a later channel is rejected with the existing DATA error, molecule/frame details, and offending value even when earlier channels already require dense encoding.
- Success, invalid-data failure, and partial query-allocation failure release selections and restore the original displayed frame. Failed saves do not publish a configuration.
- The benchmark separately loads each warm-up configuration and checks dimensions, representative user values, coordinates, cells, and per-save cleanup.

The tested build rejects NaN in Tcl assignments to user fields. The earlier experiment tested stored NaN through a PDB beta field using the same comparison engine; this remains a coverage limitation, not a direct NaN-in-user-channel fixture. No claim is made about every VMD build or compiler configuration.

## Reproduction and limits

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/benchmark-save.tcl \
    -args /tmp/save-native-results /tmp 10000 1000 3
```

Use a new results directory. These are synthetic, buffered-write timings, not durable-storage or network throughput. They do not measure graphical frame-update work or establish scaling to other system sizes and trajectory formats. Validation was disabled in both timed baseline and integrated runs; error and round-trip verification were performed separately.

[Raw timings](save-native-checks-10000-atoms-1000-frames.tsv) contain all 18 saves with sizes in bytes and timing values in milliseconds.

# Native user-channel query experiment

Measured on 2026-11-16 against the unmodified saver at `a87ea72`. This experiment adds no production optimization.

## Candidates

VMD supports [numeric comparisons on atom properties](https://www.ks.uiuc.edu/Research/vmd/current/ug/node95.html). The experiment tests actual behavior of those comparisons, rather than relying on the documentation to guarantee IEEE edge cases.

Two native invalid-value selections were tested across all four user channels:

- Subtraction: `not ((user - user) == 0 and (user2 - user2) == 0 and (user3 - user3) == 0 and (user4 - user4) == 0)`.
- Bounds: require each field to be within the inclusive float32 finite range, then negate the whole expression. Maximum magnitude: `3.4028234663852886e38`.

For counts, four selections use `user != 0`, `user2 != 0`, `user3 != 0`, and `user4 != 0`. Their counts are added to count fields, not atoms. The record-decision prototype validates all fields first, then stops counting once dense storage is inevitable. The current zero/sparse/dense size rule is retained.

## Correctness

- Both invalid predicates matched Tcl finite-value validation for all four channels, using both zero signs, positive/negative tiny values and float32 subnormals, both largest finite float32 values, and positive/negative infinity.
- Counts and record decisions matched the Tcl reference. Frame changes updated the reusable selections correctly.
- A fully populated single channel has 10,000 nonzero fields and remains sparse. Two full channels have 20,000 fields and require dense encoding for 10,000 atoms. These checks prevent confusing populated atoms with populated fields.
- Invalid user values were rejected by the decision prototype before early termination of counting.
- Normal completion and an intentionally raised exception both released every selection. Test molecules and temporary fixtures were removed.

**NaN limitation:** this build rejects NaN in every user-channel Tcl setter, including a NaN constructed from its float32 bit pattern. To test stored NaN rather than just an assumed arithmetic identity, a PDB fixture loads beta values `0`, `NaN`, `Inf`, and `-Inf` directly into native memory. Both predicates identify precisely the three invalid atoms, and `beta != 0` counts all three. This establishes the comparison engine behavior for that native float property on this build; it is not a direct NaN-in-user-channel end-to-end test. No production validation was removed.

## Measurements

Apple M2 Max, 32 GB RAM, VMD 1.9.4a57, Tcl 8.6.12, Darwin 23.5.0 arm64, text mode. One 10,000-atom frame. Each cell is the median of three timing batches; each batch reports the mean of 100 repetitions. Probe order is reversed in the middle batch. Setup, extraction, packing, file I/O, and cleanup are outside these measurements.

### Validation and counting for dense values

| Operation | Tcl (ms/frame) | Native subtraction (ms/frame) | Native bounds (ms/frame) |
| --- | ---: | ---: | ---: |
| Finite-value validation | 3.5508 | 0.0838 | 0.0938 |
| Validation plus bounded count and record decision | 4.7367 | 0.1137 | 0.1240 |

Exact nonzero-field counting, without validation: Tcl **1.3671 ms**, native four-selection sum **0.0603 ms**.

### Combined validation and record decision across patterns

| Pattern | Actual nonzero fields | Record | Tcl full-frame probe (ms) | Native subtraction (ms) | Native bounds (ms) |
| --- | ---: | --- | ---: | ---: | ---: |
| zero | 0 | zero | 4.3548 | 0.1438 | 0.1502 |
| sparse | 400 | sparse | 4.4394 | 0.1519 | 0.1593 |
| dense | 40,000 | dense | 4.7367 | 0.1137 | 0.1240 |
| oneChannel | 10,000 | sparse | 4.6581 | 0.1404 | 0.1504 |
| halfFilled | 20,000 | dense | 5.2971 | 0.1150 | 0.1261 |

The dense native combined probe is **41.7× faster** than the equivalent Tcl loops here. This is not a whole-save speedup. Extraction, row construction, binary packing, and storage still have costs. The Tcl columns for zero and sparse patterns deliberately exercise the generic full-frame algorithm; the production saver already uses faster zero/subset paths for those cases, so these rows are not measurements of production zero/sparse saves.

## Next step

The results justify an integration experiment confined to the dense/full-frame path. It should allocate reusable predicates and counters with `finally` cleanup, validate the complete frame before any early dense decision, retain the existing invalid-value error details, and keep the generic encoder for direct callers. The NaN coverage limitation should remain explicit until a direct user-channel fixture or another supported VMD build closes it.

An integrated version still needs byte-for-byte output checks, range/stride and error-cleanup tests, and the full save benchmark. This commit intentionally leaves the saver unchanged.

## Reproduction

Run from the repository root in the **system terminal**:

```bash
vmd -dispdev text -startup /dev/null -e diagnostics/probe-native-user-channels.tcl \
    -args /tmp/native-channel-results 10000 100
```

The first argument must name a new results directory. Atom count and repetitions default to 10,000 and 100 when omitted. Selections are created once and reused. Results are specific to the tested VMD build and are not a claim about all compiler options or platforms.

[Raw timings](native-user-channel-queries.tsv) use microseconds. [Correctness evidence](native-user-channel-correctness.tsv) records edge values, NaN setter rejections, frame updates, the native beta fixture, and forced-error cleanup.

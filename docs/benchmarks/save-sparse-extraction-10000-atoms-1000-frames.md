# Sparse user-channel extraction benchmark

Measured on 2026-11-15. The optimized run used base commit `aaab2e7` plus the sparse-extraction changes committed alongside this report.

## Method

Same harness and workload as the [baseline](save-local-10000-atoms-1000-frames.md): Apple M2 Max, 32 GB RAM, VMD 1.9.4a57, Tcl 8.6.12, local APFS storage at `/tmp`, text mode. The synthetic molecule has 10,000 atoms, 1,000 frames, one Lines representation, and changing coordinates and periodic cells. Sparse means all four channels populated on 100 atoms (1%); dense means all atoms. Displayed-frame saves use frame 500.

Each case has one warm-up and three measured repeats, with displayed/full ordering alternated per repeat. Validation during timed saves is off. The harness checks round trips outside the timers and checks selection cleanup and displayed-frame restoration after every save. No network storage was mounted.

## Results

All times below are medians in seconds. Baseline and optimized runs were sequential benchmark sessions, not interleaved controlled trials.

| Channels | Frames saved | Before (s) | After (s) | Before channel processing (s) | After channel processing (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Zero | 1 | 0.0409 | 0.0387 | 0.0001 | 0.0001 |
| Zero | 1,000 | 0.1405 | 0.1700 | 0.0417 | 0.0645 |
| Sparse | 1 | 0.0804 | 0.0388 | 0.0168 | 0.0003 |
| Sparse | 1,000 | 14.2992 | 0.4610 | 14.1812 | 0.3403 |
| Dense | 1 | 0.0571 | 0.0526 | 0.0182 | 0.0176 |
| Dense | 1,000 | 18.9751 | 19.3592 | 18.8604 | 19.2386 |

The sparse full save is **31.0× faster**. User-channel processing now reads only the selected atoms instead of constructing Tcl records for all 10,000 atoms in each frame.

Dense full saves remain about 19 seconds; the optimized-run median is 2.0% higher. The dense encoder path is unchanged. With three repeats and sequential sessions, this small difference does not establish a performance regression or equivalence; raw run ranges are available below. Short displayed-frame and zero-case differences should likewise not be interpreted as optimization gains.

Configuration sizes match the baseline for every measured case. Dedicated tests compare sparse records byte-for-byte with the full-frame encoder and cover channel positions, noncontiguous atoms, tiny values, signed zero, threshold boundaries, range/stride export, infinity rejection, and selection/frame cleanup. All 15 diagnostic checks passed.

## Implementation and limits

Frames with at most 25% nonzero atoms use subset extraction only when even four nonzero values per selected atom guarantee a sparse record smaller than a dense one and the indices fit uint32. Other frames use the original full-frame encoder. This conservative cutoff has not been tuned across all occupancy fractions.

The file format and loader are unchanged. Zero frames still skip value extraction. Both selections are reused and deleted in `finally`.

These synthetic, buffered-write timings do not predict durable storage throughput, network storage, larger molecules, other trajectory formats, or graphical frame-update work. See the baseline report for the reproduction command and additional limitations.

[Optimized raw measurements](save-sparse-extraction-10000-atoms-1000-frames.tsv) include all 18 saves, sizes in bytes, and timings in milliseconds.

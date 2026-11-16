# User-channel encoding in configuration format version 3

The molecule manifest declares either `channelsEncoding zero` or
`channelsEncoding framed-v1`. A `zero` molecule has no channel file.
A `framed-v1` molecule has a `channels.bin` file with exactly one record per
frame in trajectory order. A molecule with no frames uses `zero`.
Version 3 uses the same directory layout as version 2 except for the
molecule channel fields and the optional channel file. Periodic-cell records
are independent of the channel encoding.

Each frame record starts with a one-byte tag. The remaining fields use
little-endian byte order.

| Tag | Encoding | Payload |
| --- | --- | --- |
| 0 | Zero | None |
| 1 | Sparse | A uint32 count, that many uint32 indices, then that many float32 values in matching order |
| 2 | Dense | Four float32 values per atom in atom order |

An index is `4 * atomIndex + channelIndex`, with both indices zero-based.
Channel order is `user user2 user3 user4`. Sparse indices are strictly
increasing and within the frame. Sparse values are finite and nonzero.
The encoder uses sparse records only when the indices fit in uint32 and the
payload is strictly smaller than the dense payload. With `N` atoms and `K`
nonzero values, that means `4 + 8*K < 16*N`. Ties use dense records.
An all-zero frame uses tag 0 regardless of size. Both signs of zero are
treated as zero.

The saver writes each record as the frame is read and removes the staged
channel file if every record is zero. The loader skips assignment for zero records and
uses a single bulk assignment for each sparse or dense record. It applies
periodic cells independently, including for molecules with omitted channels.
The loader also accepts the [version 2 dense layout](configuration-format-v2.md).


## Load-time validation

Both version 2 dense values and version 3 sparse/dense floating payloads are
validated after binary decoding and before assignment. Decoding guarantees numeric
values; one error boundary per payload checks every value for NaN and infinity.
Record width and byte-length checks remain in place. Tags, counts, sparse indices,
metadata, and periodic cells keep their existing validators; sparse ordering,
bounds, and nonzero-entry checks are unchanged. Invalid payloads retain DATA
errors with molecule/frame context and the offending value.

## Save-time extraction

The saver updates a native VMD selection of atoms whose four user channels are
not all zero. Empty selections use the zero record without extracting values
into Tcl. If at most 25% of atoms are selected, the indices fit uint32, and even
four nonzero fields per selected atom would produce a smaller sparse record,
it extracts only `{index user user2 user3 user4}` for those atoms. Each original
atom index supplies the `4 * atomIndex + channelIndex` record index; individual
zero fields are omitted. Every extracted value still receives finite-number
validation.

Other nonzero frames use reusable native queries to validate all four fields and
count individual nonzero fields. A predicate checks that each value subtracted
from itself equals zero; nonfinite values fail this check. Validation runs before
counting, so an invalid value in a later channel cannot be hidden by an early
dense decision. Four per-channel nonzero selections count fields rather than
atoms. Counting stops once dense storage is inevitable.

Valid dense frames are extracted, flattened, and packed without Tcl validation
or counting loops. Valid sparse frames use their original atom indices and omit
individual zero fields, without repeating finite-value validation in Tcl. The
25% extraction cutoff remains a conservative processing choice, not a format
constraint. The format's zero/sparse/dense choice is unchanged.

The validation/counter queries are allocated only when a frame first needs the
full-frame path, reused thereafter, and released with the other selections in
`finally`, including after partial query allocation or export failure. Zero and
small-subset frames retain their existing paths.

If a native query detects invalid data, the general Tcl encoder supplies the
existing detailed error. It is not run again for valid native-checked frames.
The general encoder remains available for direct callers: it checks row widths,
flattens once, validates the complete list in one error boundary, and counts only
until dense encoding is inevitable. It allocates sparse lists only for records
that remain sparse. The sparse helper also retains validation by default; its
internal validated mode is used only after the whole live frame passes the
native predicate.

The [native-query experiment](benchmarks/native-user-channel-queries.md) documents
edge-value tests and the stored-NaN coverage limitation on the tested build.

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


## Save-time extraction

The saver updates a native VMD selection of atoms whose four user channels are
not all zero. Empty selections use the zero record without extracting values
into Tcl. If at most 25% of atoms are selected, the indices fit uint32, and even
four nonzero fields per selected atom would produce a smaller sparse record,
it extracts only `{index user user2 user3 user4}` for those atoms. Each original
atom index supplies the `4 * atomIndex + channelIndex` record index; individual
zero fields are omitted. Every extracted value still receives finite-number
validation.

Other frames use the full-frame encoder, which can choose sparse or dense
records based on the actual number of nonzero fields. The 25% extraction cutoff
is a conservative processing choice, not a format constraint. Both paths write
the same records for the same values. The native selection is reused across
frames and deleted during cleanup, including on export failure.


For the full-frame path, row widths are checked before a single flattening
operation. Finite-number validation runs over the complete flat list in one
error boundary. Nonzero counting stops once a sparse record cannot beat dense
storage; sparse index/value lists are allocated only when the frame remains
sparse. All values are validated before that early decision, including values
after the sparse-size cutoff. The format's zero/sparse/dense choice is unchanged.

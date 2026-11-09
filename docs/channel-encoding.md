# User-channel encoding for a future configuration format

The molecule manifest will declare either `channelsEncoding zero` or
`channelsEncoding framed-v1`. A `zero` molecule has no channel file.
A `framed-v1` molecule has a `channels.bin` file with exactly one record per
frame in trajectory order. A molecule with no frames uses `zero`.
The configuration version will distinguish this layout from the version 2
dense layout. Periodic-cell records are independent of the channel encoding.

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

The internal molecule exporter can stage this encoding. It writes each
record as the frame is read and removes the staged channel file if every
record is zero. The internal loader skips assignment for zero records and
uses a single bulk assignment for each sparse or dense record. It applies
periodic cells independently, including for molecules with omitted channels.
The public commands use the version 2 layout pending manifest integration.

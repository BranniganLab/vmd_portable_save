# Full configuration format version 2

A full configuration stores the current VMD frames in a native trajectory file
per molecule. The trajectory preserves live coordinate edits and frame order
within the writer's precision. User channels and periodic cells are stored
separately so they do not depend on trajectory format support.

## Format selection and validation

The saver uses VMD's loaded-file types. A trajectory format takes precedence
over structure inputs such as PSF and PDB. For coordinate-only input, the
saver uses the coordinate format. Missing or mixed source trajectory formats
select DCD and produce a diagnostic. A writer error or a readback mismatch
fails the save.

With the save option `-validate on`, a separate
text-mode process using the current VMD executable checks the atom count, frame count, and coordinates in atom and
frame order. The comparison uses format-dependent coordinate tolerances. The
staging filesystem also holds a temporary reference of 12 bytes per atom per
frame, removed when validation ends. A failed save preserves any existing
destination.

## Directory layout

```text
load.tcl
manifest.tcldata
shared.tcldata
views/
  v0.tcldata
molecules/
  m0/
    atoms.tcldata
    bonds.tcldata
    channels.bin
    cells.bin
    trajectory.dcd
    structure.psf
```

The manifest declares `owner portable-vmd-snapshot` and `version 2`, the ordered
view catalog, shared settings, and diagnostics. Each molecule record contains
its name, atom count, frame count, and relative file paths. The `trajectory`
dictionary contains the VMD format, filename, and fallback explanation. An
optional `topology` dictionary refers to `structure.psf`, `structure.parm7`, or
`structure.tpr`. Molecules with zero frames have empty auxiliary files and an
empty trajectory filename. The `molecules` directory is omitted when no
molecules are included.

The UTF-8 `.tcldata` files are Tcl data records. Atom records are in atom order.
Each bond row lists neighbor index, order, and type for the corresponding atom.
View records use configuration molecule IDs and store frame references,
representations, transforms, and appearance. The included `load.tcl` reads
the full configuration from its own directory.

## Binary records

Both auxiliary files use little-endian IEEE 754 values in frame order.

| File | Layout per frame | Total bytes |
| --- | --- | --- |
| `channels.bin` | Four float32 values per atom, interleaved as `user user2 user3 user4` in atom order | `16 × atomCount × frameCount` |
| `cells.bin` | Six float64 values as `a b c alpha beta gamma`, including VMD's unset-cell values | `48 × frameCount` |

The loader checks file sizes and rejects non-finite values. It loads native
trajectory frames through VMD, then applies the auxiliary data frame by
frame. Molecules created by a failed load are removed.

## Version compatibility

`portable_load` accepts configuration format version 2 and
[version 3](channel-encoding.md).
`portable_save -overwrite on` requires the exact file inventory for version 2 or 3 when
replacing an existing full configuration.

Material dictionaries retain the nine scalar properties `ambient`, `specular`,
`diffuse`, `shininess`, `mirror`, `opacity`, `outline`, `outlinewidth`, and
`transmode`. VMD thirteen-value settings additionally produce `emission` (three
finite RGB values) and `emissionpower` (one finite scalar). Both fields are
optional for existing configurations. Loading expands RGB into three arguments
to `material change emission`; unsupported properties follow the selected
strict or best-effort compatibility policy, with individual omission diagnostics.

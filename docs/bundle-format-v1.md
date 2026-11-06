# Portable snapshot v1

## Tcl commands

- `portable_save directory ?-views current|all|idList? ?-overwrite 0|1? ?-psf moleculeMap? ?-topology moleculeMap?`
  defaults to `current` and `0`. Explicit lists must be nonempty and contain
  only saved IDs. Deduplicate in request order. For `all`, put `current` first,
  followed by saved views in catalog order. Reject repeated and unknown options.
  The first selected view is the initial loaded view.
- `-psf moleculeMap` opts included molecules into PSF-backed load.
  The Tcl dictionary maps live VMD molecule IDs to either `auto` or an
  absolute PSF path. An empty map is the default. Reject entries for
  molecules outside the resolved export set.
- `-topology moleculeMap` uses the same live-ID dictionary syntax and accepts
  PSF, AMBER `.prmtop`/`.parm7`, and GROMACS `.tpr`. Use `auto` to select a
  readable topology reported by VMD or provide an absolute path. An ID may
  appear in only one topology option.
- `portable_save -list` displays IDs and notes. With `-result dict`, it returns an ordered Tcl list of dictionaries with keys
  `id` and `note`. The first entry is `{id current note {}}`. With no available
  ViewMaster catalog, return that entry alone. If an initialized catalog uses an
  unsupported schema, report the adapter error.
- Successful save returns a readable confirmation with any diagnostic messages.
  Use `-result dict` to return a dictionary with `directory` (normalized absolute
  destination), `views` (ordered IDs), and `diagnostics` (ordered list).
- Sourcing `portable_save.tcl` registers both public commands.
  `portable_load directory ?-view id? ?-compatibility strict|best-effort?`
  loads a snapshot. It opens the initial view unless `-view` specifies another
  ID. Compatibility defaults to `strict`.
- `portable_load directory -list` validates and lists a snapshot's catalog
  without creating molecules. `portable_load -list` lists the active catalog.
  Both return the same ordered ID-and-note schema as `portable_save -list`.
  Both load listing forms display IDs and notes by default and accept `-result dict` for structured output. Listing accepts only the result option.
- `portable_load -view id` switches the active snapshot's view using its
  existing molecules and load policy. A directory is required to specify
  `-compatibility`. Only a successful load replaces the active catalog.
- Successful `portable_load` calls and view switches return readable confirmations.
  Use `-result dict` for structured results containing `directory`, `views` (ordered IDs),
  `view` (displayed ID), `molecules` (bundle ID to VMD molid dictionary),
  and `diagnostics`. Missing values, repeated options, unknown options and
  unknown views raise argument errors.
- Sourcing a snapshot's self-contained `load.tcl` remains supported and
  immediately loads it, registering `portable_load`. This entrypoint reads
  `portable_load_policy` from the sourcing scope, defaulting to `strict`.
  The sourced script returns a readable confirmation. Set `portable_load_result` to `dict` in the sourcing scope for structured output. The caller owns both variables. Existing `portable_view list/show` and
  `portable_save_views` calls remain available for compatibility.

- Every diagnostic has `code`, `subject`, `action`, and `message`. Actions are
  `warn`, `omit`, or `substitute`. Emit the occupied-workspace warning before
  adding molecules and include it in the load result. Errors are Tcl errors
  with error-code prefix `PORTABLE_SNAPSHOT`, followed by one of `ARGUMENT`,
  `CANCELLED`, `MAPPING`, `CAPABILITY`, `DATA`, `DESTINATION`, or `IO`.
  Error text identifies the affected option, ID, capability, file, or operation.
  Unknown IDs report available IDs. Only a successful load replaces the
  active catalog.

## Files and validation

Use UTF-8 Tcl list/dictionary data with LF line endings. Read records as data
with list/dictionary operations. Only the supplied load program is sourced.
A bundle should be treated as executable Tcl when sourcing its entrypoint.

| File | Record |
| --- | --- |
| `manifest.tcldata` | Dict with `owner portable-vmd-snapshot`, `version 1`, `initialView`, `molecules`, `views`, `shared`, and `diagnostics` |
| `load.tcl` | Self-contained VMD Tcl entrypoint |
| `shared.tcldata` | Dict with `materials` (material name to property dict) `display` (setting to value dict), and `selectionMacros` (macro name to selection expression) |
| `molecules/mN/atoms.tcldata` | Dict with `fields` and `rows`, one row per atom in index order |
| `molecules/mN/bonds.tcldata` | List of per-atom adjacency lists of triples `{neighbor order type}` |
| `molecules/mN/frames.tcldata` | One Tcl list of seven-value atom rows per line, one line per frame, in atom order |
| `molecules/mN/cells.tcldata` | One six-number list per line per frame, in `a b c alpha beta gamma` order |
| `molecules/mN/structure.TYPE` | Optional verbatim topology base. TYPE is `psf`, `parm7`, or `tpr`. |
| `views/vN.tcldata` | Dict with `molecules` and `colors` |

Manifest `molecules` is a dictionary keyed by bundle IDs `m0`, `m1`, etc.
Values are dictionaries with `name atomCount frameCount atoms bonds frames cells`.
The last four fields are relative file references. A topology-backed molecule
also has a `topology` dictionary with `type` and bundle-relative `file`. Earlier v1
bundles can use a `psf` field referencing `structure.psf`. Manifest `views` is a list
of dictionaries with `id note file`. `shared` is a relative file reference.
Manifest diagnostics record capture-time omissions. Load diagnostics include
those omissions and any new load warnings or differences.

Each view's `molecules` dictionary is keyed by bundle ID. Its entries have
`displayed fixed active frame transforms reps`. `transforms` holds four 4×4
matrices in `rotate_matrix center_matrix scale_matrix global_matrix` order.
`reps` is an ordered list of dictionaries with `style selection color material
enabled periodicDirections periodicImages selectionUpdate colorUpdate scaleRange
smoothing drawFrames clipPlanes`. Style and color are VMD parameter strings. Periodic
directions are the VMD flag string, and image count is the VMD integer setting.
The `clipPlanes` value is a dictionary keyed by plane index, with each plane
holding `center normal color status`. Capture all plane slots for each current
representation, including disabled ones. Use the same representation-local
layout for any clipping records explicitly available from a saved-view adapter.
If historical records are unavailable, use the literal `unavailable`, report
the omission for the affected view, and load default planes for those
representations. Reset their planes when switching views so clipping from a
previous view does not carry over.

A missing molecule entry means hide that imported molecule. Apply the view's
entry in full when it is next present. A zero-frame molecule uses frame `-1`.
`colors` contains `assignments` (category to item-to-color dict), `rgb`
(color name to RGB triple), and `scale` (scale setting to value dict).

Atom fields in v1 are `name type element atomicnumber resname resid insertion
chain segname altloc occupancy beta mass charge radius`, in that order.
Each frame row contains `x y z user user2 user3 user4` in that order. Capture
and load all four user values per atom in every frame before applying
selections and coloring. Coordinates and cells use VMD units (ångströms and
degrees). Save the decimal
strings returned by VMD. The unset-cell tuple is preserved as observed
(`0 0 0 90 90 90` for a newly allocated local frame). Keep zero or mixed values
as reported, without inventing dimensions or a separate missing-value sentinel.
For numeric comparisons start with an absolute tolerance of 1e-6 plus a relative
tolerance of 1e-6, reflecting VMD query formatting and float storage. Compare
indices, field values that are strings, and discrete settings exactly.
Explicit higher-order topology is outside the core schema. Save must reject
representations that depend on uncaptured state.

Require unique keys and IDs, a nonempty view list, initial view equal to its
first ID, valid cross-references, and complete required records. Check atom and
frame counts, row widths, finite numbers, reciprocal bond entries and bounds,
and per-view frame bounds before reconstruction. Validate all seven values in each frame row. Positive atom counts and
nonnegative frame counts are required. An empty scene can have zero molecules.
File references must match the declared layout, with forward slashes and no
absolute paths, traversal components, or symlinks. For overwrite, validate the
ownership marker, version, and exact set of expected files and directories,
including hidden entries. Stage in a sibling directory, validate, then publish.
Protect a previous bundle if publication fails and report its recovery path if
rollback itself fails. A sibling lock serializes cooperating saves to the same
destination. Avoid external edits to the destination during publication.

## Capability inventory

Preflight against the features a bundle actually uses. Missing topology,
coordinate, or cell support is fatal under either policy. Strict mode also
rejects unsupported visual features. Best effort may omit or substitute only
visual features and must name each affected setting or representation. If a
representation has an unsupported required visual capability and no faithful
substitution, omit the representation and report it. Check every bundled view
before reconstruction.

| Area | VMD surface and validation needed |
| --- | --- |
| Molecule allocation | `mol new atoms N`, `animate dup`, `atomselect` field getters/setters, XYZ assignment, `mol reanalyze`, bonds, orders and types |
| Optional PSF | Paired `molinfo` filename/type records, PSF molfile reader, ordered atom identity validation, and higher-order topology retention after applying captured state |
| Frames and cells | `molinfo` frame selection and six cell fields, check per-frame reads/writes and loading of live selection |
| View state | `molinfo` matrices and flags, `mol` styles, selection, coloring, material and rep controls, including visibility, updates, periodic flags/count, scale range, smoothing and draw frames |
| Shared rendering | `material`, `color`/`colorinfo`, `display`, for shared appearance. Use `mol clipplane` to read and load each representation’s plane slots. The inspected ViewMaster 2.6 representation record does not save clipping. |
| ViewMaster | Read initialized ViewMaster 2.6 `viewlist` and `states` through a versioned adapter. The adapter records live IDs when it observes a save and invalidates associations when positional records change. Unverified slots require explicit mapping through the Tk dialog. |
| Mapping | Tk dialog only for ambiguous export mappings. Load uses local IDs assigned during reconstruction and has no Tk dependency. |
| Filesystem | Tcl UTF-8 paths, same-parent staging and rollback, validate behavior on each target OS. |

On arm64 macOS 14.5, VMD 1.9.4a57 in text mode reported Tcl 8.6.12. A
scratch two-atom molecule accepted direct allocation, frame duplication, atom
field access, bond/order/type setters, reanalysis, and cell get/set. A real rep
accepted and returned periodic flags `xX` and image count `2`. A two-frame probe set and read distinct values in all four user channels.
With two representations on one molecule, enabling and moving clip plane 0
on one representation left the other representation’s plane unchanged.
A PSF followed by a DCD was reported in load order by
`molinfo $m get {filename filetype}`, with relative filenames. Projection query,
material listing, and color category listing worked. The no-startup probe did
not resolve ViewMaster through `package require`; the installed 2.6 source
was inspected directly. These are command probes. Full field round trips,
GUI behavior, rendering, other VMD versions, Linux and Windows are unverified.

## Topology-backed automatic load

At save time, `auto` looks for a readable PSF in the molecule’s paired
`filename` and `filetype` records. If a unique compatible file cannot be
resolved, graphical VMD asks the user to select a PSF. Cancellation aborts
the save. In text mode, report the affected molecule and the explicit path
syntax. Validate atom count and ordered atom identifiers against the live
molecule before accepting a candidate. Export fails if the PSF cannot be
validated. Copy the PSF bytes into the staged bundle and retain its
bundle-relative reference.

The current staging API accepts explicit paths to PSF, AMBER `.prmtop` or
`.parm7`, and GROMACS binary `.tpr` files, keyed by bundle-local molecule ID.
GROMACS text `.top` and `.itp` files are outside this path.

Load preflights the bundled path and the registered VMD reader under
either compatibility policy. PSF also gets an atom-table check before loading.
After loading any bundled topology, verify atom count and ordered atom
identifiers against the captured rows before applying overrides. Discard
any embedded coordinate frames and load the captured atom and bond
data, frames, cells, and user channels. Load retains higher-order
topology that the reader actually imports. Force-field data and terms that
the VMD reader does not expose remain in the verbatim bundled file.
An unavailable reader or incompatible topology is fatal. Original DCD
archiving remains a separate open option.

AMBER load was verified on VMD 1.9.4a57 arm64 macOS with the ParmEd
`ala_ala_ala.parm7` fixture. The local reader imported bonds and reported zero
angles and dihedrals. The local build lacks the TPR reader. Missing-reader
preflight was tested, and a TPR round trip remains unverified. The optional
`tests/load-topology.tcl` check takes a fixture path in `VMD_TEST_TOPOLOGY`.

## Worked example

See [example records](bundle-example.md) for two molecules, three frames each,
and two views. They describe format and ordering for review.

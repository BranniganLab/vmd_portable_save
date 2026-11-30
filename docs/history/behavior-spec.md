# Portable VMD snapshots: behavior specification

Status: staged export and load of current and ViewMaster views implemented through checkpoint 8.

Repository root: `/Users/grace/work/Research/Workshop/vmd_portable_save/vmd_portable_save`.
All project-relative paths in these specifications are relative to this existing
Git repository, not its parent directory. The specifications live in `docs/`.

## Goal

A researcher can save selected molecular views to a self-contained directory, move
that directory, and load the scene in a fresh VMD instance without original input
files or VMD's built-in state saver. The bundle describes the captured state; it does
not record or replay the user's command history.

Target: VMD 1.9.4a54 and later on macOS, Linux, and Windows, subject to capability
checks. A target is not a claim of verified compatibility.

## Terms and scope

- **View:** a camera/molecule-transform snapshot, representations, molecule and
  representation visibility, colors, and a selected frame for each molecule.
- **Current view:** the live scene at export time, whether or not ViewMaster has saved it.
- **Saved view:** a ViewMaster snapshot selected for export.
- **Included molecule:** a molecule displayed with at least one enabled representation
  in at least one selected view and containing atoms. An enabled representation with an empty atom
  selection still qualifies; inclusion does not depend on pixels or camera framing.
- **Bundle:** a dedicated directory containing metadata, molecular data, view data,
  shared appearance settings, and its loading code.

With `-all`, retain every atom, loaded frame, and representation of included molecules, including
disabled representations. Preserve atom attributes and bond information required by
supported representations. Preserve all four per-atom user channels for every
loaded frame. Preserve cell lengths and angles for every frame and
periodic replication settings for each representation.

By default (`portable_save outputdir -frame now`), retain only each included molecule's live
displayed frame, including its four user channels and periodic cell. All saved
views refer to retained frame zero; molecules without coordinates remain without
frames. Loading requires no additional option. The source molecule and its active
frame remain unchanged. `-frame index` selects one zero-based frame instead;
`-beg first -end last` selects an inclusive range. Range defaults are `-beg 0` and
`-end last`. Saved view frame indices are rebased, with out-of-range views using
the nearest retained frame (ties select the later frame). `-skip` specifies a
positive stride from `-beg`, defaults to `1`, and applies equally to coordinates,
user channels, cells, and validation references. Explicit `-all`, `-beg`,
`-end`, or `-skip` enables trajectory export; `-skip` alone samples all frames. Explicit indices must exist in every included
molecule with coordinates.

Materials and display settings are shared across views and captured at export time.
These include supported projection, lighting, ambient occlusion, shadows, and depth-cueing settings. Per-view
colors remain per-view. Preserve clipping planes on the representations where
VMD stores them. Report unavailable historical clipping data.

Atom labels and bond, angle, and dihedral measurements are shared across views.
They retain their atom references, visibility, offsets, and atom label formats.
Spring labels are reported as omitted.

Replayable Tcl graphics are captured in order with their styling and are shared
across views. Graphics-only molecules retain visibility and transforms per view.
Unsupported graphics are reported as omitted.

Volumetric data, orbital data, thumbnails, and a GUI save macro are outside v1. Saving
omits representations that require volumetric or orbital data and warns about
the affected molecule and representation. Supported content is still saved.
Excluded independent annotations are reported as omitted.

## Public interface

These commands are specified for later implementation. Options are Tcl words and lists.

```tcl
source /path/to/portable_save.tcl

portable_save /path/to/bundle
portable_save /path/to/bundle -views current
portable_save /path/to/bundle -views all
portable_save /path/to/bundle -views {viewmaster:2 viewmaster:5}
portable_save /path/to/bundle -overwrite on
portable_save /path/to/bundle -psf {0 auto}
portable_save -list

# Loading uses strict compatibility by default.
portable_load /path/to/bundle
portable_load -list
portable_load -view viewmaster:2
```

`all` means all available ViewMaster views plus the current view. Explicit lists
select saved views only. `portable_save -list` returns IDs and notes, with `current`
listed separately. IDs are identifiers, not array positions. Duplicate requested
IDs are collapsed while preserving order; unknown IDs fail before export.

The [v1 format and command contract](bundle-format-v1.md) defines best-effort
load, result dictionaries, file schemas, and capability checks. Loading
multiple bundles and switching
between their independent view catalogs is outside v1; the latest successful
load owns `portable_view`, without deleting earlier molecules.

## Bundle and execution contract

- Include a format version, a recognizable ownership marker, stable bundle-local
  molecule IDs, ordered view IDs, and references to files relative to the bundle.
- Store cell parameters explicitly per molecule and frame: `a b c alpha beta gamma`.
  Preserve unset values rather than inferring a cell. Record frame counts and
  validate corresponding coordinate and cell records before loading.
- Export molecular data as it exists in memory at save time. Historical views cannot
  recover coordinates or cell values subsequently changed in memory.
- Never wrap, unwrap, align, or recenter exported coordinates. Temporary changes to
  active frames during capture must be undone on success, cancellation, and failure.
- Resolve saved molecule slots before serializing views. A matching list position
  alone does not prove identity after the loaded molecule list has changed.
- Use a Tk mapping dialog when association is ambiguous. Show the view, saved slot,
  representations/selections, and choices labeled with current molecule IDs/names.
  Confirm validates mappings and frame bounds; Cancel aborts. Selection checks do not
  prove molecular identity. Do not recreate views or guess replacements.
- When topology-backed export is requested, bundle the selected topology and load it
  automatically as the topology base on load. Captured in-memory trajectory
  and atom and bond data remain authoritative.
- Loading loads bundled molecular data and constructs its own ID mapping;
  it never asks the user to remap molecule slots or locate original input files.
- Load cell values before periodic representations. Apply view switches only to
  imported molecules. Shared colors/materials/display settings are global in VMD.
- In an occupied workspace, warn before reconstruction and continue without deleting
  existing molecules. The warning states that global appearance may change.
- Strict mode preflights capabilities and required files before reconstruction.
  Best-effort mode reports each unsupported visual feature and its omission or
  substitution. Missing/corrupt molecular or cell data is fatal in either mode.
- New/empty destinations are allowed. Existing content is never overwritten by
  default. Explicit overwrite requires a recognized bundle and no unrecognized
  extra contents. Stage and validate output before replacing a previous bundle.
- Do not alter startup preferences, original molecular files, ViewMaster views, or
  the live scene while saving. Do not trigger ViewMaster autosave.

## Acceptance evidence

The companion `portable_snapshot.feature` is a reviewable Gherkin specification,
not an executable test suite yet. Implementation checkpoints will bind scenarios
to Tcl/VMD integration checks and manual GUI checks as appropriate.

Compare discrete fields exactly and numerical values with tolerances documented
for the chosen serialization formats. A screenshot alone does not establish
coordinate, topology, or cell fidelity. A scene comparison combines queried VMD
state with visual inspection for rendering settings.

Use small fixtures with two distinct molecules, at least three frames, multiple
representations, distinct view cameras, hidden molecules/reps, and both orthogonal
and non-orthogonal cells. Include a frame-varying cell fixture and an unset-cell
fixture. Deliberately change molecule IDs during load.

## Commit and review checkpoints

| Checkpoint | Deliverable | Acceptance tags / review gate |
| --- | --- | --- |
| 1 | Finalize command contracts, bundle schema, examples, and capability inventory | `@contract`; examples represent multi-molecule, multi-view trajectories and cells without original paths |
| 2 | Capture current scene and inclusion rules | `@capture`; field comparison and no live-state changes |
| 3 | Export coordinates, atom attributes, bonds, and per-frame cells | `@data`; reload comparisons |
| 4 | Load a relocated single-view bundle | `@load`; original files unavailable, new molecule IDs, occupied-workspace warning |
| 5 | Import ViewMaster views and switch loaded views | `@views`; correct union of molecules and independent view behavior |
| 6 | Interactive ambiguous-mapping resolution | `@mapping`; confirmation, cancellation, missing Tk, validation |
| 7 | Compatibility diagnostics and safe publication/overwrite | `@safety`; failure cases preserve prior data |
| 8 | Integrated validation and user documentation | `@end_to_end`; record actual platform/version results and remaining gaps |

At each checkpoint: run relevant checks, record results and limitations, review the
diff and behavior, then commit that checkpoint before moving on. Specification
changes discovered during implementation belong in the same review. Do not claim
cross-platform testing from a single macOS run.

## Checkpoint 2 verification

Source `portable_save.tcl` in VMD and call
`::portable_snapshot::capture_current_configuration` to inspect the capture. This internal
entry point returns the current view, shared settings, inclusion metadata, and
omission diagnostics as Tcl dictionaries. The inclusion metadata temporarily
keeps live VMD IDs for later molecular export. Selection macros accompany
shared settings because representation selections may reference them.

From the repository root, run `tests/capture-current.tcl` with VMD's text
display and startup preferences disabled. The integration check passed in
VMD 1.9.4a57 on arm64 macOS 14.5. It checked inclusion, an empty selection,
hidden reps, selected frames and transforms, periodic settings, distinct
clipping records, shared settings, omission diagnostics, and unchanged
queried state on success and failure. The ViewMaster catalog and save hooks
were sentinels. No GUI or rendered scene comparison was performed.

## Checkpoint 3 verification

The internal `::portable_snapshot::export_molecules stage molecules` command
takes an existing private staging directory and the inclusion dictionary from
`capture_current_configuration`. It writes atom, bond, frame, and cell files and returns
relative references for the manifest. A structure with zero loaded frames
has empty frame and cell files. Publication, the public save command, PSF
discovery and copying, and the load entrypoint are later work.

The `tests/export-molecules.tcl` integration check passed on arm64 macOS 14.5
in VMD 1.9.4a57 text mode. It reloaded the records into scratch molecules
with different VMD IDs and compared atom attributes, bond orders and types,
coordinates and all four user channels, and orthogonal, non-orthogonal and
unset cells. It checked a zero-frame structure, rejection of a second write
to an occupied staging directory, and cleanup and frame loading after a
forced cell-query failure. The scratch loader is test code.

VMD exposes the atom `insertion` field for export, but its atom selection
setter rejects writes to that field. The test covers the default insertion
value. Checkpoint 4 must find a loader path for non-default insertion codes
or report the unsupported data explicitly. PSF-backed load, GUI behavior,
and other VMD versions and platforms remain unverified.

## Checkpoint 4 verification

In VMD, source the repository's `portable_save.tcl`, then call
`::portable_snapshot::stage_current` with an empty private directory, the
result of `capture_current_configuration`, and optionally a dictionary of bundle molecule
IDs to explicit PSF paths. This is an internal staging interface. The caller
owns staging cleanup. Source the staged bundle's `load.tcl` to load it.
The public save command, PSF discovery and save-time file selection,
multi-view switching, and safe destination publication are later work.

The `tests/load-single.tcl` check passed in VMD 1.9.4a57 text mode on arm64
macOS 14.5. It captured a PSF/DCD molecule with edited frames alongside a
native molecule, moved the bundle to a path containing spaces and a non-ASCII
character, deleted the original inputs, and loaded both molecules with new
IDs into an occupied session. It checked the warning, preserved existing
molecule state, selected frames, coordinates, user-channel values, changing
cells, representation and clipping settings, and global appearance queries.
It also checked that a wrong cell count fails before adding molecules. The
VMD loader reported retaining the fixture's angle after reanalysis.

The current loader rejects non-default insertion codes during preflight.
PSF preflight checks the loader, atom table, and atom order. VMD reads the
remaining topology sections during reconstruction. Full visual capability
preflight, additional malformed data checks, and compatibility diagnostics
remain checkpoint 7 work. Global appearance can change if a visual command
fails after shared settings begin applying. GUI rendering and other platforms
remain unverified.

## Checkpoint 5 verification

`portable_save -list` lists the current view and the ViewMaster 2.6 catalog.
The internal `::portable_snapshot::capture_views` accepts `current`, `all`,
or an ordered list of saved IDs. Pass its result to
`::portable_snapshot::write_and_verify_staged_configuration` to write the selected views. The staged
load program loads the first view and supports `portable_view list` and
`portable_view show id` without ViewMaster.

Load ViewMaster before sourcing `portable_save.tcl`, or call
`portable_save -list` after ViewMaster loads. The adapter observes successful
ViewMaster saves and remembers their live molecule IDs. A catalog created
before observation, imported or duplicated views without recorded IDs, a
changed molecule list, or rewritten positional records can require explicit
mapping. The mapping dialog asks for explicit assignments in graphical VMD.
When VMD's molecule list changes, the adapter keeps complete ViewMaster
entries aligned with the live molecule order. It skips incomplete entries
and leaves view-wide fields such as colors and notes intact.

The integration check `tests/load-views.tcl` passed on arm64 macOS 14.5 in
VMD 1.9.4a57 text mode. It ran ViewMaster 2.6's installed save and data routines
with GUI callbacks stubbed. It checked selection order and deduplication,
molecule union, rejection of unknown views and unverified slots, and view
switches with ViewMaster removed. It compared visibility, frames, camera
transforms, per-view colors, shared material settings, and preserved source
state. Interactive GUI behavior and rendered appearance remain unverified.

## Checkpoint 6 verification

When a saved view lacks verified molecule IDs, capture opens a Tk dialog.
Choose a saved slot to see its frame, representation styles, and selections.
Assign a distinct loaded molecule to each slot using the ID-and-name menu.
Confirm checks the current molecule list, frame bounds, and selection
validity. Invalid assignments leave the dialog open with a diagnostic.
Cancel, Escape, or closing the dialog aborts capture. Choices are scoped to
that capture. The adapter neither rewrites saved views nor infers identity
from selection validity.

The text-mode VMD 1.9.4a57 check exercised the real selection and frame
validation, missing-Tk reporting, and confirm/cancel outcomes using an
injected window driver. It verified the chosen IDs reach the captured view
and that queried frames and selection handles are unchanged. The graphical
window and its controls remain unverified. The local arm64 text-mode process
could not load the installed x86_64 Tk framework.

To check the dialog manually, create a ViewMaster view before sourcing
`portable_save.tcl`, then call
`::portable_snapshot::capture_views {viewmaster:ID}` with that saved ID.
Try an incompatible frame, correct the assignment, and confirm. Repeat
and cancel. Capture should raise `PORTABLE_SNAPSHOT CANCELLED` on cancel.

## Checkpoint 7 verification

The public command `portable_save` stages and validates a bundle before
publishing it. By default it accepts a new or empty directory. Use
`-overwrite on` to replace an existing recognized bundle with the exact
expected contents. The prior bundle is moved aside and loaded if the
final rename fails. Saving does not execute the destination's load script.
A sibling lock coordinates concurrent calls to this saver.

Load checks display queries, light and clipping capacity, and VMD's
style and color parsers across the catalog before adding molecules. Strict
mode rejects an unsupported capability detected there. Best effort omits
unsupported visual settings and representations and reports them in the
load result. Some setter and selection failures can only be detected
while applying the scene. Visual changes already applied can remain after
a late strict failure. AMBER and TPR atom identity is verified after the
reader loads the topology. PSF gets an additional atom-table check during
file preflight.

All six VMD 1.9.4a57 text-mode integration checks passed on arm64 macOS 14.5.
`tests/save-safety.tcl` covered new and empty destinations, overwrite,
unrelated hidden files, forced staging failure, rollback after a forced
publication failure, strict rejection before reconstruction, best-effort
omissions, and invalid frame data under both policies. The relocated PSF
and AMBER tests exercised the public topology options. The revised Tk
dialog copy and sizing were not visually checked after the layout changes.

## Checkpoint 8 verification

The integrated multi-view check uses the public save command and loads a
relocated bundle with three-frame trajectories and changing cells. All six
text-mode VMD checks passed on the local macOS build. The
[verification report](../verification.md) records the test procedure, actual
coverage, and open gaps. The [quick start](../../README.md) covers save,
relocation, load, view selection, and optional topology files.

## Parallel command interface

Sourcing `portable_save.tcl` registers `portable_save` and `portable_load`.
Both use a directory followed by options, and `-list` lists view IDs and notes.
Loading accepts `-view` and `-compatibility`. Without a directory, loading
supports listing or switching the active snapshot's views. The loader's
directory form always creates a new imported set. Existing self-contained
snapshot entrypoints remain supported.

The VMD view integration check covers file-catalog listing without molecule
creation, explicit initial-view selection, active-view switching without
duplicates, invalid flag combinations, and the original command aliases.

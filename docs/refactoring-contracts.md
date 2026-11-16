# Architecture refactoring baseline

This records the current implementation before architecture refactoring on
`codex/architecture-refactor`. It describes observable behavior, including
limitations; it does not authorize operational changes. The README is the current
command reference. Older specifications in this directory contain historical
plans and are not a substitute for this baseline.

## Consolidated runtime layout

The current implementation uses eight runtime Tcl files. The step-by-step file
maps below document the refactoring history; this table supersedes their paths.

| File | Responsibility |
| --- | --- |
| `portable_save.tcl` | User registration, public save command, save options/results |
| `load.tcl` | Repository load bootstrap and standalone startup wrapper |
| `lib/common.tcl` | Shared options, booleans, errors, timing, record-file lifecycle |
| `lib/format.tcl` | Format/layout validation and standalone loader generation |
| `lib/save.tcl` | Capture, export, frame selection, staging, destination protection/publication |
| `lib/load.tcl` | Reconstruction, load workflow, session API, public load commands and registration helpers |
| `lib/viewmaster.tcl` | Plugin adapter, mapping UI, trace lifecycle, compatibility wrappers |
| `lib/validation.tcl` | Parent-process invocation and explicit child-process coordinate validation |

Namespaces and ownership boundaries are preserved inside the consolidated files.
In particular, `::portable_session` still owns active configuration state and
`::portable_viewmaster` still owns plugin state. File boundaries no longer mirror
every procedure group. Tests and diagnostics remain in their existing directories.

Sourcing `lib/load.tcl` registers reusable load commands without startup; it loads
shared/format definitions when needed. The repository save entrypoint sources the
six library files and installs the existing ViewMaster hooks. Configuration output
embeds common, format, and load definitions, followed by the standalone portion of
root `load.tcl`. A marked boundary excludes repository bootstrap code from generated
output; startup behavior has one source implementation. Generated loaders require
no `lib/` directory and retain the exact configuration inventory.

Validation sources `lib/validation.tcl` without running it. The parent writes a
small launcher into its private validation scratch directory; the child sources
the validation module and explicitly calls `::portable_validation::main`. Coordinate
checks, status markers, crash handling, and scratch cleanup are unchanged.

All six Tcl contract scripts, both Python runner tests, and all 17 standard VMD
checks passed after consolidation. The opt-in large-trajectory check and graphical
QA were not run. No operational improvements were included.

## Commands and results

Run public commands in the **VMD Tk Console** after sourcing
`portable_save.tcl`. Source registers `portable_save`, `portable_load`, and the
legacy structured `portable_view list|show id` interface without loading data.

| Interface | Current contract |
| --- | --- |
| Save | `portable_save outputdir [options]`; `portable_save -list` takes no directory. |
| Load | `portable_load inputdir [options]` creates a new imported molecule set. Without a directory, `-list` and `-view id` operate on the latest successful load. |
| Common parsing | Directory precedes options. Unknown/repeated options and missing values fail. `-list` permits only `-result`; switches `-list` and save `-all` take no value. |
| Results | `-result message` is default; `-result dict` returns structured data. Catalog results are ordered lists of `{id note}` dictionaries, despite the option name. |
| Save result | Keys `directory views diagnostics`, plus `timings` only when requested. |
| Load/switch result | Keys `directory view views molecules diagnostics`; `molecules` maps configuration IDs to VMD IDs. Directory loads optionally include `timings`. |
| Diagnostics | Records contain `code subject action message`. Message output includes diagnostic messages; occupied-workspace warning is printed to stderr and retained in structured diagnostics. |

Save defaults: `-views current -overwrite off -validate off -timing off`,
no topology assignments, and each molecule's displayed frame (`-frame now`).
`-all`, `-frame index`, or inclusive `-beg`/`-end` select frames; `-skip` is a
positive stride. `-skip` alone selects a strided full trajectory. Saved view
frames map to the nearest retained frame, with ties choosing the later frame.
Zero-frame molecules remain without coordinates. Coordinates, four user channels,
cells, and validation references use the same frame selection.

Load defaults: initial catalog view, `-compatibility strict`, and timing off.
Best effort omits unsupported visual features and reports them; required molecular
data remains mandatory. Timing requires a directory and cannot accompany listing
or active-view switching, even when explicitly off.

Valued boolean options accept Tcl booleans, including on/off, true/false,
yes/no and 1/0, and normalize internally. Save supports `-overwrite`,
`-validate`, and `-timing`; load supports `-timing`. Timing values are elapsed
milliseconds, are returned only on request, and are never serialized. Stage keys
are listed in the README; preserve those names and accounting boundaries.

## Configuration compatibility and publication

The writer emits version 3; the repository loader accepts versions 2 and 3.
Version 1 is rejected with instructions to use its included loader. Preserve the
ownership marker `portable-vmd-snapshot`, relative file references, ordered view
catalog, initial view, and configuration-local molecule IDs. The format references
are [version 2](configuration-format-v2.md) and
[version 3 channels](channel-encoding.md). Metadata is read as data, not evaluated.
File references and exact inventory are checked, including rejection of symlinks
within referenced paths and unexpected contents.

Saving captures in-memory data without rewriting original inputs. Optional PSF,
AMBER, or TPR topology files are copied; captured molecular records remain
authoritative. Preserve trajectory-format selection and fallback diagnostics.

New and empty destinations are accepted. Nonempty destinations require explicit
overwrite and successful validation as a recognized configuration with exact
inventory. Existing destination loader code is not executed. A sibling exclusive
lock coordinates saves. A private stage is published through same-parent renames;
a displaced destination is restored if publication fails where possible. Failed
rollback reports the retained location; failed backup removal yields a diagnostic.
Trajectory readback is opt-in and uses an isolated VMD process. Success requires
the validation marker, clean process status, and no detected crash output.

## Source-time and session behavior

The repository saver sources the repository loader in registration-only mode.
At the baseline, a configuration includes a verbatim copy of `load.tcl`. Sourcing that copy normally
loads its own directory and returns the public load result. Caller variables
`portable_load_policy` and `portable_load_result` select policy and result format.
Internal source controls `portable_load_library_only` and
`portable_load_preflight_only` suppress startup; the latter returns preflight data
for `portable_load_validation_root`. These controls are implementation coupling,
not proposed public APIs.

Sourcing defines/replaces procedures in shared namespaces. It does not clear the
active configuration. Save-side validation currently re-sources the trusted
repository loader. Refactoring may replace this mechanism while preserving public
registration and standalone startup behavior.

The latest successful directory load replaces the single active catalog/mapping;
earlier imported molecules remain. Existing molecules retain their transforms and
previous top molecule after loading. An occupied workspace is warned about.
On reconstruction failure, newly created molecules are removed. Global appearance
changes already applied can remain. Active view switching reuses imported molecules,
changes the global palette, and replaces representations. It has no whole-switch
rollback or upfront mapping-liveness check. These are existing limitations, not
features to fix in this refactoring.

The ViewMaster 2.6 adapter installs execution/variable traces when available, at
source time and through view discovery. It tracks molecule identity and reconciles
positional records during molecule changes, including skipping incomplete entries.
Ambiguous mappings require explicit confirmation; cancellation aborts capture.
Preserve trace idempotence, mapping behavior, and current installation timing.
Capture/export must restore temporary active-frame changes and release selections
on success and error. Graphical mapping and rendered appearance require manual QA.

## Errors

Tool-generated errors use `PORTABLE_SNAPSHOT` with a category:
`ARGUMENT`, `CANCELLED`, `CAPABILITY`, `DATA`, `DESTINATION`, `IO`, `MAPPING`,
`TRAJECTORY`, `VALIDATION`, or `VERSION`. This is not a promise that every native
Tcl/VMD failure is translated: some errors propagate with their original options.
Preserve existing categories and actionable messages; do not standardize errors as
an incidental part of moving code.

## Characterization evidence

| Boundary | Existing checks |
| --- | --- |
| Capture, inclusion, frame restoration | `capture-current`, `export-molecules`, `export-trajectory` |
| Defaults, ranges/stride, booleans, save results/timings | `save-current-frame` |
| Relocation, standalone load, topology | `load-single`, `load-topology` |
| Catalog order, public parsing, active switching, ViewMaster/mapping | `load-views` |
| Destination protection, staging/publication failures, compatibility, isolated validation | `save-safety` |
| Version 2/3 channels, corruption, cleanup | `load-channels`, `load-validation` |
| Load results/timings and failure cleanup | `load-timing` |
| Process/crash classification | `diagnostics/test_runner.py` and isolated crash probes |

`tests/source-contracts.tcl` adds a VMD-independent characterization of registration,
re-sourcing with active state, standalone startup, and source-time policy/result
selection. It uses a child interpreter with a startup interception, not a simulated
molecular reconstruction. This isolates a previously implicit source boundary.

Run from the repository root in the **system terminal**:

```bash
tclsh tests/source-contracts.tcl
python3 -m unittest discover -s diagnostics -p 'test_*.py'
python3 diagnostics/run-tests.py
```

The last command requires VMD. Before accepting runtime extraction phases, rerun
that integration suite in VMD; pure Tcl/Python checks do not establish scene fidelity.
Known gaps include graphical QA, a successful TPR round trip on a capable build,
late global-state rollback, and stale active mappings. Do not turn those gaps into
new behavior during structural refactoring.

## Step 2: shared command utilities

`portable_common.tcl` now owns option parsing, boolean normalization, catalog
formatting, timing execution, and categorized error construction. Save calls these
utilities directly; loader helper names remain as compatibility wrappers, including
caller-scope timing through `tailcall`. Command-specific defaults and result
formatting remain with their respective commands.

Repository setup sources the shared module. Saved `load.tcl` files embed that module
before the loader code, preserving self-contained startup and the existing exact
configuration inventory without an additional format version. This narrow packaging
change is required by extraction; broader entrypoint restructuring remains deferred.

Run `tclsh tests/common-contracts.tcl` from the repository root in the **system
terminal** to check helper contracts, error preservation, caller-scope timing, and
loading a generated entrypoint in a fresh interpreter without repository dependencies.

## Step 3: configuration format boundary

`portable_format.tcl` owns metadata decoding, version/layout/inventory checks,
atom/bond records, PSF identity checks, and view schema validation. It depends only
on shared utilities and Tcl. A trusted optional reader-check command prefix runs
at the original trajectory/topology capability-check points; the loader supplies
the VMD implementation. This preserves error ordering without importing VMD into
the format module. Insertion-code restrictions remain unchanged.

Save-side validation invokes format preflight directly and no longer re-sources
loader definitions. Loader helper names remain forwarding boundaries for existing
callers. Generated entrypoints embed the format module as well as shared utilities.
Run `tclsh tests/format-contracts.tcl` from the repository root in the **system
terminal** for data-only preflight, exact inventory, and validation without loader
redefinition. All 17 standard VMD checks passed after extraction on the installed
VMD 1.9.4a57 build; the opt-in large-trajectory check was not run.

## Step 4: workflows and environment adapters

The entrypoints retain public parsing and presentation. `portable_save` now calls
`save_configuration` with parsed options and receives the existing structured
result; the workflow owns capture through publication and timing. The existing
load workflow is now in its own module. Both workflows retain operation order,
cleanup, and the current partial rollback behavior.

| Module | Responsibility |
| --- | --- |
| `save-workflow.tcl` | Frame selection, staging/record assembly, optional validation, save orchestration |
| `load-workflow.tcl` | Preflight, reconstruction, appearance restoration, active-state registration |
| `vmd-capture.tcl` | Live scene queries and topology-source resolution |
| `vmd-export.tcl` | Molecular/trajectory export, frame capture, channel encoders |
| `vmd-load.tcl` | Reader capability checks, molecular reconstruction, streamed auxiliary restoration, appearance operations |
| `configuration-files.tcl` | Record-file lifecycle, self-contained loader assembly, destination validation, publication/rollback |
| `validator-process.tcl` | Isolated validator invocation, log reading, success/crash classification |

These are procedure groups, retaining the existing namespaces and helper names
so diagnostic traces, fault injection, and caller-variable timing continue to work.
No generic adapter registry is introduced. Definitions do not perform scene work
when sourced. The generated standalone loader embeds the load adapter and workflow
in dependency order; configuration inventory and format versions are unchanged.
The ViewMaster adapter and active-session API remain steps 5 and 6 respectively.

All moved procedure definitions are unchanged from step 3 except loader assembly
(which embeds the new load modules) and the public save command (which delegates
to the extracted orchestration body). Encoding and trajectory loops are unchanged.
All 17 standard VMD checks passed after extraction on the installed VMD build.
The opt-in large-trajectory check and graphical QA were not run.

## Step 5: ViewMaster adapter

`viewmaster-adapter.tcl` owns all access to ViewMaster's internal records, positional
identity evidence, record conversion, and the mapping dialog. Its private state is
in `::portable_viewmaster`. Save view assembly now calls `catalog` and
`capture_saved` for normalized catalog/state records; file-ID assignment and molecule
inclusion stay in `save-workflow.tcl`.

`::portable_viewmaster::install` preserves the existing ViewMaster 2.6 check and
idempotent trace installation. Entry-point setup and catalog discovery call it at
the same times as before. `uninstall` explicitly removes only adapter-owned traces
and clears identity evidence that could become stale while detached; it does not
change plugin records or invoke plugin callbacks. No automatic teardown was added.
Existing helper names remain forwarding entrypoints. Installed trace callback names
are retained for diagnostic compatibility; mapping-driver fault injection now targets
the adapter's procedure. GUI callback paths resolve in the adapter namespace.

Run `tclsh tests/viewmaster-adapter-contracts.tcl` from the repository root in the
**system terminal** for version guarding, late/repeated installation, re-sourcing,
foreign-trace preservation, and teardown after plugin deletion. The existing
`load-views` VMD check still exercises actual ViewMaster 2.6 record conversion,
incomplete entries, molecule changes, mapping confirmation/cancellation, and unchanged
plugin records during capture. All 17 standard VMD checks passed; graphical dialog
QA and rendered-scene inspection remain unverified.

## Step 6: active configuration session

`configuration-session.tcl` owns the single active record in `::portable_session`.
Its API consists of `register catalog views mapping policy directory`, `current`,
`catalog`, and `show id`. Registration replaces only cached state and occurs at
the original successful-load boundary, after reconstruction and existing-molecule
transform/top restoration. It neither deletes earlier molecules nor validates
mapping liveness. Sourcing the module preserves registered state.

The public load command routes active listing/switching directly through the
session API. Legacy `portable_view list|show id` remains a forwarding command,
including its original no-session-versus-invalid-syntax error precedence. Session
switching calls the unchanged appearance adapter with cached views, molecule IDs,
and policy, and returns the same structured result. It adds no rollback, selected
view tracking, stale-mapping checks, or support for multiple active configurations.
The old internal `::portable_load::active` variable is replaced by the session-owned
record; repository callers and characterization checks use the API.

Saved loaders embed the session definitions before the load workflow, retaining
self-contained startup. Save behavior and ViewMaster integration are unchanged.
Run `tclsh tests/session-contracts.tcl` from the repository root in the **system
terminal** for registration replacement, ordered listing, dispatch/results,
no-session/unknown-view errors, and unchanged switch-failure semantics.
`load-timing` now also asserts that a failed directory load retains the previous
session. All 17 standard VMD checks passed on the installed VMD build. Tcl contract
checks and Python runner tests passed; graphical QA and the opt-in large-trajectory
check were not run.

## Step 7: library registration and standalone startup

`load-library.tcl` is the reusable registration entrypoint. It defines the ordered
`library_sources root` list and `register_library root`, then registers the modules
from its own directory. Registration defines the load commands and preserves the
session; it does not inspect caller startup flags, reconstruct molecules, install
ViewMaster hooks, or initiate a view switch. `load-commands.tcl` contains public
load commands, presentation, and compatibility forwarding helpers.

Repository setup and the isolated trajectory validator now use this library
entrypoint directly. `load-startup.tcl` is the small standalone wrapper that loads
its own directory. Policy/result overrides and legacy preflight/registration-only
source controls remain there for compatibility. Repository `load.tcl` is a thin
compatibility entrypoint that registers the library and invokes the wrapper.

Configuration generation uses the same ordered source list as registration and
appends the startup wrapper. The saved `load.tcl` therefore contains all required
module definitions with no repository bootstrap or source-file dependencies. There
is one implementation of loading, no additional configuration files, and no format
version change. Existing source/save/load syntax and default behavior are unchanged.

Run `tclsh tests/library-contracts.tcl` from the repository root in the **system
terminal** to verify flag-independent library registration, state preservation,
and generated startup in a fresh interpreter outside the repository. All other
Tcl contract checks and both Python runner tests passed. All 17 standard VMD checks
passed, including relocated loading, topology, views, and isolated validation.
The opt-in large-trajectory check and graphical QA were not run.

The seven structural steps are complete. Stronger rollback, stale-mapping checks,
multiple active configurations, new compatibility policies, format changes, and
performance changes remain separate operational work.

## Internal procedure naming

Internal names now distinguish configuration-record validation from native VMD
loading and exported-coordinate verification. `validate_molecule_records`,
`validate_view_record`, and `validate_configuration_records` check saved records;
`load_trajectory` continues to invoke VMD. `run_coordinate_verification` launches
the isolated verifier, whose `verify_exported_coordinates` compares trajectories
against their reference files.

Names also expose file writes (`write_coordinate_reference`), filtering
(`check_and_filter_visual_settings`), error-policy handling (`apply_visual_with_policy`),
and the specific restored data (`restore_molecular_records`,
`restore_user_channels_and_cells`). `capture_live_view` returns raw live view state;
`capture_current_configuration` returns the current configuration ready for export.
Forwarding helpers, diagnostic traces/profiler aliases, tests, and documented
internal calls use the same names. Public command syntax, serialized records,
error categories, and timing keys (including `preflight`) are unchanged.

All six Tcl contract scripts, both Python runner tests, and all 17 standard VMD
checks passed after renaming. The load-channel profiler also passed on a small
20-atom, three-frame fixture, including corrupted-value rejection and exceptional
cleanup; this is instrumentation verification, not a performance comparison.

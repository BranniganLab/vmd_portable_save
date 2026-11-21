# Portable VMD full configurations

Save and load portable VMD scenes with molecular trajectories, periodic cells,
representations, camera settings, custom colors, materials, and display settings.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool and run `portable_save` with the path to the configuration
   directory you want to create. In this example, VMD saves the current view
   and each molecule's displayed frame in `figure_4`. See
   [What the configuration directory contains](#what-the-configuration-directory-contains).

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/results/figure_4}
   ```

2. Load that same configuration directory in VMD. A new VMD session is recommended, but usually not required.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_load {/path/to/results/figure_4}
   ```

   Existing molecules are retained. Global appearance may change.

   Sourcing the tool registers both commands. On a machine without the tool,
   source the full configuration's `load.tcl` to load it and register `portable_load`.

## What the configuration directory contains

- **Molecular data** in `molecules/` includes atom and bond data, trajectory
  files with the exported coordinates, and periodic cell data for each exported
  frame. It also includes per-atom user channels when any saved values are
  nonzero and copies of topology files selected with `-psf` or `-topology`.
- **Views and appearance** are stored in `views/` and `shared.tcldata`.
  Together they preserve frame selections, representations, camera and display
  settings, custom colors, and materials.
- **Load files** include `manifest.tcldata`, which lists the saved molecules,
  views, and their files, and `load.tcl`, a standalone VMD loader.

Keep the directory intact when moving or sharing a full configuration. The
loader reads its files relative to that directory.

## Recommended ViewMaster patch

Applying [viewmaster-vmd2.patch](viewmaster-vmd2.patch) is recommended for
ViewMaster users. It prevents a failed thumbnail capture from leaving an
incomplete view and fixes molecule tracking around incomplete entries and
molecule deletion.

To locate the installed ViewMaster script, run in the **VMD Tk Console**.

```tcl
package require ViewMaster
file join $env(VMDDIR) plugins noarch tcl viewmaster[package present ViewMaster] viewmaster.tcl
```

In the **system terminal**, change to the directory containing that script
and apply the patch directly to `viewmaster.tcl`. Restart VMD afterward.

```bash
patch --dry-run viewmaster.tcl < /path/to/vmd_portable_save/viewmaster-vmd2.patch
patch viewmaster.tcl < /path/to/vmd_portable_save/viewmaster-vmd2.patch
```

## Command syntax

Run these commands in the **VMD Tk Console** after sourcing the tool.

**Save**

```text
portable_save outputdir [options]
portable_save -list
```

`outputdir` is the configuration directory to create, including its name.
Its parent must already exist.

By default, save the current view and each molecule's displayed frame.
To choose frames:

```tcl
portable_save outputdir -all                       ;# all loaded frames
portable_save outputdir -frame $f                  ;# one frame (zero-based index)
portable_save outputdir -beg 10 -end 100            ;# frames 10 through 100
portable_save outputdir -beg 10 -end 100 -skip 5     ;# frames 10, 15, 20, ... 100
```

**Load**

```text
portable_load inputdir [options]
portable_load inputdir -list
portable_load -list
portable_load -view viewID
```

`inputdir` is the saved configuration directory itself, such as
`/home/user/figure_4`.

## Options

**Save**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | No value | — | Lists available view IDs and notes. Use without an output directory. Add `-result dict` for structured output. Creates no files. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `on` or `off` | `off` | Accepts new or empty directories. `on` also permits replacing a version 2 or 3 configuration directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | See frame selection above | `-frame now` | Selects exported coordinates, user channels, and periodic cells together. |
| `-timing` | `on` or `off` | `off` | Reports save stage timings. |
| `-validate` | `on` or `off` | `off` | With `on`, reads back the staged trajectories and checks atom counts, frame counts, and coordinates before publication. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

`-overwrite`, `-validate`, and `-timing` also accept Tcl boolean values such as
`true`/`false`, `yes`/`no`, and `1`/`0`.

A molecule ID may appear in only one topology option. `auto` searches VMD's
loaded file list. Graphical VMD can prompt for a file if autodiscovery fails.

**Load**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | No value | — | Lists views in `inputdir` without loading molecules. Without a directory, lists views in the active full configuration. Add `-result dict` for structured output. |
| `-view` | One view ID | Full configuration's initial view | Chooses the view to open. Without a directory, switches the active full configuration's view using its existing molecules. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-timing` | `on` or `off` | `off` | Reports load stage timings. Requires an input directory. |
| `-compatibility` | `strict` or `best-effort` | `strict` | Controls compatibility checks when loading a directory. Best effort reports visual omissions in `diagnostics`. |

Required molecular data must pass validation under either policy.

## Examples

Run these examples in the VMD Tk Console.

### Save multiple views

1. Open ViewMaster, then source the tool and list saved view IDs.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save -list
   ```

2. Run one of the following commands.

   **All views**

   ```tcl
   portable_save {/path/to/outputdir} -views all
   ```

   `-views all` includes the current view and the saved views shown by
   `portable_save -list`. Both commands skip incomplete ViewMaster entries.

   **Selected views in the requested order**

   ```tcl
   portable_save {/path/to/outputdir} -views {viewmaster:3 viewmaster:1}
   ```

3. If the mapping dialog opens, use the saved frame, styles, and selections
   to match each slot to a loaded molecule. Click **Confirm** to continue or
   **Cancel** to abort the save.

### Save with a topology file

**PSF with autodiscovery**

```tcl
portable_save {/path/to/outputdir} -psf {0 auto}
```

**Explicit topology path**

```tcl
portable_save {/path/to/outputdir} -topology {0 {/path/to/system.prmtop}}
```

### Load and switch views

1. Load the full configuration and list its view IDs.

   ```tcl
   portable_load {/path/to/inputdir}
   portable_load -list
   ```

2. Pass an ID from that list to `portable_load -view`.

   ```tcl
   portable_load -view viewmaster:1
   ```

### Load in best-effort mode

Message output identifies each skipped visual setting,
for example: `Warning: Skipped color assignment Name G: Unable to change color name`.
Structured diagnostics retain separate `subject`, `action`, and `message` fields.
Loading creates missing color-category entries with their saved colors in either
compatibility mode. Molecule-name assignments remain limited to imported molecules.

1. Set the load policy and capture the result.

   ```tcl
   set result [portable_load {/path/to/inputdir} -compatibility best-effort -result dict]
   ```

2. Inspect the diagnostics for omissions.

   ```tcl
   dict get $result diagnostics
   ```

See the [runtime file layout](docs/refactoring-contracts.md#consolidated-runtime-layout)
for implementation organization.

See the [verification report](docs/verification.md) for tested versions,
known gaps, and system-terminal test commands. The
[version 3 channel encoding](docs/channel-encoding.md) describes the compact records. The
[version 2 file format](docs/configuration-format-v2.md) describes the base directory layout.

## Diagnostics

Run these timing commands in the **VMD Tk Console**. With `-result dict`,
both commands return millisecond values in the `timings` dictionary.

**Save timings**

```tcl
portable_save outputdir -all -timing on
```

Timings cover trajectory writing, user-channel processing, periodic-cell capture,
and the total save across all included molecules. With `-validate on`, they also
include reference-coordinate capture and the validation process. Validation times
are zero when validation is off. Total time includes other save work, so it may
exceed the sum of the reported stages. These are elapsed times, including buffered
writes; they do not measure how long data takes to reach physical storage.

Save timing fields are `trajectory`, `userChannels`, `cells`,
`validationReference`, `validation`, and `total`. Save timings are omitted
from the configuration directory.

**Load timings**

```tcl
portable_load inputdir -timing on
```

Load timings cover preflight checks, trajectory reading, molecular metadata,
user-channel restoration, periodic cells, appearance, and total elapsed time.
Load timing fields are `preflight`,
`trajectory`, `metadata`, `userChannels`, `cells`, `appearance`, and `total`.
The operating-system cache can affect read timings, so they cannot establish
cold-storage throughput.

Run `python3 diagnostics/run-tests.py` from the repository root in the **system
terminal** to prepare and run the checks automatically. Send back the `.tar.gz`
file named at the end. See [diagnostic instructions](docs/verification.md#run-the-local-checks)
for selecting a VMD executable or recording a failure with your loaded scene.

Material capture accepts VMD's nine- and thirteen-value settings layouts based
on the returned settings, without relying on the VMD version. The thirteen-value
layout also preserves emission RGB and emission power. Unknown layouts fail saving.
When loading on a VMD build without those properties, strict compatibility fails;
`-compatibility best-effort` reports each omitted property and continues restoring
the remaining material settings. Existing nine-property configurations remain supported.

XTC and TRR source trajectories are exported as DCD because VMD's XTC/TRR
plugins are read-only. The save result reports this format fallback. Export
uses the live molecule frames, including coordinate edits; original trajectory
files are not copied. Other writer failures still abort saving.

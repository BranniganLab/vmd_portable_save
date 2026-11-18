# Portable VMD full configurations

Save and load portable VMD scenes with molecular trajectories, periodic cells,
representations, camera settings, custom colors, materials, and display settings.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool and create a full configuration directory from the current view.
   Give `portable_save` the full path of the configuration directory to create,
   including its new name. For example, if `/path/to/results` already exists,
   this creates `figure_4` inside it:

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/results/figure_4}
   ```

   The parent directory must already exist. The tool creates `figure_4` and
   writes the files needed to restore the full configuration inside it. An
   existing empty configuration directory is also accepted; a directory with
   contents is rejected by default.

2. Load that same configuration directory in VMD. A new VMD session is recommended, but usually not required.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_load {/path/to/results/figure_4}
   ```

   Existing molecules are retained. Global appearance may change.

   Sourcing the tool registers both commands. On a machine without the tool,
   source the full configuration's `load.tcl` to load it and register `portable_load`.

## Recommended ViewMaster patch

Applying [viewmaster-vmd2.patch](viewmaster-vmd2.patch) is recommended for
ViewMaster users. It prevents a failed thumbnail capture from leaving an
incomplete view and fixes molecule tracking around incomplete entries and
molecule deletion.

Run in the **system terminal** from the VMD2 source root containing
`plugins/viewmaster/viewmaster.tcl`.

```bash
patch --dry-run -p1 < /path/to/vmd_portable_save/viewmaster-vmd2.patch
patch -p1 < /path/to/vmd_portable_save/viewmaster-vmd2.patch
```

To locate the installed ViewMaster script, run in the **VMD Tk Console**.

```tcl
package require ViewMaster
file join $env(VMDDIR) plugins noarch tcl viewmaster[package present ViewMaster] viewmaster.tcl
```

From the VMD2 source root in the **system terminal**, copy the patched script
to that path, then restart VMD.

```bash
cp plugins/viewmaster/viewmaster.tcl /path/returned/by/vmd/viewmaster.tcl
```

## Command syntax

Run these commands in the **VMD Tk Console** after sourcing the tool.

**Save**

```text
portable_save outputdir [options]
portable_save -list
```

`outputdir` is the configuration directory to create, including its name.
Its parent must already exist. For example, `portable_save /home/user/figure_4`
creates the configuration directory `figure_4` under `/home/user`.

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
portable_load inputdir -list     # list saved views without loading
portable_load -list              # list views in the loaded configuration
portable_load -view viewID       # switch views without reloading molecules
```

`inputdir` is the saved configuration directory itself, such as
`/home/user/figure_4`.

## Existing-directory error

If saving reports `Cannot replace ... Existing contents require an explicitly
authorized configuration replacement.`, check the destination path. Passing
your home or project directory asks the tool to replace that directory with a
full configuration. Choose a new configuration directory name inside it instead.

For example, to save inside an existing `/home/user/Brannigan` directory, run
in the **VMD Tk Console**:

```tcl
portable_save {/home/user/Brannigan/figure_4}
```

To intentionally replace a previously saved full configuration, use
`portable_save {/home/user/Brannigan/figure_4} -overwrite on`. This replaces
the saved configuration's contents. Replacement is permitted only for a
recognized version 2 or 3 configuration directory containing exactly the
expected files; it does not permit overwriting an arbitrary nonempty directory.

## Options

**Save**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | No value | — | Lists available view IDs and notes. Use without an output directory. Add `-result dict` for structured output. Creates no files. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `on` or `off` | `off` | Accepts new or empty directories. `on` also permits replacing a version 2 or 3 configuration directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | See frame selection above | `-frame now` | Selects exported coordinates, user channels, and periodic cells together. |
| `-timing` | `on` or `off` | `off` | Adds save timings in milliseconds to the confirmation; with `-result dict`, returns them under `timings`. |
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
| `-timing` | `on` or `off` | `off` | Adds load stage timings in milliseconds; `-result dict` returns them under `timings`. Requires an input directory. |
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

1. Run one of these commands after sourcing the tool.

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

In the **VMD Tk Console**, message output identifies each skipped visual setting,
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

To measure a save, run in the **VMD Tk Console**:

```tcl
portable_save outputdir -all -timing on
```

Timings cover trajectory writing, user-channel processing, periodic-cell capture,
and the total save across all included molecules. With `-validate on`, they also
include reference-coordinate capture and the validation process. Validation times
are zero when validation is off. Total time includes other save work, so it may
exceed the sum of the reported stages. These are elapsed times, including buffered
writes; they do not measure how long data takes to reach physical storage.

For scripts, add `-result dict`. The `timings` dictionary contains millisecond
values for `trajectory`, `userChannels`, `cells`, `validationReference`,
`validation`, and `total`. Timings are returned only when requested and are not
stored in the configuration directory.


To measure loading in the **VMD Tk Console**:

```tcl
portable_load inputdir -timing on
```

Load timings cover preflight checks, trajectory reading, molecular metadata,
user-channel restoration, periodic cells, appearance, and total elapsed time.
With `-result dict`, their millisecond values are under `timings` as `preflight`,
`trajectory`, `metadata`, `userChannels`, `cells`, `appearance`, and `total`.
Normal output is unchanged when timing is off. Reads may use the operating-system
cache; these times do not establish cold-storage throughput.


Run `python3 diagnostics/run-tests.py` from the repository root in the **system
terminal** to prepare and run the checks automatically. Send back the `.tar.gz`
file named at the end. See [diagnostic instructions](docs/verification.md#run-the-local-checks)
for selecting a VMD executable or recording a failure with your loaded scene.

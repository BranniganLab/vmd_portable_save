# Portable VMD full configurations

Save and load portable VMD scenes with molecular trajectories, periodic cells,
representations, camera settings, custom colors, materials, and display settings.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool and create a full configuration directory from the current view.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/outputdir}
   ```

2. Load the saved directory as a full configuration in VMD. A new VMD session is recommended, but usually not required. 

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_load {/path/to/inputdir}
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

**Save**

```text
portable_save outputdir [options]
portable_save -list
```

**Load**

```text
portable_load inputdir [options]
portable_load inputdir -list
portable_load -list
portable_load -view viewID
```

The first selected view opens on load. Any included topology is loaded
automatically, followed by the exported live trajectory. The loading VMD build
must have the corresponding readers. Version 3 stores user channels in compact
frame records and omits the channel file for all-zero molecules. Periodic cells
have their own binary file. The loader also reads version 2 configuration
directories. Missing or mixed source
trajectory formats select DCD and report the fallback. Use `-validate 1` to check
the staged trajectory in a separate VMD process before publication.

By default, saving retains only each molecule's displayed frame. In the
**VMD Tk Console**, these commands are equivalent:

```tcl
portable_save outputdir
portable_save outputdir -frame now
```

The displayed frame is still written as a one-frame coordinate file. Loading
requires no special option. With multiple saved views, their frame references
all point to this retained frame; their original trajectory frames are omitted.
Frame selection uses optional flags in the **VMD Tk Console**:

```tcl
portable_save outputdir -all              ;# all frames
portable_save outputdir -frame now        ;# displayed frame (the default)
portable_save outputdir -frame $f         ;# one frame by zero-based index
portable_save outputdir -beg 10 -end 100    ;# inclusive range
portable_save outputdir -all -skip 10       ;# frames 0, 10, 20, ...
portable_save outputdir -beg 10 -end 100 -skip 5
```

Supplying `-all`, `-beg`, `-end`, or `-skip` selects trajectory export;
`-skip` alone samples all frames. `-frame` selects a single frame.

`-beg` defaults to `0`; `-end` defaults to `last`; `-skip` defaults to `1`.
`-skip` is a positive stride, matching VMD trajectory writing: `-skip 2` writes
every other frame, starting at `-beg`. Explicit indices must exist in
every included molecule that has coordinates. `-all`, `-frame`, and a `-beg`/`-end`
range are mutually exclusive. Saved view indices are rebased to the retained
range; views select the nearest retained frame, with ties going to the later frame.

To migrate a version 1 full configuration, open it with its included loader
and save it with the updated tool to a new configuration directory.

## Options

**Save**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | No value | — | Lists available view IDs and notes. Use without an output directory. Add `-result dict` for structured output. Creates no files. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `0` or `1` | `0` | Accepts new or empty directories. `1` also permits replacing a version 2 or 3 configuration directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | See frame selection above | `-frame now` | Selects exported coordinates, user channels, and periodic cells together. |
| `-validate` | `0` or `1` | `0` | With `1`, reads back the staged trajectories and checks atom counts, frame counts, and coordinates before publication. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

A molecule ID may appear in only one topology option. `auto` searches VMD's
loaded file list. Graphical VMD can prompt for a file if autodiscovery fails.

**Load**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | No value | — | Lists views in `inputdir` without loading molecules. Without a directory, lists views in the active full configuration. Add `-result dict` for structured output. |
| `-view` | One view ID | Full configuration's initial view | Chooses the view to open. Without a directory, switches the active full configuration's view using its existing molecules. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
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

1. Set the load policy and capture the result.

   ```tcl
   set result [portable_load {/path/to/inputdir} -compatibility best-effort -result dict]
   ```

2. Inspect the diagnostics for omissions.

   ```tcl
   dict get $result diagnostics
   ```

See the [verification report](docs/verification.md) for tested versions,
known gaps, and system-terminal test commands. The
[version 3 channel encoding](docs/channel-encoding.md) describes the compact records. The
[version 2 file format](docs/configuration-format-v2.md) describes the base directory layout.

## Diagnostics

Run `python3 diagnostics/run-tests.py` from the repository root in the **system
terminal** to prepare and run the checks automatically. Send back the `.tar.gz`
file named at the end. See [diagnostic instructions](docs/verification.md#run-the-local-checks)
for selecting a VMD executable or recording a failure with your loaded scene.

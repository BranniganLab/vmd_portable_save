# Portable VMD scenes

`portable_save` writes the molecular data and visualization settings for a VMD
scene to a self-contained directory. The scene can include one or more views,
and you can restore it in another VMD session with `portable_load`. You should
be able to move and restore the scene without editing hardcoded paths, saving
custom materials, colors, or other display preferences separately, or reapplying
coordinate transformations.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool, then run `portable_save` to generate a directory containing
   all files needed for the current frame of the current view. In this example,
   `portable_save` writes the files to the `figure_4` directory.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/results/figure_4}
   ```

   To save the whole trajectory (all loaded frames), use `-all`.

   ```tcl
   portable_save {/path/to/results/figure_4} -all
   ```

2. Load the saved scene from the same directory. A fresh VMD session is
   recommended. In most cases, you can also load into the current session.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_load {/path/to/results/figure_4}
   ```

   **Alternative loading method:** To load `figure_4` directly, run this
   command in the VMD Tk Console:

   ```tcl
   source {/path/to/results/figure_4/load.tcl}
   ```

Keep the files together in their directory when moving or sharing a saved scene.

## ViewMaster integration

ViewMaster is a VMD plugin for saving and recalling different views of the
molecules in a session. A *view* records how those molecules appear: their
orientation and zoom, which molecules are visible, which representations and
colors are used, and which trajectory frame each molecule displays. For
example, two views of the same frame might show the entire protein as a
cartoon and a close-up of its binding site as licorice.

Integration between `vmd_portable_save` and ViewMaster is currently only on the
backend; `vmd_portable_save` is not yet integrated into the ViewMaster GUI.
However, if you create multiple views in the ViewMaster GUI, you can save all
of them with `vmd_portable_save`, and access them again when you reload. This
can be particularly desirable if you are saving the trajectory in the bundle
because each bundle can get large.

### Save views from ViewMaster

1. In the VMD session containing your saved ViewMaster views, run these commands
   in the **VMD Tk Console** to list the available view IDs.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save -list
   ```

2. Run one of the following commands.

   **All views**

   ```tcl
   portable_save {/path/to/results/figure_4} -views all
   ```

   `-views all` includes the current view and the saved views shown by
   `portable_save -list`. Both commands skip incomplete ViewMaster entries.

   **Selected views in the requested order**

   ```tcl
   portable_save {/path/to/results/figure_4} -views {viewmaster:3 viewmaster:1}
   ```

3. If `portable_save` cannot tell which loaded molecules correspond to those
   in a saved ViewMaster view, it opens the **Match molecules for saved view**
   dialog. Select each saved molecule in turn. Use its saved frame, drawing
   styles, and atom selections to identify the corresponding molecule in VMD,
   then choose that molecule by ID and name. Click **Confirm** to continue or
   **Cancel** to abort the save.

### Load and switch between exported views

1. In the **VMD Tk Console**, load the saved scene and list its view IDs.

   ```tcl
   portable_load {/path/to/results/figure_4}
   portable_load -list
   ```

2. Pass an ID from that list to `portable_load -view`.

   ```tcl
   portable_load -view viewmaster:1
   ```

## Command reference

All commands should be run in the **VMD Tk Console**.

For help with saving, use `portable_save -help`. For help with loading, use
`portable_load -help`. Running either command with no arguments also shows its help.

### Save

**Examples**

| What you want to do | Command |
| --- | --- |
| Save the current view and each molecule's displayed frame in the `figure_4` directory. | `portable_save results/figure_4` |
| Check which views you can include before saving. This lists their IDs and notes without writing files. | `portable_save -list` |

**Save options**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | — | — | Lists available view IDs and notes. Use without an output directory. Add `-result dict` for structured output. Creates no files. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `on` or `off` | `off` | Accepts new or empty directories. `on` also permits replacing a version 2 or 3 scene directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | [Frame selection](#frame-selection) | `-frame now` | Selects exported coordinates, user channels, and periodic cells together. |
| `-timing` | `on` or `off` | `off` | Reports save stage timings. |
| `-validate` | `on` or `off` | `off` | With `on`, reads back the staged trajectories and checks atom counts, frame counts, and coordinates before publication. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

`-overwrite`, `-validate`, and `-timing` also accept Tcl boolean values such as
`true`/`false`, `yes`/`no`, and `1`/`0`.

A molecule ID may appear in only one topology option. `auto` searches VMD's
loaded file list. Graphical VMD can prompt for a file if autodiscovery fails.

#### Frame selection

**Examples**

| Frames to save | Command |
| --- | --- |
| The whole loaded trajectory | `portable_save results/figure_4 -all` |
| Only frame 10 (frame numbers start at 0) | `portable_save results/figure_4 -frame 10` |
| Every frame from 10 through 100 | `portable_save results/figure_4 -beg 10 -end 100` |
| Every fifth frame from 10 through 100 | `portable_save results/figure_4 -beg 10 -end 100 -skip 5` |

#### Save with a topology file

**Example — Include the PSF used to load molecule 0**

```tcl
portable_save {/path/to/results/figure_4} -psf {0 auto}
```

**Example — Supply an AMBER topology file for molecule 0**

```tcl
portable_save {/path/to/results/figure_4} -topology {0 {/path/to/system.prmtop}}
```

### Load

**Examples**

| What you want to do | Command |
| --- | --- |
| Open the saved configuration in its initial view. | `portable_load results/figure_4` |
| Inspect the views in a configuration directory before loading its molecules. | `portable_load results/figure_4 -list` |
| Find the IDs of the views in the configuration you already loaded. | `portable_load -list` |
| Switch to a listed view using the molecules already loaded. In this example its ID is `viewmaster:1`. | `portable_load -view viewmaster:1` |

**Load options**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | — | — | Lists views in `input_path` without loading molecules. Without a directory, lists views in the active scene. Add `-result dict` for structured output. |
| `-view` | One view ID | Saved scene's initial view | Chooses the view to open. Without a directory, switches the active scene's view using its existing molecules. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-timing` | `on` or `off` | `off` | Reports load stage timings. Requires an input directory. |
| `-compatibility` | `strict` or `best-effort` | `strict` | Controls compatibility checks when loading a directory. Best effort reports visual omissions in `diagnostics`. |

Required molecular data must pass validation under either policy.

#### Load in best-effort mode

Message output identifies each skipped visual setting,
for example: `Warning: Skipped color assignment Name G: Unable to change color name`.
Structured diagnostics retain separate `subject`, `action`, and `message` fields.
Loading creates missing color-category entries with their saved colors in either
compatibility mode. Molecule-name assignments remain limited to imported molecules.

The current view preserves the session-wide RGB color ramp, including entries
changed directly by plugins such as Blobulator. Loading restores the ramp after
setting the color scale. Historical ViewMaster views and older configuration
directories may have only the scale settings. A ramp size mismatch fails in
strict mode and is reported as an omission in best-effort mode.

**Example — Load a configuration and check which visual settings were skipped**

1. Set the load policy and capture the result.

   ```tcl
   set result [portable_load {/path/to/results/figure_4} -compatibility best-effort -result dict]
   ```

2. Inspect the diagnostics for omissions.

   ```tcl
   dict get $result diagnostics
   ```

## Scene data and display settings

Saving warns when a selected view contains volumetric data or representations
that require volumetric or orbital data. The configuration preserves supported
molecular data and representations and omits each dependent representation in
full, including representations colored by volume. With `-result dict`, the
warnings are available in `diagnostics`.

### Custom graphics

Saving preserves replayable Tcl graphics and their styling in draw order,
including graphics-only molecules. The graphics are shared across views.
Loading uses each saved view's visibility and transforms, with the live state
at save time as a fallback for graphics added after a historical view. Saving
reports graphics that VMD cannot describe with replayable arguments, such as
sphere tubes on VMD 1.9.4a57.

### Labels and measurements

The configuration stores atom labels and bond, angle, and dihedral measurements
as shared scene state. Loading restores their visibility, text offsets, and
atom label formats, including labels that reference multiple molecules.
Saving reports omitted spring labels and labels that reference deleted molecules.

### OpenGL viewport and axes

Loading a full configuration restores the axes location and the saved OpenGL
viewport width and height. The window system may constrain the realized size
and aspect ratio. These settings apply to the whole VMD session, including when
you load into an occupied workspace. Older configuration directories without
these fields retain the receiving session's axes location and viewport size.

Full configurations also restore the stage location, size, and panel count,
stereo mode and eye swap, culling, render mode, FPS overlay, and label text size
and thickness. These settings apply to all views in the configuration. If the
receiving VMD cannot apply a saved visual setting, strict mode reports an error
and best-effort mode reports the omission and continues.

See the [runtime file layout](docs/refactoring-contracts.md#consolidated-runtime-layout)
for implementation organization.

See the [verification report](docs/verification.md) for tested versions,
known gaps, and system-terminal test commands. The
[version 3 channel encoding](docs/channel-encoding.md) describes the compact records. The
[version 2 file format](docs/configuration-format-v2.md) describes the base directory layout.

## Recommended ViewMaster patch

Applying [viewmaster-vmd2.patch](viewmaster-vmd2.patch) is recommended for
ViewMaster users. It prevents a failed thumbnail capture from leaving an
incomplete view and fixes molecule tracking around incomplete entries and
molecule deletion.

1. In the **VMD Tk Console**, load ViewMaster.

   ```tcl
   package require ViewMaster
   ```

2. In the same console, save the ViewMaster directory in a variable.

   ```tcl
   set viewmasterDir "$env(VMDDIR)/plugins/noarch/tcl/viewmaster[package present ViewMaster]"
   ```

3. Set the path to your copy of the patch.

   ```tcl
   set patchFile {/path/to/vmd_portable_save/viewmaster-vmd2.patch}
   ```

4. Check that the patch applies cleanly to the installed script.

   ```tcl
   exec patch -d $viewmasterDir --dry-run viewmaster.tcl < $patchFile
   ```

5. If the check succeeds, apply the patch.

   ```tcl
   exec patch -d $viewmasterDir viewmaster.tcl < $patchFile
   ```

6. Restart VMD to use the patched ViewMaster.

## Diagnostics

Run these timing commands in the **VMD Tk Console**. With `-result dict`,
both commands return millisecond values in the `timings` dictionary.

**Save timings**

```tcl
portable_save results/figure_4 -all -timing on
```

Timings cover trajectory writing, user-channel processing, periodic-cell capture,
and the total save across all included molecules. With `-validate on`, they also
include reference-coordinate capture and the validation process. Validation times
are zero when validation is off. Total time includes other save work, so it may
exceed the sum of the reported stages. These are elapsed times, including buffered
writes; they do not measure how long data takes to reach physical storage.

Save timing fields are `trajectory`, `userChannels`, `cells`,
`validationReference`, `validation`, and `total`. Save timings are omitted
from the scene directory.

**Load timings**

```tcl
portable_load input_path -timing on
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
the remaining material settings. Saved scenes with nine-property materials remain supported.

XTC and TRR source trajectories are exported as DCD because VMD's XTC/TRR
plugins are read-only. The save result reports this format fallback. Export
uses the live molecule frames, including coordinate edits; original trajectory
files are not copied. Other writer failures still abort saving.

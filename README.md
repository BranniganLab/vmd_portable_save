# Portable VMD scenes

`portable_save` saves a Visual Molecular Dynamics (VMD) session as a self-
contained folder with molecular data, visualization settings, and one or more
saved views. Reopen the session later, move the folder to another directory or
computer, or share it with a collaborator. In VMD’s Tk Console, source the
included `load.tcl` to restore the scene without editing file paths or
locating the original input files.

**This is an alpha release.** It works well in our lab, and we’d love to know
how it works with your VMD scenes. Your testing and bug reports will help us
improve it. If something doesn’t work as described, please
[open a GitHub issue](https://github.com/BranniganLab/vmd_portable_save/issues/new)
with your VMD version, operating system, what you tried, and what happened.

This tool requires Tcl 8.6. VMD versions earlier than 1.9.4a57 are unsupported.

Volumetric data or representations that require volumetric or orbital data are
not currently supported and `portable_save` will issue a warning. The bundle
will still preserve supported molecular data and representations, but will
omit each dependent representation in full, including representations colored
by volume.

## Contents

- [Features](#features)
- [Installation](#installation)
- [Quick start](#quick-start)
- [ViewMaster integration](#viewmaster-integration)
  - [Save views from ViewMaster](#save-views-from-viewmaster)
  - [Load and switch between exported views](#load-and-switch-between-exported-views)
  - [Recommended ViewMaster patch](#recommended-viewmaster-patch)
- [Command reference](#command-reference)
  - [Saving](#saving)
  - [Loading](#loading)
- [Known display limitations](#known-display-limitations)
- [Technical references](#technical-references)
- [License](#license)

## Features

Save a complete VMD scene, including:

- All atoms in visible molecules, with their current coordinates, user values, and other atom properties
- Multiple trajectory frames, when selected
- Periodic cell information
- The current view and any selected ViewMaster views, including their molecular representations and camera settings
- Display preferences, including custom colors and materials
- Custom graphics, labels, and measurements

Reload a saved VMD scene without editing file paths, locating the original input files, or reapplying coordinate transformations.

Switch between saved views without reloading the molecules.

Load a configuration in best-effort mode when your version of VMD can’t restore every display setting.

## Installation

Download the repository from GitHub using **Code → Download ZIP**, then extract
it. You can also clone the repository. Keep the entire extracted or cloned
folder intact. `portable_save` uses the top-level `load.tcl` to generate the
loader included in each saved configuration.

Follow the [Quick start](#quick-start) in the VMD Tk Console.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool, then run `portable_save` to generate a directory containing
   all files needed for the current frame of the current view. In this example,
   the `results` directory must already exist. `portable_save` creates a new
   `figure_4` directory inside it.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/results/figure_4}
   ```

   To save the whole trajectory (all loaded frames), use `-all`.

   ```tcl
   portable_save {/path/to/results/figure_4_all} -all
   ```

2. Load the saved scene from the same directory. A fresh VMD session is
   recommended. In most cases, you can also load into the current session.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_load {/path/to/results/figure_4}
   ```

   **Alternative loading method:** You can use the `load.tcl`
   included in `figure_4`, even without `portable_save` installed. Run this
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
If you create multiple views in the ViewMaster GUI, you can save them together
with `vmd_portable_save` and switch between them after reloading. The views
share one copy of the molecular data. This matters for long trajectories.
For example, the coordinates alone for 100,000 atoms over 10,000 frames
take about 12 GB in a DCD file.

We recommend patching ViewMaster to prevent failed thumbnail captures from
leaving incomplete views and to fix molecule tracking after deletions.
See the [ViewMaster patch instructions](#recommended-viewmaster-patch).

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

### Recommended ViewMaster patch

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

## Command reference

All commands should be run in the **VMD Tk Console**.

### Saving

**Examples**

Show the available saving options and examples.

```tcl
portable_save -help
```

Save the current view and each molecule's displayed frame in `figure_4`.
Here, `results` is an existing parent directory you choose. The command
creates the `figure_4` configuration directory inside it.

```tcl
portable_save results/figure_4
```

Check which views you can include before saving. This lists their IDs and
notes without writing files.

```tcl
portable_save -list
```

##### Frame selection

XTC and TRR trajectories are saved as DCD files, including any coordinate
edits you made in VMD.

Save the whole loaded trajectory.

```tcl
portable_save results/figure_4 -all
```

Save only frame 10 (frame numbers start at 0).

```tcl
portable_save results/figure_4 -frame 10
```

Save every frame from 10 through 100.

```tcl
portable_save results/figure_4 -beg 10 -end 100
```

Save every fifth frame from 10 through 100.

```tcl
portable_save results/figure_4 -beg 10 -end 100 -skip 5
```

##### Save with a topology file

A regular save includes the atoms, bonds, and coordinates needed to reopen
your figure. Include the original topology file if you also need it for later
analysis, for example to look up the dihedrals defined in a PSF.
`portable_load` opens the included topology first, then restores the atoms,
bonds, and coordinates as they were in VMD when you saved.

Include the PSF used to load molecule 0.

```tcl
portable_save {/path/to/results/figure_4} -psf {0 auto}
```

Supply an AMBER topology file for molecule 0.

```tcl
portable_save {/path/to/results/figure_4} -topology {0 {/path/to/system.prmtop}}
```

For each molecule, use either `-psf` or `-topology`. Use `auto` to look for
the topology file among the files VMD loaded for that molecule. If VMD can't
find a match and you're using the GUI, it may ask you to choose the file.

**Options**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | — | — | Lists available view IDs and notes. Use without an output directory. Add `-result dict` for structured output. Creates no files. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `on` or `off` | `off` | Accepts new or empty directories. `on` also permits replacing a version 2 or 3 scene directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | [Frame selection](#frame-selection) | `-frame now` | Selects exported coordinates, user channels, and periodic cells together. |
| `-timing` | `on` or `off` | `off` | Reports [save stage timings](docs/verification.md#save-and-load-timings). |
| `-validate` | `on` or `off` | `off` | With `on`, reads back the staged trajectories and checks atom counts, frame counts, and coordinates before publication. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

### Loading

**Examples**

Show the available loading options and examples.

```tcl
portable_load -help
```

Open the saved configuration in its initial view.

```tcl
portable_load results/figure_4
```

Inspect the views in a configuration directory before loading its molecules.

```tcl
portable_load results/figure_4 -list
```

Find the IDs of the views in the configuration you already loaded.

```tcl
portable_load -list
```

Switch to a listed view using the molecules already loaded. In this example
its ID is `viewmaster:1`.

```tcl
portable_load -view viewmaster:1
```

#### Load in best-effort mode

By default, loading stops if VMD cannot restore a saved visual setting.
For example, a scene may use a custom color scale that your version of VMD
cannot reproduce.

**Example — Open the scene even if some colors or display settings differ**

```tcl
portable_load results/figure_4 -compatibility best-effort
```

VMD loads the molecular data, applies the settings it can restore, and prints
a warning in the Tk Console for each setting it skips. Loading still stops
if required molecular data is missing or invalid.

**Options**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-list` | — | — | Lists views in `input_path` without loading molecules. Without a directory, lists views in the active scene. Add `-result dict` for structured output. |
| `-view` | One view ID | Saved scene's initial view | Chooses the view to open. Without a directory, switches the active scene's view using its existing molecules. |
| `-result` | `message` or `dict` | `message` | Returns a readable confirmation, or structured data for scripts. |
| `-timing` | `on` or `off` | `off` | Reports [load stage timings](docs/verification.md#save-and-load-timings). Requires an input directory. |
| `-compatibility` | `strict` or `best-effort` | `strict` | Controls compatibility checks when loading a directory. Best effort reports visual omissions in `diagnostics`. |

## Known display limitations

- Saving omits volumetric data and any representation that needs volumetric
  or orbital data, including representations colored by volume.
- VMD 1.9.4a57 cannot recreate sphere tubes. If a drawing cannot be saved,
  `portable_save` warns you.
- Saving omits spring labels and labels that refer to deleted molecules.
- Custom drawings and labels are shared across saved views. A drawing added
  after you created a ViewMaster view can appear when you reopen that view.
- Loading into an existing session changes display settings such as the axes
  location for every molecule already on screen. Your window manager may also
  limit the restored viewport size, changing the figure's aspect ratio.

## Technical references

### Repository structure

- [`portable_save.tcl`](portable_save.tcl) registers the save and load commands in VMD.
- [`load.tcl`](load.tcl) provides the startup code for the standalone loader.
- [`lib/`](lib/) contains the save and load workflows, configuration format,
  validation, and ViewMaster integration.
- [`tests/`](tests/) contains integration checks and their fixtures.
- [`diagnostics/`](diagnostics/) contains the test runner and troubleshooting tools.
- [`docs/`](docs/) contains format, architecture, and verification references.
  [`docs/history/`](docs/history/) contains earlier specifications and development notes.
- [`viewmaster-vmd2.patch`](viewmaster-vmd2.patch) is the optional patch for ViewMaster.

### Implementation and verification

See the [runtime file layout](docs/runtime-layout.md)
for implementation organization and the [sequence diagram](docs/save-load-sequence.md)
for the save and load workflow. Earlier specifications, implementation plans,
and refactoring notes are in [development history](docs/history/).

See the [verification report](docs/verification.md) for tested versions,
known gaps, and system-terminal test commands.

- [Files in a saved configuration](docs/configuration-format-v2.md) explains
  what gets written to the directory and what each file contains.
- [How per-atom user values are stored](docs/channel-encoding.md) explains
  how the tool records VMD's `user`, `user2`, `user3`, and `user4` values
  for each frame.

## License

The project's original code is licensed under [GPL-3.0-only](LICENSE).
The optional ViewMaster patch is distributed under CC BY-SA 2.0.
See the [patch license and attribution](viewmaster-vmd2.patch.license).

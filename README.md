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
  - [Recommended ViewMaster patch](#recommended-viewmaster-patch)
- [GUI](#gui)
  - [Save a bundle](#save-a-bundle)
  - [Load a bundle](#load-a-bundle)
- [VMD Tk Console](#vmd-tk-console)
  - [Quick start](#quick-start)
  - [Save views from ViewMaster](#save-views-from-viewmaster)
  - [Load and switch between exported views](#load-and-switch-between-exported-views)
  - [Save command reference](#save-command-reference)
  - [Load command reference](#load-command-reference)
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

Load a scene in best-effort mode when your version of VMD can’t restore every display setting.

## Installation

Paste into the **system terminal** to download and install Portable Save.

```sh
git clone https://github.com/BranniganLab/vmd_portable_save.git &&
cd vmd_portable_save &&
tclsh install.tcl
```

Restart VMD. To update an existing checkout, run this from its root in the
**system terminal**, then restart VMD.

```sh
git pull && tclsh install.tcl
```

**Graphical installer · VMD Tk Console**

```tcl
source {/path/to/vmd_portable_save/install.tcl}
```

Select **Standard**, click **Install / Update**, and restart VMD.

<details>
<summary>Other installer commands</summary>

Run each command from the checkout root in the **system terminal**.

| Action | Command |
| --- | --- |
| Check installation status | `tclsh install.tcl -status` |
| Use the current checkout for development | `tclsh install.tcl -developer` |
| Uninstall | `tclsh install.tcl -uninstall` |

Restart VMD after changing modes or uninstalling. In the **VMD Tk Console**,
you can also run the installer without opening the dialog.

```tcl
source {/path/to/vmd_portable_save/installer.tcl}
portable_install
```

`portable_install` accepts the same options as the terminal installer.

</details>

<details>
<summary>Startup files and cleanup</summary>

- The installer backs up the user startup file (`.vmdrc` on macOS and Unix,
  `vmd.rc` on Windows). VMD gives a startup file in its working directory
  precedence.
- If your startup file is a symbolic link, add the `source` command below to
  the linked file.
- If the installer reports a lock, check that no other installer is running
  before removing the lock file named in the error.
- To reclaim disk space, close all VMD sessions and check the installation
  status. You can remove unused `runtime-*` directories from
  `~/.vmd/vmd_portable_save`. Keep the registered copy and any local changes
  you want to preserve.

</details>

**Use without installing · VMD Tk Console**

```tcl
source {/path/to/vmd_portable_save/portable_save.tcl}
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

## GUI

ViewMaster is a VMD plugin for saving and recalling different views of the
molecules in a session. A *view* records how those molecules appear: their
orientation and zoom, which molecules are visible, which representations and
colors are used, and which trajectory frame each molecule displays. For
example, two views of the same frame might show the entire protein as a
cartoon and a close-up of its binding site as licorice.

### Save a bundle

With ViewMaster 2.6 open, choose **File → Save Bundle…** to save its views in
display order. The bundle opens as the scene appeared when you saved it.
When available, a thumbnail of the opening display appears in the bundle preview. The opening display adds no editable ViewMaster entry. To export a subset of views, see [Save views from the Tk Console](#save-views-from-viewmaster).
ViewMaster autosave continues to manage its native session file separately.

The molecule table controls the molecular data included in the bundle.
Under **Update**, **Data + views** exports the selected frames and topology. **Views only** keeps the
previously saved data for an associated molecule, including its original
coordinates. **Retain** and **Remove** apply to molecules present only in the
bundle. Removal lists affected views before confirmation. If a view needs a
frame unavailable for reuse, the dialog offers to switch that molecule to **Data + views**.
For a new destination, the dialog requires **Data + views** for loaded molecules.
Returning to the associated bundle restores any **Views only** choices.
**Reset** restores save options for the selected source and keeps the destination.
If a loaded molecule falls outside the exported views, the table shows whether
its previously saved data will be kept or whether its data will be left out.
To remove stored data for that molecule, unload it and choose **Remove** on its
bundle row.

Keep bundle files unchanged outside the current VMD session. External edits
and concurrent updates from multiple sessions are unsupported. Portable Save
checks for changes but cannot detect every edit. If it detects a change,
reload the bundle before updating it, or save the live scene to a new directory.
The new scene will omit data available only in the changed bundle.

Replacing an editable view in ViewMaster uses the replacement’s molecule
membership on the next save. Unloaded molecules can still be retained as
molecular data in the bundle. If adding or deleting molecules changes which
molecules a saved view displays, Portable Save omits its outdated thumbnail.
Retaining a deleted molecule can preserve the original view and thumbnail.

Retained views keep the materials and selection macros they use, including
nested macros. Retained graphics also keep their materials. If a required name
has a different definition in VMD, saving stops before replacement. Resolve
the naming conflict or restore the stored definition and retry.

The size summary below the
molecule table updates as you change the destination and save options. When
trajectory validation is enabled, its temporary space estimate appears beside
the validation checkbox.

The optional **Note** field applies to the whole scene. If an older bundle has
a title and description, the dialog combines them into the note.

### Load a bundle

Use **File → Load Bundle…** in an empty VMD session. The preview shows the
note, molecules, views and available thumbnails. Loading restores
all saved ViewMaster entries for editing. The live opening view has no separate
ViewMaster entry. Cancellation takes effect at the next safe point, which can
be after a native trajectory read or write completes.

Keep trajectories stable during saving and loading. If you delete frames during
a **Views only** save, the save stops. Use **Data + views** to establish a new
frame mapping. If loading detects a replaced bundle or reindexed frames, it
rolls back the load. Retry once the source is stable.

We recommend patching ViewMaster to prevent failed thumbnail captures from
leaving incomplete views and to fix molecule tracking after deletions.
See the [ViewMaster patch instructions](#recommended-viewmaster-patch).

## VMD Tk Console

### Quick start

Run these commands in the VMD Tk Console.

1. Run `portable_save` to save the current frame of the current view. The
   `results` directory must already exist. `portable_save` creates
   `figure_4` inside it.

   ```tcl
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

Appending frames preserves cached view indices. After deleting frames or
unloading a mapped molecule, reload the bundle before using
`portable_load -view` or `portable_view show`. You can still list saved views.

Existing bundles keep their embedded loader until you save them again. Use
the updated `portable_load` command for these checks when opening older bundles.

### Save command reference

**Examples**

Show the available saving options and examples.

```tcl
portable_save -help
```

Save the current view and each molecule's displayed frame in `figure_4`.
Here, `results` is an existing parent directory you choose. The command
creates the `figure_4` bundle directory inside it.

```tcl
portable_save results/figure_4
```

Check which views you can include before saving. This lists their IDs and
notes without writing files.

```tcl
portable_save -list
```

#### Frame selection

XTC and TRR trajectories are saved as DCD files, including any coordinate
edits you made in VMD.

Save the whole loaded trajectory.

```tcl
portable_save results/figure_4 -all
```

Add frame 10 to the frames required by the selected views. Frame numbers start at 0.

```tcl
portable_save results/figure_4 -frame 10
```

Add every frame from 10 through 100 to the required frames.

```tcl
portable_save results/figure_4 -beg 10 -end 100
```

Add every fifth frame from 10 through 100 to the required frames.

```tcl
portable_save results/figure_4 -beg 10 -end 100 -skip 5
```

#### Save with a topology file

A regular save includes the atoms, bonds, and coordinates needed to reopen
your figure. A unique supported topology recorded by VMD is included by default. You can also set the topology explicitly for later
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
| `-overwrite` | `on` or `off` | `off` | Accepts new or empty directories. `on` also permits replacing a version 2, 3 or 4 bundle directory containing exactly the expected files. |
| `-all`, `-frame`, `-beg`, `-end`, `-skip` | [Frame selection](#frame-selection) | Required view frames | Adds requested frames to those required by included views. Coordinates, user channels and periodic cells stay aligned. |
| `-frames` | Dictionary from live molecule IDs to frame option lists | Empty | Override global frame options. Use an empty list for required view frames only. |
| `-autotopology` | `on` or `off` | `on` | Include a unique readable topology when detected. Use `-topology {0 none}` to exclude molecule 0. |
| `-title`, `-description` | Text | Existing metadata when associated | Set or clear scene metadata. |
| `-molecules` | Flag | — | List associated bundle IDs and corresponding live molecule IDs. |
| `-reuse`, `-retain`, `-remove` | Lists of molecule IDs | — | Reuse live IDs or retain/remove bundle-only IDs. Bundle-only molecules default to Retain for an associated save. |
| `-from` | Bundle directory | Inferred from the session | Choose an associated source when saving an independent copy. |
| `-estimate` | Flag | — | Estimate disk use without writing. The destination is optional. |
| `-timing` | `on` or `off` | `off` | Reports [save stage timings](docs/verification.md#save-and-load-timings). |
| `-validate` | `on` or `off` | `off` | With `on`, reads back newly exported trajectories and checks atom counts, frame counts, and coordinates before publication. The save report lists reused trajectories skipped by coordinate readback. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

For example, in the **VMD Tk Console**, reuse molecule 0 when updating an
associated bundle and export new data for the other included live molecules.

```tcl
portable_save results/figure_4 -molecules
portable_save results/figure_4 -views all -estimate -reuse {0}
portable_save results/figure_4 -views all -overwrite on -reuse {0}
```

### Load command reference

**Examples**

Show the available loading options and examples.

```tcl
portable_load -help
```

Open the saved bundle in its initial view.

```tcl
portable_load results/figure_4
```

Inspect the views in a bundle directory before loading its molecules.

```tcl
portable_load results/figure_4 -list
```

Find the IDs of the views in the scene you already loaded.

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
| `-viewmaster` | `on` or `off` | `off` | Restore editable ViewMaster views in an empty graphical session with the integration loaded. |
| `-compatibility` | `strict` or `best-effort` | `strict` | Controls compatibility checks when loading a directory. Best effort reports visual omissions in `diagnostics`. |

## Known display limitations

- ViewMaster does not record per-representation clipping planes in saved views.
  The bundle preserves those settings for the current display.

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
- [`lib/`](lib/) contains the save and load workflows, bundle format,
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

- [Bundle format version 4](docs/bundle-format-v4.md) describes metadata, thumbnails and reused molecular data.
- [Files in a saved bundle](docs/configuration-format-v2.md) explains
  what gets written to the directory and what each file contains.
- [How per-atom user values are stored](docs/channel-encoding.md) explains
  how the tool records VMD's `user`, `user2`, `user3`, and `user4` values
  for each frame.

## License

The project's original code is licensed under [GPL-3.0-only](LICENSE).
The optional ViewMaster patch is distributed under CC BY-SA 2.0.
See the [patch license and attribution](viewmaster-vmd2.patch.license).

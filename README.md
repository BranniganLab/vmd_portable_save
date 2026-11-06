# Portable VMD snapshots

Save a VMD scene as a directory you can move and open in another VMD session.
The bundle includes molecular trajectories, periodic cells, representations,
camera settings, custom colors, materials, and other scene display settings.
VMD can load the saved scene using the files inside the bundle.

## Save

1. Download or clone this repository. Load your molecules in graphical VMD
   and open the Tk Console.
2. Replace `/path/to/vmd_portable_save` with the folder containing
   `portable_save.tcl`. Replace `/path/to/my-snapshot` with a new or empty
   directory in an existing writable parent. Keep the braces around paths,
   especially if they contain spaces.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/my-snapshot}
   ```

   The result includes the absolute directory path. You can move the entire
   directory after saving. Choose a new name for each save, or use
   `-overwrite 1` to replace an existing recognized bundle.

### Save multiple views

Open ViewMaster before sourcing `portable_save.tcl`. Run `portable_save_views`
to list the current view and saved view IDs. Save everything or name saved
views in the order you want them to appear:

```tcl
portable_save {/path/to/all-views} -views all
portable_save {/path/to/selected-views} -views {viewmaster:3 viewmaster:1}
```

Replace the example IDs with IDs from your list. The bundle opens on its first
view. With `all`, that is the current view.

If VMD opens a mapping dialog during save, select each saved slot on the left
and match it to a loaded molecule by ID and name. The saved frame, styles, and
selections help you identify the slot. Confirm checks assignments and frames.
Cancel stops the save. A bundle opens without a mapping dialog.

## Load

In a fresh VMD session, open the Tk Console and source `load.tcl` inside the
bundle. Use its current path if you moved it.

```tcl
source {/path/to/my-snapshot/load.tcl}
```

You can also load into a session with molecules already open. VMD keeps those
molecules and warns that global appearance may change.

For a bundle with multiple views, list the available IDs and open one:

```tcl
portable_view list
portable_view show viewmaster:1
```

### Load with an optional topology file

The core atom and bond records are sufficient for ordinary loading. To have VMD load an original topology file
as the base, include it when saving. Pass a dictionary keyed by the live
molecule IDs shown in VMD. Replace `0` with the ID of the molecule you want
to match to the topology file:

```tcl
portable_save {/path/to/psf-snapshot} -psf {0 auto}
portable_save {/path/to/amber-snapshot} -topology {0 {/path/to/system.prmtop}}
```

`auto` looks at VMD's loaded file list. If it cannot select a readable file,
graphical VMD can ask for one. Supported topology types are PSF, AMBER
`.prmtop` and `.parm7`, and GROMACS `.tpr` where the VMD build has that reader.
The bundle stores a copy of the topology and uses the captured VMD trajectory
on load.

### Load in best-effort mode

Strict load is the default. If it reports an unavailable visual capability,
you can explicitly request best effort:

```tcl
set portable_load_policy best-effort
try {
    source {/path/to/my-snapshot/load.tcl}
} finally {
    unset portable_load_policy
}
```

Inspect the load result's `diagnostics` for omissions. Required molecular
data must pass validation under either policy.

## Compatibility and tests

See the [verification report](docs/verification.md) for tested versions,
known gaps, and a copy-and-paste Terminal test. See the
[bundle format](docs/bundle-format-v1.md) for the full command reference.

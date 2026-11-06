# Portable VMD snapshots

Save a VMD scene as a directory you can move and open in another VMD session.
The snapshot includes molecular trajectories, periodic cells, representations,
camera settings, custom colors, materials, and other scene display settings.
VMD can load the saved scene using the files inside the snapshot.

## Save

In the VMD Tk Console, use `portable_save` to create a snapshot directory
from the current view.

```tcl
source {/path/to/vmd_portable_save/portable_save.tcl}
portable_save {/path/to/outputdir}
```

An existing empty directory is also accepted. Use `-overwrite 1` to replace
a directory created by `portable_save`.

### Save multiple views

1. Open ViewMaster, then source `portable_save.tcl` in the VMD Tk Console.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   ```

2. Run `portable_save_views` to list view IDs.
3. Run one of the following commands.

   **All views**

   ```tcl
   portable_save {/path/to/outputdir} -views all
   ```

   **Selected views**. Pass saved IDs in the order you want them to load.

   ```tcl
   portable_save {/path/to/outputdir} -views {viewmaster:3 viewmaster:1}
   ```

   The first selected view opens on load. With `all`, the current view opens first.

4. If the mapping dialog opens, use each slot’s saved frame, styles, and
   selections to match it to a loaded molecule. Click **Confirm** to continue
   or **Cancel** to abort the save.

## Load

Source the snapshot’s `load.tcl` in the VMD Tk Console.

```tcl
source {/path/to/outputdir/load.tcl}
```

You can also load into a session with molecules already open. VMD keeps those
molecules and warns that global appearance may change.

For a snapshot with multiple views, list the available IDs and open one:

```tcl
portable_view list
portable_view show viewmaster:1
```

### Load with an optional topology file

To load from a included topology base, select the topology at save time.
Both options take a dictionary keyed by live VMD molecule ID.

```tcl
portable_save {/path/to/psf-snapshot} -psf {0 auto}
portable_save {/path/to/amber-snapshot} -topology {0 {/path/to/system.prmtop}}
```

`auto` looks at VMD's loaded file list. If it cannot select a readable file,
graphical VMD can ask for one. Supported topology types are PSF, AMBER
`.prmtop` and `.parm7`, and GROMACS `.tpr` where the VMD build has that reader.
The snapshot stores a copy of the topology and uses the captured VMD trajectory
on load.

### Load in best-effort mode

Strict load is the default. If it reports an unavailable visual capability,
you can explicitly request best effort:

```tcl
set portable_load_policy best-effort
try {
    source {/path/to/outputdir/load.tcl}
} finally {
    unset portable_load_policy
}
```

Inspect the load result's `diagnostics` for omissions. Required molecular
data must pass validation under either policy.

## Compatibility and tests

See the [verification report](docs/verification.md) for tested versions,
known gaps, and test commands to run in your system terminal. See the
[snapshot file format](docs/bundle-format-v1.md) for the full command reference.

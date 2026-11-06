# Portable VMD snapshots

Save and load portable VMD scenes with molecular trajectories, periodic cells,
representations, camera settings, custom colors, materials, and display settings.

## Quick start

Run these commands in the VMD Tk Console.

1. Source the tool and create a snapshot directory from the current view.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save {/path/to/outputdir}
   ```

2. Load the snapshot in VMD.

   ```tcl
   source {/path/to/outputdir/load.tcl}
   ```

   Existing molecules are retained. Global appearance may change.

## Command syntax

**Save**

```text
portable_save outputdir ?-views selection? ?-overwrite 0|1? ?-psf moleculeMap? ?-topology moleculeMap?
portable_save_views
```

**Load**

```tcl
source {/path/to/outputdir/load.tcl}
portable_view list
portable_view show viewID
```

The first selected view opens on load. Any included topology is loaded
automatically, followed by the captured trajectory. The loading VMD build
must have the corresponding topology reader.

## Options

**Save**

| Option | Values | Default | Effect |
| --- | --- | --- | --- |
| `-views` | `current`, `all`, or an ordered list of saved ViewMaster IDs | `current` | Selects views. `all` includes the current view first. |
| `-overwrite` | `0` or `1` | `0` | Accepts new or empty directories. `1` also permits replacing a snapshot directory containing exactly the expected files. |
| `-psf` | Dictionary mapping live VMD molecule IDs to `auto` or absolute PSF paths | Empty dictionary | Includes PSF files as topology bases. |
| `-topology` | Dictionary mapping live VMD molecule IDs to `auto` or absolute topology paths | Empty dictionary | Includes PSF, AMBER `.prmtop` or `.parm7`, or GROMACS `.tpr` files as topology bases. |

A molecule ID may appear in only one topology option. `auto` searches VMD's
loaded file list. Graphical VMD can prompt for a file if autodiscovery fails.

**Load**

Set the Tcl variable below before sourcing `load.tcl`.

| Variable | Values | Default | Effect |
| --- | --- | --- | --- |
| `portable_load_policy` | `strict` or `best-effort` | `strict` | Strict mode rejects detected unsupported visual capabilities. Best effort reports visual omissions in the load result's `diagnostics`. |

Required molecular data must pass validation under either policy.

## Examples

Run these examples in the VMD Tk Console.

### Save multiple views

1. Open ViewMaster, then source the tool and list saved view IDs.

   ```tcl
   source {/path/to/vmd_portable_save/portable_save.tcl}
   portable_save_views
   ```

2. Run one of the following commands.

   **All views**

   ```tcl
   portable_save {/path/to/outputdir} -views all
   ```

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

1. Load the snapshot and list its view IDs.

   ```tcl
   source {/path/to/outputdir/load.tcl}
   portable_view list
   ```

2. Pass an ID from that list to `portable_view show`.

   ```tcl
   portable_view show viewmaster:1
   ```

### Load in best-effort mode

1. Set the load policy and capture the result.

   ```tcl
   set portable_load_policy best-effort
   try {
       set result [source {/path/to/outputdir/load.tcl}]
   } finally {
       unset portable_load_policy
   }
   ```

2. Inspect the diagnostics for omissions.

   ```tcl
   dict get $result diagnostics
   ```

See the [verification report](docs/verification.md) for tested versions,
known gaps, and system-terminal test commands. The
[snapshot file format](docs/bundle-format-v1.md) provides the full command reference.

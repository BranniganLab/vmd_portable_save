# Runtime file layout

The implementation uses eight runtime Tcl files.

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

The `::portable_session` namespace owns the active configuration. The
`::portable_viewmaster` namespace owns the ViewMaster plugin state.

Sourcing `lib/load.tcl` registers the load commands. Each saved configuration
includes a standalone loader with the common, format, and load definitions it
needs. Coordinate validation runs in a child process through
`::portable_validation::main`.

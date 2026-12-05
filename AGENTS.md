# Repository instructions

## Local environment and verification

Read `LOCAL.md` before running verification or deciding that a required tool is
unavailable. It documents local tool locations, including the VMD executable
outside PATH, and how to run the integration checks. Use those locations for
local verification rather than relying only on PATH.

## Function documentation

Every function, method, and procedure must have a docstring or its language's
equivalent, including internal helpers and test functions. When adding or
editing a function, make sure its documentation is present and accurate.

For Tcl, place a `#` comment immediately above each `proc` definition. Briefly
state what the procedure does and document any inputs, return values, side
effects, or error conditions that callers need to understand.

## Tcl source paths

For sourcing files relative to a script, compute its directory once and append
fixed relative paths directly with `/`, rather than nesting `file join` calls:

```tcl
set scriptDir [file dirname [file normalize [info script]]]
source $scriptDir/lib/load.tcl
```

Use namespace-scoped directory variables where needed to avoid collisions between
sourced scripts. Keep source paths independent of the current working directory.

## User documentation

Assume readers are fluent in VMD, Tcl, and standard command-line conventions.
Skip explanations of placeholder paths, quoting, and routine filesystem
operations. Document only tool-specific behavior and constraints.

Identify where to run command examples. Distinguish the VMD Tk Console from
the system terminal.

In user-facing messages and documentation, a “scene” is what the user saves.
A “bundle” is the folder containing the saved scene. Use “bundle directory”
when referring specifically to its filesystem location. Avoid “configuration”,
“configuration directory”, and “snapshot” for these concepts.

## Public command consistency

Keep changes to `portable_save` and `portable_load` consistent and parallel
where possible, including syntax, option names, defaults, result formats,
and user-facing messages. Review the corresponding command when changing either.

Tcl functions should parse and format results into readable user-facing
messages instead of echoing raw Tcl data to the console. Keep structured
results available through an explicit option for programmatic callers.

Boolean options that take a value must accept Tcl boolean values, including
`on`/`off`, `true`/`false`, `yes`/`no`, and `1`/`0`. Use `on`/`off` in user-facing
documentation, examples, and error messages. Normalize accepted values internally
rather than restricting callers to `0`/`1`. Keep switches such as `-all` and
`-list` as flags without values.

## Commits

Commit completed changes after appropriate verification unless the user explicitly
asks not to commit. Include only changes for the current task; leave unrelated
files and changes untouched.

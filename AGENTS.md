# Repository instructions

## Function documentation

Every function, method, and procedure must have a docstring or its language's
equivalent, including internal helpers and test functions. When adding or
editing a function, make sure its documentation is present and accurate.

For Tcl, place a `#` comment immediately above each `proc` definition. Briefly
state what the procedure does and document any inputs, return values, side
effects, or error conditions that callers need to understand.

## User documentation

Assume readers are fluent in VMD, Tcl, and standard command-line conventions.
Skip explanations of placeholder paths, quoting, and routine filesystem
operations. Document only tool-specific behavior and constraints.

Identify where to run command examples. Distinguish the VMD Tk Console from
the system terminal.

Use “full configuration” or “configuration directory” in user-facing messages
and documentation. Avoid “snapshot” and “bundle” in user-facing text.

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

## Local VMD verification

VMD is installed outside PATH at:
`/Applications/VMD_1.9.4a57-arm64-Rev12.app/Contents/vmd/vmd_MACOSXARM64`.
Use this executable for local integration checks rather than treating a missing
`vmd` command on PATH as an unavailable installation.

Run from the repository root in the **system terminal**:

```bash
python3 diagnostics/run-tests.py --vmd /Applications/VMD_1.9.4a57-arm64-Rev12.app/Contents/vmd/vmd_MACOSXARM64
```

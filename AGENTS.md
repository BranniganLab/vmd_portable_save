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

Use “snapshot” or “snapshot directory” in user-facing documentation. Reserve
“bundle” for internal implementation and format specifications.

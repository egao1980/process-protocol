---
system: process-protocol
test-system: process-protocol/tests
brief: ../lane-cl-stack-cmdline/docs/capabilities/process.md
---

# Command lines: parse-command-line (process-protocol#37)

Implement in `process-protocol` (no new dependencies; UIOP is not a dependency of the main system), portable across SBCL, CCL, ECL and ABCL. The brief section "Command lines (0.12.0)" and the locked-decisions row "Command lines" are the specification.

- `parse-command-line` (`:syntax :posix` / `:windows`, `:resolve-program`, `:directory`) and the condition `command-line-syntax-error` (a `process-error`) with readers `command-line-syntax-error-string` and `command-line-syntax-error-position`.
- The symbols are already exported from `src/package.lisp`. Put the code in a new `src/command-line.lisp` and add it to the `.asd` (after `conditions`). Bump the system `:version` to 0.12.0.
- File probes for the program search must never signal (wildcard characters, invalid names count as missing) and must accept only files, not directories.

Contract: `tests/command-line-test.lisp`. Existing tests stay green. Run with `cl-repo test --system process-protocol` from the repo root.

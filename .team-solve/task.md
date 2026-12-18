---
system: process-protocol
test-system: process-protocol/tests
brief: ../lane-cl-stack-cmdline/docs/capabilities/process.md
---

# Command lines: parse-command-line and command-line-words (process-protocol#37)

Implement in `process-protocol` (no new dependencies), portable across SBCL, CCL, ECL and ABCL. The brief section "Command lines (0.12.0)" and the locked-decisions row "Command lines" are the specification.

- `parse-command-line` and `command-line-words` (`:syntax :posix` / `:windows`), the class `command-line-word` with readers `command-line-word-text`, `-start`, `-end`, `-quoted-p`, and the condition `command-line-syntax-error` (a `process-error`) with readers `command-line-syntax-error-string` and `command-line-syntax-error-position`.
- Pure: no filesystem access. The program search for unquoted paths with spaces is cl-stack-pathlib's, not this system's.
- The symbols are already exported from `src/package.lisp`. Put the code in a new `src/command-line.lisp` and add it to the `.asd` (after `conditions`). Bump the system `:version` to 0.12.0.

Contract: `tests/command-line-test.lisp`. Existing tests stay green. Run with `cl-repo test --system process-protocol` from the repo root.

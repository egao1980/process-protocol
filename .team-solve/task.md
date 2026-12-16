---
system: process-protocol
test-system: process-protocol/tests
brief: ../lane-cl-stack-exit-hooks/docs/capabilities/process.md
---

# Exit hooks and a portable user interrupt (process-protocol#23)

Implement in `process-protocol` (no new dependencies, no bordeaux-threads), on SBCL, CCL, ECL and ABCL. The brief section "Exit hooks and user interrupt" says how each Lisp behaves.

- `add-exit-hook`, `remove-exit-hook`, `exit-hooks`, `exit-hooks-supported-p`: one process-protocol list (newest first, `eql` duplicates ignored), run once at a normal exit by a single native entry per Lisp. A failing hook gets one line on `*error-output*` and the others still run; the exit code stays the same. `type-error` for a bad designator. `process-error` on a Lisp with no support.
- `user-interrupt` (a `deftype` over the native class) and `user-interrupt-supported-p`: Ctrl-C (SIGINT) in the main thread signals it, with a `continue` restart that resumes the interrupted code. SBCL needs its own SIGINT handler, CCL `ccl:*break-hook*`, ECL works natively, ABCL needs a `sun.misc.Signal` INT handler that interrupts the main thread.
- The symbols are already exported from `src/package.lisp`. Put the code in a new `src/` file and add it to the `.asd`.

Contract: `tests/exit-test.lisp`. Its child-Lisp tests start a fresh Lisp of the same implementation that loads this checkout. Run the suite on SBCL, and on CCL, ECL and ABCL with `cl-repo test --system process-protocol --lisp ccl-bin/1.14` (also `ecl/26.5.5` and `abcl-bin/1.9.3`). Existing tests stay green.

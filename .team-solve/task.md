---
system: process-protocol
test-system: process-protocol/tests
brief: runtime-brief.md
---

# process-protocol#50: explicit runtime, core and home

Implement `use-lisp-runtime` and `lisp-runtime` (exported from `process-protocol`), and make `fresh-image-command` and `lisp-home` honour them, as in `runtime-brief.md`, section "Explicit runtime (#50)". Locked decisions there stay locked.

- Code goes in `src/runtime.lisp`; exports in `src/package.lisp`; a README row under the runtime section; the next minor version in the `.asd` (new API; check origin/main first, another bundle may have taken 0.15.0).
- The spec is `tests/runtime-explicit-test.lisp`; existing tests stay green.
- Verify on SBCL; the `#+ccl` case runs with `CL_REPOSITORY_LISP=ccl-bin/1.14`.

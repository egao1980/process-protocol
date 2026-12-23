---
system: process-protocol
test-system: process-protocol/tests
brief: runtime-brief.md
---

# Runtime discovery for process-protocol issue 44

Implement the two public runtime operations in the brief. Preserve current public behavior and the frozen protocol signatures. Use the implementation-specific runtime APIs inside this system. Keep the runtime probes optional on unsupported Lisps. Update the system version for a feature release.

The contract lives in `tests/runtime-test.lisp`. The existing suite must stay green. Exercise the four supported child launchers and verify embedded SBCL returns nil.

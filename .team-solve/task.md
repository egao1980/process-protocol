---
system: process-protocol
test-system: process-protocol/tests
brief: encoding-brief.md
---

# process-protocol#48: text pipes default to the locale's encoding

Implement `default-external-format` (exported from `process-protocol`) as in `encoding-brief.md`. Locked decisions there stay locked.

- Add `(:version "locale-protocol" "0.2.0")` to the `process-protocol` system's `:depends-on` (the test system already has it).
- Update the `backend-run` / `backend-launch` docstrings and the README `:output` / `:external-format` rows: the default is `(default-external-format)`, no line-end translation.
- The spec is `tests/encoding-default-test.lisp`; existing tests stay green.
- Next minor version in the `.asd` (check origin/main first).
- File the backend half on process-backend-uiop (use the default; map the keyword through encoding-protocol).
